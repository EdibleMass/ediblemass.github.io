import XCTest
@testable import SweepCore

final class FusionTests: XCTestCase {
    private let fusion = Fusion()

    private func evidence(_ channel: SignalChannel, _ strength: Double) -> Evidence {
        Evidence(channel: channel, strength: strength, detail: "test")
    }

    func testMagnetometerAloneNeverSendsSomeoneToSearchAWall() {
        // The invariant this whole app is meant to be judged on. Wall studs,
        // screws and junction boxes are all ferrous metal.
        for strength in [0.5, 0.8, 1.0] {
            XCTAssertEqual(fusion.verdict(evidence: [evidence(.magneticAnomaly, strength)]),
                           .insufficient,
                           "magnetic strength \(strength) must not raise a finding alone")
        }
    }

    func testBluetoothAloneIsNotEnough() {
        XCTAssertEqual(fusion.verdict(evidence: [evidence(.bleProximity, 0.95)]), .insufficient)
    }

    func testAStrongGlintIsEnoughOnItsOwn() {
        XCTAssertEqual(fusion.verdict(evidence: [evidence(.opticalGlint, 0.6)]), .needsLook)
    }

    func testAWeakGlintAloneIsNotEnough() {
        XCTAssertEqual(fusion.verdict(evidence: [evidence(.opticalGlint, 0.2)]), .insufficient)
    }

    func testTwoIndependentWeakChannelsCorroborate() {
        let verdict = fusion.verdict(evidence: [
            evidence(.infraredEmission, 0.45),
            evidence(.depthAnomaly, 0.45)
        ])
        XCTAssertEqual(verdict, .needsLook)
    }

    func testRepeatedEvidenceFromOneChannelDoesNotCorroborateItself() {
        // Three frames of the same weak magnetic wobble is still one channel.
        let verdict = fusion.verdict(evidence: [
            evidence(.magneticAnomaly, 0.9),
            evidence(.magneticAnomaly, 0.9),
            evidence(.magneticAnomaly, 0.9)
        ])
        XCTAssertEqual(verdict, .insufficient)
    }

    func testUserDecisionOutranksScoring() {
        let strong = [evidence(.opticalGlint, 0.99)]
        XCTAssertEqual(fusion.verdict(evidence: strong, disposition: .clearedByUser), .cleared)
        let weak = [evidence(.magneticAnomaly, 0.05)]
        XCTAssertEqual(fusion.verdict(evidence: weak, disposition: .confirmedByUser), .confirmed)
    }

    func testScoreSaturatesRatherThanSumming() {
        // Five weak hints must not add up to a certainty they never earned.
        let many = (0..<5).map { _ in evidence(.magneticAnomaly, 0.4) }
        XCTAssertLessThan(fusion.score(many), 0.35)
        XCTAssertGreaterThan(fusion.score(many), 0)
    }

    func testScoreIsMonotonicInStrength() {
        let weak = fusion.score([evidence(.opticalGlint, 0.3)])
        let strong = fusion.score([evidence(.opticalGlint, 0.9)])
        XCTAssertGreaterThan(strong, weak)
        XCTAssertLessThanOrEqual(strong, 1.0)
    }

    func testEmptyEvidenceIsInsufficient() {
        XCTAssertEqual(fusion.verdict(evidence: []), .insufficient)
    }
}

final class SweepReportTests: XCTestCase {
    func testSummaryAlwaysNamesUncheckedChannels() {
        // A report that says "nothing found" without saying the network scan
        // was blind is the failure mode this product is built to avoid.
        let report = SweepReport(
            startedAt: Date(timeIntervalSince1970: 0),
            finishedAt: Date(timeIntervalSince1970: 180),
            candidates: [],
            gaps: [ChannelGap(channel: .networkService, reason: "client isolation")])
        XCTAssertTrue(report.summary.contains("Nothing to look at"))
        XCTAssertTrue(report.summary.contains("not checked"))
        XCTAssertTrue(report.summary.contains("Network service"))
    }

    func testSummaryCountsFindings() {
        let fusion = Fusion()
        let candidate = fusion.fuse(label: "Shelf",
                                    evidence: [Evidence(channel: .opticalGlint,
                                                        strength: 0.8, detail: "22 degrees")])
        let report = SweepReport(startedAt: Date(), finishedAt: Date(),
                                 candidates: [candidate], gaps: [])
        XCTAssertEqual(report.needsLook.count, 1)
        XCTAssertTrue(report.summary.contains("1 to look at"))
        XCTAssertFalse(report.summary.contains("not checked"))
    }
}

final class SubnetTests: XCTestCase {
    func testParsesCommonHomeSubnet() {
        let subnet = IPv4Subnet(address: "192.168.1.37", netmask: "255.255.255.0")
        XCTAssertNotNil(subnet)
        XCTAssertEqual(subnet?.prefixLength, 24)
        XCTAssertEqual(subnet?.networkAddress.description, "192.168.1.0")
        XCTAssertEqual(subnet?.broadcastAddress.description, "192.168.1.255")
        XCTAssertEqual(subnet?.hostCount, 254)
    }

    func testExcludesNetworkBroadcastAndSelf() {
        let subnet = IPv4Subnet(address: "192.168.1.37", netmask: "255.255.255.0")!
        let hosts = subnet.hostAddresses(excluding: IPv4Address("192.168.1.37"))
        XCTAssertEqual(hosts.count, 253)
        XCTAssertFalse(hosts.contains(IPv4Address("192.168.1.0")!))
        XCTAssertFalse(hosts.contains(IPv4Address("192.168.1.255")!))
        XCTAssertFalse(hosts.contains(IPv4Address("192.168.1.37")!))
        XCTAssertTrue(hosts.contains(IPv4Address("192.168.1.1")!))
        XCTAssertTrue(hosts.contains(IPv4Address("192.168.1.254")!))
    }

    func testRejectsNonContiguousMask() {
        // Guessing a prefix from a broken mask means scanning the wrong hosts.
        XCTAssertNil(IPv4Subnet(address: "10.0.0.1", netmask: "255.0.255.0"))
    }

    func testRejectsMalformedAddresses() {
        XCTAssertNil(IPv4Address("192.168.1"))
        XCTAssertNil(IPv4Address("192.168.1.256"))
        XCTAssertNil(IPv4Address("192.168.1.1.1"))
        XCTAssertNil(IPv4Address("192.168.1.a"))
        XCTAssertNil(IPv4Address(""))
        XCTAssertNil(IPv4Address("192.168..1"))
    }

    func testFlagsOversizedSubnetsInsteadOfScanningThem() {
        // A /16 is 65,534 hosts: minutes of traffic on someone else's network,
        // a flat battery, and something that looks like an attack.
        let big = IPv4Subnet(address: "10.0.0.5", netmask: "255.255.0.0")!
        XCTAssertEqual(big.hostCount, 65534)
        XCTAssertTrue(big.isTooLargeToScan())
        XCTAssertEqual(big.hostAddresses(limit: 1024).count, 1024, "enumeration stays bounded")
    }

    func testSlashThirtyAndAboveDegradeSafely() {
        let tiny = IPv4Subnet(address: "192.168.1.1", netmask: "255.255.255.252")!
        XCTAssertEqual(tiny.hostCount, 2)
        let single = IPv4Subnet(address: "192.168.1.1", netmask: "255.255.255.255")!
        XCTAssertEqual(single.hostAddresses(), [])
    }
}

final class FingerprintTests: XCTestCase {
    private let engine = FingerprintEngine()

    func testIdentifiesAnONVIFCamera() {
        let observation = DeviceObservation(address: "192.168.1.64",
                                            openPorts: [80, 554],
                                            respondsToONVIF: true)
        let evidence = engine.evidence(for: observation)
        XCTAssertNotNil(evidence)
        XCTAssertEqual(evidence?.channel, .networkService)
        XCTAssertGreaterThan(evidence?.strength ?? 0, 0.8)
        XCTAssertTrue(evidence?.detail.contains("192.168.1.64") == true)
    }

    func testIdentifiesCameraByAuthRealm() {
        let observation = DeviceObservation(address: "192.168.1.90",
                                            openPorts: [80],
                                            httpAuthRealm: "IP Camera(C2891)")
        XCTAssertNotNil(engine.evidence(for: observation))
    }

    func testChromecastIsSuppressedRatherThanFlagged() {
        // It answers on HTTP and it is not a camera. Flagging the household
        // media devices every sweep is how users learn to ignore the app.
        let observation = DeviceObservation(address: "192.168.1.20",
                                            openPorts: [80, 8008, 8443],
                                            bonjourServiceTypes: ["_googlecast._tcp"])
        XCTAssertNil(engine.evidence(for: observation))
    }

    func testPrinterIsSuppressed() {
        let observation = DeviceObservation(address: "192.168.1.30",
                                            openPorts: [80, 443],
                                            bonjourServiceTypes: ["_ipp._tcp"])
        XCTAssertNil(engine.evidence(for: observation))
    }

    func testHomeKitCameraIsClearedNotFlagged() {
        let observation = DeviceObservation(address: "192.168.1.40",
                                            openPorts: [80, 554],
                                            respondsToONVIF: true,
                                            bonjourServiceTypes: ["_hap._tcp"])
        XCTAssertNil(engine.evidence(for: observation),
                     "a HomeKit accessory the user paired themselves is not a finding")
    }

    func testAnOrdinaryWebServerIsNotACamera() {
        let observation = DeviceObservation(address: "192.168.1.50",
                                            openPorts: [80, 443],
                                            httpServerHeader: "nginx/1.24.0",
                                            htmlTitle: "Welcome")
        XCTAssertNil(engine.evidence(for: observation))
    }

    func testBonjourServiceListCoversEveryTypeTheRulesReference() {
        // iOS only browses service types declared in NSBonjourServices, so a
        // rule referencing a type absent from that list can never fire.
        var referenced: Set<String> = []
        for rule in FingerprintEngine.bundledRules {
            for matcher in rule.requires {
                if case .bonjourType(let type) = matcher { referenced.insert(type) }
            }
        }
        let declared = Set(FingerprintEngine.bonjourServiceTypes)
        XCTAssertTrue(referenced.isSubset(of: declared),
                      "undeclared service types: \(referenced.subtracting(declared))")
    }

    func testRuleIdentifiersAreUnique() {
        let ids = FingerprintEngine.bundledRules.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}
