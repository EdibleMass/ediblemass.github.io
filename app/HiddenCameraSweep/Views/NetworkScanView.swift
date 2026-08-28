import SwiftUI
import SweepCore

struct NetworkScanView: View {
    @ObservedObject var session: SweepSession
    @State private var showingConsent = false

    private var scanner: LocalNetworkScanner { session.network }

    var body: some View {
        List {
            Section {
                if scanner.isScanning {
                    ProgressView(value: scanner.progress) {
                        Text("Checking devices…")
                    }
                } else {
                    Button {
                        showingConsent = true
                    } label: {
                        Label("Check devices on this network", systemImage: "network")
                    }
                }
            } footer: {
                Text("This only sees cameras on the Wi-Fi network you have joined. "
                     + "A camera on the building's own network, or one running its own "
                     + "hotspot, is invisible to this check.")
            }

            if let gap = scanner.gap {
                Section("Could not check") {
                    Text(gap.reason).font(.callout)
                }
            }

            if !scanner.findings.isEmpty {
                Section("Devices") {
                    ForEach(scanner.findings) { finding in
                        DeviceRow(finding: finding)
                    }
                }
            }
        }
        .navigationTitle("Network")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { scanner.startPassiveDiscovery() }
        .onDisappear { scanner.stopPassiveDiscovery() }
        .alert("Scan this network?", isPresented: $showingConsent) {
            Button("I have permission", role: .none) {
                session.networkConsentGiven = true
                scanner.startActiveScan(consentGiven: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Checking for cameras means connecting briefly to every device on this "
                 + "network. Only do this on a network you own or have been given "
                 + "permission to test. The app reads what each device volunteers about "
                 + "itself and never tries to log in.")
        }
    }
}

private struct DeviceRow: View {
    let finding: LocalNetworkScanner.Finding

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(finding.observation.address)
                    .font(.subheadline.weight(.semibold).monospaced())
                Spacer()
                if finding.evidence != nil {
                    Text("CAMERA-LIKE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.caution, in: Capsule())
                }
            }

            if let evidence = finding.evidence {
                Text(evidence.detail).font(.caption).foregroundStyle(.secondary)
            }

            if !finding.observation.openPorts.isEmpty {
                Text("Ports " + finding.observation.openPorts.sorted()
                        .map(String.init).joined(separator: ", "))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let server = finding.observation.httpServerHeader
                ?? finding.observation.rtspServerHeader {
                Text(server).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
