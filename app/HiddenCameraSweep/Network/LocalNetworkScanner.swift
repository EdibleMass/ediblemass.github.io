import Foundation
import Network
import SweepCore

#if canImport(Darwin)
import Darwin
#endif

/// Scans the joined network for devices that answer like cameras.
///
/// Two phases, passive first. Bonjour browsing sends nothing at anyone; the
/// connect sweep does, and is gated on the user affirming they are allowed to
/// scan this network. Probes are read-only throughout: a banner is requested
/// and read, and no credential is ever offered — guessing default logins would
/// be more diagnostic and would also be unauthorised access.
final class LocalNetworkScanner: ObservableObject {
    struct Finding: Identifiable {
        let id = UUID()
        let observation: DeviceObservation
        let evidence: Evidence?
    }

    @Published private(set) var findings: [Finding] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress: Double = 0
    /// Why this channel could not report, if it could not. Shown in the sweep
    /// report so "nothing found" is never mistaken for "nothing there".
    @Published private(set) var gap: ChannelGap?

    private let engine = FingerprintEngine()
    private let queue = DispatchQueue(label: "sweep.network", attributes: .concurrent)
    private var browsers: [NWBrowser] = []
    private var discovered: [String: DeviceObservation] = [:]
    private let discoveredLock = NSLock()

    /// Concurrent connection attempts. High enough to sweep a /24 in a few
    /// seconds, low enough not to look like a flood to the router.
    private let maxConcurrentProbes = 32
    private let connectTimeout: TimeInterval = 0.3

    // MARK: - Passive discovery

    func startPassiveDiscovery() {
        stopPassiveDiscovery()
        for type in FingerprintEngine.bonjourServiceTypes {
            let parameters = NWParameters()
            parameters.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: parameters)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                self?.handleBonjour(results: results, type: type)
            }
            browser.stateUpdateHandler = { [weak self] state in
                // A failed browser almost always means the service type is not
                // declared in NSBonjourServices. Silence there would look like
                // a clean network.
                if case .failed(let error) = state {
                    self?.recordGap("Bonjour browse failed for \(type): \(error)")
                }
            }
            browser.start(queue: queue)
            browsers.append(browser)
        }
    }

    func stopPassiveDiscovery() {
        browsers.forEach { $0.cancel() }
        browsers.removeAll()
    }

    private func handleBonjour(results: Set<NWBrowser.Result>, type: String) {
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            discoveredLock.lock()
            var observation = discovered[name] ?? DeviceObservation(address: name)
            observation.bonjourServiceTypes.insert(type)
            observation.bonjourName = name
            discovered[name] = observation
            discoveredLock.unlock()
        }
        republish()
    }

    // MARK: - Active probe

    /// Sweeps the local /24 for open camera ports and reads what answers.
    ///
    /// - Parameter consentGiven: the user has affirmed they may scan this
    ///   network. Without it nothing is sent.
    func startActiveScan(consentGiven: Bool) {
        guard consentGiven else {
            recordGap("Active scan not run — permission to scan this network was not given.")
            return
        }
        guard let subnet = Self.currentSubnet() else {
            recordGap("Active scan not run — no IPv4 address on a Wi-Fi interface.")
            return
        }
        guard !subnet.isTooLargeToScan() else {
            recordGap("Active scan not run — the network is a /\(subnet.prefixLength), "
                      + "too large to sweep from a phone.")
            return
        }

        let hosts = subnet.hostAddresses(excluding: subnet.address)
        guard !hosts.isEmpty else {
            recordGap("Active scan not run — no other hosts are addressable here.")
            return
        }

        DispatchQueue.main.async {
            self.isScanning = true
            self.progress = 0
            self.gap = nil
        }

        let group = DispatchGroup()
        let limiter = DispatchSemaphore(value: maxConcurrentProbes)
        let completed = Counter()

        for host in hosts {
            for port in FingerprintEngine.cameraPorts {
                group.enter()
                limiter.wait()
                queue.async { [weak self] in
                    guard let self else { limiter.signal(); group.leave(); return }
                    self.probe(host: host, port: port) {
                        limiter.signal()
                        let done = completed.increment()
                        let total = hosts.count * FingerprintEngine.cameraPorts.count
                        DispatchQueue.main.async {
                            self.progress = Double(done) / Double(total)
                        }
                        group.leave()
                    }
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.isScanning = false
            self.progress = 1
            // A sweep that reached no host at all on a populated subnet is the
            // signature of client isolation, which most hotel and guest
            // networks enforce. Saying so is the whole point.
            if self.findings.isEmpty {
                self.recordGap("Network scan reached no devices — this network probably "
                               + "isolates clients from each other, so a camera on it "
                               + "would be invisible to this check.")
            }
            self.republish()
        }
    }

    private func probe(host: IPv4Address, port: Int, completion: @escaping () -> Void) {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            completion(); return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host.description),
                                      port: nwPort,
                                      using: .tcp)
        // The state handler and the timeout below both run on `queue`, which
        // is concurrent, so this flag is genuinely contended — a plain `var`
        // here lets a probe finish twice and over-count progress.
        let once = OnceFlag()
        let finish = {
            guard once.claim() else { return }
            connection.cancel()
            completion()
        }

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.record(address: host.description, openPort: port)
                self?.readBanner(on: connection, host: host, port: port, completion: finish)
            case .failed, .cancelled:
                finish()
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + connectTimeout) { finish() }
    }

    /// Asks the open port to identify itself, and reads only what it volunteers.
    private func readBanner(on connection: NWConnection,
                            host: IPv4Address,
                            port: Int,
                            completion: @escaping () -> Void) {
        let request: String
        switch port {
        case 554, 8554:
            request = "OPTIONS rtsp://\(host.description):\(port)/ RTSP/1.0\r\nCSeq: 1\r\n\r\n"
        default:
            request = "GET / HTTP/1.1\r\nHost: \(host.description)\r\n"
                + "User-Agent: HiddenCameraSweep\r\nConnection: close\r\n\r\n"
        }

        connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) {
                [weak self] data, _, _, _ in
                if let data, let text = String(data: data, encoding: .utf8) {
                    self?.parseBanner(text, address: host.description, port: port)
                }
                completion()
            }
        })
    }

    private func parseBanner(_ text: String, address: String, port: Int) {
        let lines = text.split(separator: "\r\n", omittingEmptySubsequences: false)
        var server: String?
        var realm: String?
        var title: String?

        for line in lines {
            let lower = line.lowercased()
            if lower.hasPrefix("server:") {
                server = line.dropFirst("server:".count).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("www-authenticate:"),
                      let range = line.range(of: "realm=\"") {
                let rest = line[range.upperBound...]
                realm = rest.prefix(while: { $0 != "\"" }).trimmingCharacters(in: .whitespaces)
            }
        }
        if let start = text.range(of: "<title>", options: .caseInsensitive),
           let end = text.range(of: "</title>", options: .caseInsensitive),
           start.upperBound <= end.lowerBound {
            title = String(text[start.upperBound..<end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        discoveredLock.lock()
        var observation = discovered[address] ?? DeviceObservation(address: address)
        if port == 554 || port == 8554 {
            observation.rtspServerHeader = server ?? observation.rtspServerHeader
        } else {
            observation.httpServerHeader = server ?? observation.httpServerHeader
            observation.httpAuthRealm = realm ?? observation.httpAuthRealm
            observation.htmlTitle = title ?? observation.htmlTitle
        }
        discovered[address] = observation
        discoveredLock.unlock()
        republish()
    }

    private func record(address: String, openPort: Int) {
        discoveredLock.lock()
        var observation = discovered[address] ?? DeviceObservation(address: address)
        observation.openPorts.insert(openPort)
        discovered[address] = observation
        discoveredLock.unlock()
    }

    private func republish() {
        discoveredLock.lock()
        let snapshot = Array(discovered.values)
        discoveredLock.unlock()

        let results = snapshot
            .map { Finding(observation: $0, evidence: engine.evidence(for: $0)) }
            .sorted { ($0.evidence?.strength ?? 0) > ($1.evidence?.strength ?? 0) }
        DispatchQueue.main.async { [weak self] in self?.findings = results }
    }

    private func recordGap(_ reason: String) {
        DispatchQueue.main.async { [weak self] in
            self?.gap = ChannelGap(channel: .networkService, reason: reason)
            self?.isScanning = false
        }
    }

    /// Reads the device's own IPv4 address and mask from the Wi-Fi interface.
    ///
    /// `en0` is Wi-Fi on iPhone. Cellular is deliberately not scanned: the
    /// carrier network is not "the room you are in", and sweeping it would be
    /// both useless and rude.
    static func currentSubnet() -> IPv4Subnet? {
        #if canImport(Darwin)
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var result: IPv4Subnet?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let addressPointer = entry.pointee.ifa_addr,
                  addressPointer.pointee.sa_family == UInt8(AF_INET),
                  let maskPointer = entry.pointee.ifa_netmask else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name == "en0" else { continue }

            var addressBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            var maskBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let addressLength = socklen_t(addressPointer.pointee.sa_len)
            let maskLength = socklen_t(maskPointer.pointee.sa_len)

            guard getnameinfo(addressPointer, addressLength,
                              &addressBuffer, socklen_t(addressBuffer.count),
                              nil, 0, NI_NUMERICHOST) == 0,
                  getnameinfo(maskPointer, maskLength,
                              &maskBuffer, socklen_t(maskBuffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }

            result = IPv4Subnet(address: String(cString: addressBuffer),
                                netmask: String(cString: maskBuffer))
            if result != nil { break }
        }
        return result
        #else
        return nil
        #endif
    }
}

/// Runs its owner's completion exactly once, whichever queue gets there first.
private final class OnceFlag {
    private var claimed = false
    private let lock = NSLock()

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

/// Thread-safe counter for scan progress.
private final class Counter {
    private var value = 0
    private let lock = NSLock()

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
