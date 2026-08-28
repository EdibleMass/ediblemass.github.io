import Foundation

/// The independent ways this app can notice something.
public enum SignalChannel: String, CaseIterable, Sendable {
    case opticalGlint
    case infraredEmission
    case depthAnomaly
    case networkService
    case bleProximity
    case magneticAnomaly

    /// A primary channel can raise a finding on its own. The others can only
    /// corroborate — they are either too easily fooled or too weakly tied to
    /// "there is a camera here" to carry a verdict alone.
    public var isPrimary: Bool {
        switch self {
        case .opticalGlint, .networkService: return true
        case .infraredEmission, .depthAnomaly, .bleProximity, .magneticAnomaly: return false
        }
    }

    /// Ceiling on this channel's contribution to the fused score.
    public var weight: Double {
        switch self {
        case .opticalGlint: return 1.00
        case .networkService: return 0.90
        case .infraredEmission: return 0.55
        case .depthAnomaly: return 0.40
        case .bleProximity: return 0.35
        // A magnetometer finds ferrous metal. Wall studs, screws, junction
        // boxes and door hardware are all ferrous metal. It stays in the app
        // because it genuinely helps localise something already found, and it
        // is capped here so it can never drive a finding.
        case .magneticAnomaly: return 0.15
        }
    }

    public var displayName: String {
        switch self {
        case .opticalGlint: return "Lens glint"
        case .infraredEmission: return "Infrared emission"
        case .depthAnomaly: return "Depth anomaly"
        case .networkService: return "Network service"
        case .bleProximity: return "Bluetooth"
        case .magneticAnomaly: return "Magnetic"
        }
    }
}

/// One channel's contribution to one candidate.
public struct Evidence: Equatable, Sendable {
    public let channel: SignalChannel
    /// 0...1 within that channel's own terms.
    public let strength: Double
    /// Shown to the user verbatim, so it says what was observed, not what was
    /// concluded: "returned light across 22° of sweep", not "camera detected".
    public let detail: String

    public init(channel: SignalChannel, strength: Double, detail: String) {
        self.channel = channel
        self.strength = min(max(strength, 0), 1)
        self.detail = detail
    }
}

/// What the user has decided about a candidate, which always outranks scoring.
public enum Disposition: String, Equatable, Sendable {
    case undecided
    /// The user looked and found a camera.
    case confirmedByUser
    /// The user looked and explained it — their own doorbell, a smoke detector
    /// with no lens. Remembered so the next sweep does not re-flag it.
    case clearedByUser
}

public enum Verdict: String, Equatable, Sendable {
    case confirmed
    case needsLook
    case cleared
    /// Something registered, but not enough to send a person across the room.
    case insufficient
}

/// Why a channel produced nothing, so the report can say so.
public struct ChannelGap: Equatable, Sendable {
    public let channel: SignalChannel
    public let reason: String

    public init(channel: SignalChannel, reason: String) {
        self.channel = channel
        self.reason = reason
    }
}

public struct FusedCandidate: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let label: String
    public let evidence: [Evidence]
    public let disposition: Disposition
    public let verdict: Verdict
    public let score: Double

    public var channels: [SignalChannel] { evidence.map(\.channel) }
}

/// Turns evidence into verdicts.
///
/// The rules here are the whole difference between a detector and a novelty.
/// Any single channel firing is not a finding; the app says "go look" only
/// when something either reached a primary channel convincingly, or showed up
/// independently in two different physical phenomena at once.
public struct Fusion: Sendable {
    public struct Rules: Sendable {
        /// A primary channel this strong is enough on its own.
        public var primaryThreshold: Double = 0.50
        /// Two corroborating channels each this strong are enough together.
        public var corroborationThreshold: Double = 0.40
        public var requiredCorroboratingChannels: Int = 2

        public init() {}
    }

    public let rules: Rules

    public init(rules: Rules = Rules()) {
        self.rules = rules
    }

    /// Weighted, saturating combination of the evidence.
    ///
    /// Combined as independent probabilities rather than summed, so that five
    /// weak hints never add up to a certainty they do not deserve.
    public func score(_ evidence: [Evidence]) -> Double {
        var remaining = 1.0
        for item in evidence {
            remaining *= (1.0 - item.strength * item.channel.weight)
        }
        return min(max(1.0 - remaining, 0), 1)
    }

    public func verdict(evidence: [Evidence], disposition: Disposition = .undecided) -> Verdict {
        switch disposition {
        case .confirmedByUser: return .confirmed
        case .clearedByUser: return .cleared
        case .undecided: break
        }

        guard !evidence.isEmpty else { return .insufficient }

        // The magnetometer is never allowed to be the only reason a person is
        // sent to search a wall. Stated as its own rule rather than left to
        // fall out of the weights, because it is the single most abused signal
        // in this category of app and the invariant should be obvious to the
        // next person reading this file.
        let distinctChannels = Set(evidence.map(\.channel))
        if distinctChannels == [.magneticAnomaly] { return .insufficient }

        let strongestPrimary = evidence
            .filter { $0.channel.isPrimary }
            .map(\.strength)
            .max() ?? 0
        if strongestPrimary >= rules.primaryThreshold { return .needsLook }

        let corroborating = Set(
            evidence
                .filter { $0.strength >= rules.corroborationThreshold }
                .map(\.channel)
        )
        if corroborating.count >= rules.requiredCorroboratingChannels { return .needsLook }

        return .insufficient
    }

    public func fuse(id: UUID = UUID(),
                     label: String,
                     evidence: [Evidence],
                     disposition: Disposition = .undecided) -> FusedCandidate {
        FusedCandidate(id: id,
                       label: label,
                       evidence: evidence,
                       disposition: disposition,
                       verdict: verdict(evidence: evidence, disposition: disposition),
                       score: score(evidence))
    }
}

/// The end of a sweep, including what the sweep could not see.
///
/// `gaps` is not an afterthought. A detector that cannot say which of its
/// senses were blind is indistinguishable from one that found nothing, and
/// that gap is exactly where this product category loses people's trust.
public struct SweepReport: Equatable, Sendable {
    public let startedAt: Date
    public let finishedAt: Date
    public let candidates: [FusedCandidate]
    public let gaps: [ChannelGap]
    /// Fraction of the room the optical sweep actually covered, 0...1.
    public let coverage: Double?

    public init(startedAt: Date,
                finishedAt: Date,
                candidates: [FusedCandidate],
                gaps: [ChannelGap],
                coverage: Double? = nil) {
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.candidates = candidates
        self.gaps = gaps
        self.coverage = coverage
    }

    public var needsLook: [FusedCandidate] { candidates.filter { $0.verdict == .needsLook } }
    public var confirmed: [FusedCandidate] { candidates.filter { $0.verdict == .confirmed } }

    /// Channels that ran and produced at least one piece of evidence.
    public var channelsExercised: Set<SignalChannel> {
        Set(candidates.flatMap(\.channels))
    }

    /// One line the user reads first. It never says "clear" without saying
    /// what was not checked.
    public var summary: String {
        var parts: [String] = []
        if !confirmed.isEmpty {
            parts.append("\(confirmed.count) confirmed")
        }
        if !needsLook.isEmpty {
            parts.append("\(needsLook.count) to look at")
        }
        if parts.isEmpty {
            parts.append("Nothing to look at")
        }
        if !gaps.isEmpty {
            let names = gaps.map { $0.channel.displayName }.sorted().joined(separator: ", ")
            parts.append("not checked: \(names)")
        }
        return parts.joined(separator: " · ")
    }
}
