import SwiftUI
import SweepCore

/// Walks the user through each candidate so a person, not a threshold, makes
/// the final call.
struct TriageView: View {
    @ObservedObject var session: SweepSession

    var body: some View {
        Group {
            if let report = session.report {
                List {
                    if report.candidates.isEmpty {
                        Section {
                            Text("Nothing came back from this sweep.")
                                .font(.headline)
                            Text("That is not the same as the room being clean. "
                                 + "Check what was not covered below.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ForEach(report.candidates) { candidate in
                        CandidateRow(candidate: candidate) { disposition in
                            session.setDisposition(disposition, for: candidate.id)
                        }
                    }

                    GapsSection(gaps: report.gaps)
                }
            } else {
                ProgressView("Finishing sweep…")
            }
        }
        .navigationTitle("What to look at")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CandidateRow: View {
    let candidate: FusedCandidate
    let onDisposition: (Disposition) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VerdictChip(verdict: candidate.verdict)
                Spacer()
                Text(String(format: "%.0f%%", candidate.score * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(candidate.label).font(.subheadline.weight(.semibold))

            // Each line says what was observed, never what was concluded.
            ForEach(Array(candidate.evidence.enumerated()), id: \.offset) { _, evidence in
                HStack(alignment: .top, spacing: 6) {
                    Text(evidence.channel.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Palette.signal)
                    Text(evidence.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if candidate.disposition == .undecided {
                HStack {
                    Button("It's a camera") { onDisposition(.confirmedByUser) }
                        .buttonStyle(.bordered)
                        .tint(Palette.signal)
                    Button("Looked, it's fine") { onDisposition(.clearedByUser) }
                        .buttonStyle(.bordered)
                }
                .font(.caption)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}

struct VerdictChip: View {
    let verdict: Verdict

    private var label: String {
        switch verdict {
        case .confirmed: return "Confirmed"
        case .needsLook: return "Go look"
        case .cleared: return "Cleared"
        case .insufficient: return "Weak signal"
        }
    }

    private var tint: Color {
        switch verdict {
        case .confirmed: return Palette.signal
        case .needsLook: return Palette.caution
        case .cleared: return Palette.clear
        case .insufficient: return .secondary
        }
    }

    var body: some View {
        Text(label.uppercased())
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint, in: Capsule())
    }
}

/// The section that keeps the app honest.
struct GapsSection: View {
    let gaps: [ChannelGap]

    var body: some View {
        Section {
            if gaps.isEmpty {
                Text("Every channel this app has ran.").font(.callout)
            } else {
                ForEach(Array(gaps.enumerated()), id: \.offset) { _, gap in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(gap.channel.displayName)
                            .font(.caption.weight(.semibold))
                        Text(gap.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("What was not checked")
        } footer: {
            Text("A sweep is only as good as its coverage. These are the things this "
                 + "run could not see.")
        }
    }
}

struct ReportView: View {
    let report: SweepReport
    @ObservedObject var session: SweepSession

    var body: some View {
        List {
            Section {
                Text(report.summary).font(.headline)
                LabeledContent("Started", value: report.startedAt.formatted(date: .abbreviated,
                                                                            time: .shortened))
                LabeledContent("Duration",
                               value: durationText(report.finishedAt
                                   .timeIntervalSince(report.startedAt)))
            }

            if !report.candidates.isEmpty {
                Section("Findings") {
                    ForEach(report.candidates) { candidate in
                        CandidateRow(candidate: candidate) { disposition in
                            session.setDisposition(disposition, for: candidate.id)
                        }
                    }
                }
            }

            GapsSection(gaps: report.gaps)
        }
        .navigationTitle("Sweep report")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func durationText(_ interval: TimeInterval) -> String {
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return minutes > 0 ? "\(minutes) min \(seconds) s" : "\(seconds) s"
    }
}
