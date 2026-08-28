import CoreBluetooth
import CoreMotion
import Foundation
import SweepCore

/// Scans for Bluetooth LE advertisements near the user.
///
/// Cameras often expose a configuration service during setup and some keep
/// advertising afterwards. iOS hands out a rotating peripheral identifier
/// rather than a MAC address, so there is no vendor lookup by OUI here — the
/// only handles are the advertised name, the service UUIDs, and the
/// manufacturer-data company identifier.
final class BLEScanner: NSObject, ObservableObject {
    struct Peer: Identifiable {
        let id: UUID
        var name: String?
        var rssi: Int
        var smoothedRSSI: Double
        var serviceUUIDs: [String]
        var lastSeen: Date
    }

    @Published private(set) var peers: [Peer] = []
    @Published private(set) var isScanning = false
    @Published private(set) var gap: ChannelGap?

    private var central: CBCentralManager?
    private var store: [UUID: Peer] = [:]

    /// Names that suggest a camera in setup mode. Matching is a hint only —
    /// it is never enough on its own to raise a finding.
    private static let suspiciousNameFragments = [
        "ipcam", "ip-cam", "camera", "cam-", "dvr", "nvr", "spycam",
        "wificam", "minicam", "hidvr", "onvif"
    ]

    func start() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else if central?.state == .poweredOn {
            beginScan()
        }
    }

    func stop() {
        central?.stopScan()
        isScanning = false
    }

    private func beginScan() {
        // Service-less scanning is foreground-only on iOS, which is why the
        // sweep UI has to stay on screen while this runs.
        central?.scanForPeripherals(withServices: nil,
                                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isScanning = true
        gap = nil
    }

    /// Evidence for peers whose name suggests a camera and that are close by.
    ///
    /// RSSI is noisy and multipath-prone, so it only ever contributes a weak,
    /// corroborating signal — never a finding by itself.
    func evidence() -> [Evidence] {
        peers.compactMap { peer in
            guard let name = peer.name?.lowercased() else { return nil }
            guard Self.suspiciousNameFragments.contains(where: { name.contains($0) }) else {
                return nil
            }
            // -55 dBm is roughly "in this room"; -90 is "somewhere in the building".
            let proximity = min(max((peer.smoothedRSSI + 90) / 35.0, 0), 1)
            return Evidence(channel: .bleProximity,
                            strength: 0.3 + 0.4 * proximity,
                            detail: "Bluetooth device named “\(peer.name ?? "?")” nearby")
        }
    }
}

extension BLEScanner: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            beginScan()
        case .unauthorized:
            gap = ChannelGap(channel: .bleProximity,
                             reason: "Bluetooth permission was not granted.")
        case .poweredOff:
            gap = ChannelGap(channel: .bleProximity, reason: "Bluetooth is switched off.")
        case .unsupported:
            gap = ChannelGap(channel: .bleProximity,
                             reason: "This device has no Bluetooth LE radio.")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let uuids = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?
            .map(\.uuidString) ?? []
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name

        var peer = store[peripheral.identifier]
            ?? Peer(id: peripheral.identifier, name: name, rssi: RSSI.intValue,
                    smoothedRSSI: RSSI.doubleValue, serviceUUIDs: uuids, lastSeen: Date())
        peer.name = name ?? peer.name
        peer.rssi = RSSI.intValue
        // Heavy exponential smoothing. Raw RSSI can swing 20 dB between
        // consecutive samples from multipath alone, which would make a
        // proximity meter jump across the room while standing still.
        peer.smoothedRSSI = peer.smoothedRSSI * 0.85 + RSSI.doubleValue * 0.15
        peer.serviceUUIDs = uuids.isEmpty ? peer.serviceUUIDs : uuids
        peer.lastSeen = Date()
        store[peripheral.identifier] = peer

        peers = store.values.sorted { $0.smoothedRSSI > $1.smoothedRSSI }
    }
}

/// Reports deviation of the local magnetic field from a calibrated baseline.
///
/// This finds ferrous metal. Wall studs, screws, junction boxes, pipes and
/// door hardware are all ferrous metal, and so is a camera. It is here as a
/// last-inches localisation aid once something else has flagged an area, and
/// `SignalChannel.magneticAnomaly` is capped so it can never raise a finding
/// on its own.
final class MagnetometerMonitor: ObservableObject {
    @Published private(set) var deviationMicrotesla: Double = 0
    @Published private(set) var isCalibrated = false
    @Published private(set) var gap: ChannelGap?

    private let motionManager = CMMotionManager()
    private var baseline: Double?
    private var samples: [Double] = []

    func start() {
        guard motionManager.isMagnetometerAvailable else {
            gap = ChannelGap(channel: .magneticAnomaly,
                             reason: "This device has no magnetometer.")
            return
        }
        motionManager.magnetometerUpdateInterval = 1.0 / 50.0
        motionManager.startMagnetometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let field = data?.magneticField else { return }
            let magnitude = (field.x * field.x + field.y * field.y + field.z * field.z)
                .squareRoot()

            // The first second establishes what "background" means in this
            // room. Without it the reading is dominated by the Earth's field
            // and every wall looks like a finding.
            if self.baseline == nil {
                self.samples.append(magnitude)
                if self.samples.count >= 50 {
                    self.baseline = self.samples.reduce(0, +) / Double(self.samples.count)
                    self.isCalibrated = true
                }
                return
            }
            self.deviationMicrotesla = abs(magnitude - (self.baseline ?? magnitude))
        }
    }

    func stop() {
        motionManager.stopMagnetometerUpdates()
    }

    func recalibrate() {
        baseline = nil
        samples.removeAll()
        isCalibrated = false
    }

    /// Weak, corroborating evidence only.
    func evidence() -> Evidence? {
        guard isCalibrated, deviationMicrotesla > 25 else { return nil }
        let strength = min(1.0, (deviationMicrotesla - 25) / 75.0)
        return Evidence(channel: .magneticAnomaly,
                        strength: strength,
                        detail: String(format: "Metal nearby (%.0f µT above baseline)",
                                       deviationMicrotesla))
    }
}
