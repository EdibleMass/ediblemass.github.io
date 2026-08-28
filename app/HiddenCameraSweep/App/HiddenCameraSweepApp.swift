import SwiftUI

@main
struct HiddenCameraSweepApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

enum Palette {
    static let signal = Color(red: 0.69, green: 0.11, blue: 0.38)
    static let caution = Color(red: 0.55, green: 0.38, blue: 0.05)
    static let clear = Color(red: 0.05, green: 0.42, blue: 0.33)
}

struct RootView: View {
    @StateObject private var session = SweepSession()
    @AppStorage("hasSeenLimits") private var hasSeenLimits = false
    @State private var showLimits = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SweepView(session: session)
                    } label: {
                        Label("Sweep this room", systemImage: "flashlight.on.fill")
                    }
                    NavigationLink {
                        NetworkScanView(session: session)
                    } label: {
                        Label("Check this network", systemImage: "network")
                    }
                } header: {
                    Text("Checks")
                } footer: {
                    Text("The room sweep finds camera lenses, including cameras that are "
                         + "switched off. The network check finds cameras sharing your "
                         + "Wi-Fi. Neither one finds everything.")
                }

                if let report = session.report {
                    Section("Last sweep") {
                        NavigationLink {
                            ReportView(report: report, session: session)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(report.summary).font(.subheadline)
                                Text(report.finishedAt, style: .relative)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        showLimits = true
                    } label: {
                        Label("What this cannot find", systemImage: "exclamationmark.triangle")
                    }
                }
            }
            .navigationTitle("Sweep")
            .sheet(isPresented: $showLimits) {
                LimitsView { showLimits = false }
            }
            .onAppear {
                // Shown before the first sweep, not buried in an about screen.
                // Someone who sweeps a room and sees nothing needs to already
                // know what "nothing" does and does not mean.
                if !hasSeenLimits {
                    showLimits = true
                    hasSeenLimits = true
                }
            }
        }
    }
}

struct LimitsView: View {
    let onDismiss: () -> Void

    private let limits: [(String, String)] = [
        ("940 nm night-vision LEDs",
         "Invisible through the iPhone's infrared filter."),
        ("Pinhole lenses behind dark plastic",
         "A sub-millimetre aperture in a matte baffle returns almost no light."),
        ("Cameras behind mirrors or one-way glass",
         "The glass returns more light than the lens does."),
        ("Cameras on a different network",
         "iOS cannot scan for Wi-Fi networks, only the one you have joined."),
        ("Lenses with anti-reflective coatings",
         "Someone expecting to be swept can defeat the optical check."),
        ("Anywhere you did not point the phone",
         "Coverage is the real limit on any sweep.")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("This app is better than searching a room with your eyes. "
                         + "It is not complete, and it will never tell you a room is clean.")
                        .font(.callout)
                }
                Section("It cannot find") {
                    ForEach(limits, id: \.0) { limit in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(limit.0).font(.subheadline.weight(.semibold))
                            Text(limit.1).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                Section("If you find a camera") {
                    Text("Do not unplug it or take it apart — that can destroy both the "
                         + "evidence and any recording that matters. Photograph it where "
                         + "it is, cover the lens if you want to, and contact the police "
                         + "or whoever runs the property.")
                        .font(.callout)
                }
            }
            .navigationTitle("Before you start")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Got it", action: onDismiss)
                }
            }
        }
    }
}
