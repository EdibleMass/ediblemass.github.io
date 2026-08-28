import Combine
import Foundation
import SweepCore

/// Owns one end-to-end sweep: which channels ran, what they found, and what
/// they could not see.
///
/// The gap tracking is the part that matters. Every channel either contributes
/// evidence or contributes a reason it could not, and the report refuses to
/// exist without both.
final class SweepSession: ObservableObject {
    @Published private(set) var report: SweepReport?
    @Published var networkConsentGiven = false

    let engine = SweepEngine()
    let network = LocalNetworkScanner()
    let bluetooth = BLEScanner()
    let magnetometer = MagnetometerMonitor()

    private var startedAt = Date()
    private var dispositions: [UUID: Disposition] = [:]
    /// Stable identities for findings that are rebuilt on every republish.
    /// Without this, a network or Bluetooth finding gets a fresh UUID each
    /// time the report is regenerated and the user's "looked, it's fine"
    /// silently stops applying to it.
    private var identities: [String: UUID] = [:]
    private let fusion = Fusion()
    private var cancellables = Set<AnyCancellable>()

    func beginSweep() {
        startedAt = Date()
        report = nil
        dispositions.removeAll()
        engine.start()
        bluetooth.start()
        magnetometer.start()
        network.startPassiveDiscovery()

        // Degrade before iOS throttles: a throttled torch dims mid-sweep and
        // quietly destroys every difference image after that point.
        NotificationCenter.default
            .publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .sink { [weak self] _ in
                self?.engine.applyThermalState(ProcessInfo.processInfo.thermalState)
            }
            .store(in: &cancellables)
    }

    func endSweep() {
        engine.stop()
        bluetooth.stop()
        magnetometer.stop()
        network.stopPassiveDiscovery()
        cancellables.removeAll()
        report = buildReport()
    }

    func setDisposition(_ disposition: Disposition, for id: UUID) {
        dispositions[id] = disposition
        report = buildReport()
    }

    private func buildReport() -> SweepReport {
        var candidates: [FusedCandidate] = []

        for candidate in engine.significantCandidates() {
            let span = candidate.angularSpanDegrees
            let strength = candidate.bestScore * candidate.persistenceScore()
            let glint = Evidence(
                channel: .opticalGlint,
                strength: strength,
                detail: String(format: "Returned light across %.0f° of sweep, %d times",
                               span, candidate.observationCount))

            var evidence = [glint]
            if let magnetic = magnetometer.evidence() { evidence.append(magnetic) }
            candidates.append(fusion.fuse(id: candidate.id,
                                          label: "Spot seen \(candidate.observationCount) times",
                                          evidence: evidence,
                                          disposition: dispositions[candidate.id] ?? .undecided))
        }

        for finding in network.findings {
            guard let evidence = finding.evidence else { continue }
            let id = identity(for: "net:" + finding.observation.address)
            candidates.append(fusion.fuse(id: id,
                                          label: finding.observation.address,
                                          evidence: [evidence],
                                          disposition: dispositions[id] ?? .undecided))
        }

        for evidence in bluetooth.evidence() {
            let id = identity(for: "ble:" + evidence.detail)
            candidates.append(fusion.fuse(id: id,
                                          label: evidence.detail,
                                          evidence: [evidence],
                                          disposition: dispositions[id] ?? .undecided))
        }

        return SweepReport(startedAt: startedAt,
                           finishedAt: Date(),
                           candidates: candidates.sorted { $0.score > $1.score },
                           gaps: collectGaps(),
                           coverage: nil)
    }

    private func identity(for key: String) -> UUID {
        if let existing = identities[key] { return existing }
        let fresh = UUID()
        identities[key] = fresh
        return fresh
    }

    /// Every reason a channel could not report. Assembled explicitly rather
    /// than inferred from an empty result, because "found nothing" and "could
    /// not look" are completely different answers to the user's question.
    private func collectGaps() -> [ChannelGap] {
        var gaps: [ChannelGap] = []

        if engine.status.torchIneffective {
            gaps.append(ChannelGap(
                channel: .opticalGlint,
                reason: "The torch made no measurable difference — the room was too bright, "
                    + "or the surfaces swept were out of range. Re-run in the dark."))
        }
        if let gap = network.gap { gaps.append(gap) }
        if !networkConsentGiven && network.gap == nil {
            gaps.append(ChannelGap(
                channel: .networkService,
                reason: "Active network scan was not run."))
        }
        if let gap = bluetooth.gap { gaps.append(gap) }
        if let gap = magnetometer.gap { gaps.append(gap) }

        // Channels this build cannot do at all on iPhone hardware. Stated on
        // every report rather than quietly omitted.
        gaps.append(ChannelGap(
            channel: .infraredEmission,
            reason: "iPhone cameras filter infrared, and iOS does not expose the raw "
                + "TrueDepth infrared frame. Night-vision LEDs at 940 nm are invisible "
                + "to this app."))
        return gaps
    }
}
