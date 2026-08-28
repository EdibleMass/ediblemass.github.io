import Foundation

/// What a probe learned about one host. Every field is optional because a
/// device may answer on one port and ignore everything else.
public struct DeviceObservation: Equatable, Sendable {
    public var address: String
    public var openPorts: Set<Int>
    public var httpServerHeader: String?
    public var httpAuthRealm: String?
    public var htmlTitle: String?
    public var rtspServerHeader: String?
    public var respondsToONVIF: Bool
    public var bonjourServiceTypes: Set<String>
    public var bonjourName: String?

    public init(address: String,
                openPorts: Set<Int> = [],
                httpServerHeader: String? = nil,
                httpAuthRealm: String? = nil,
                htmlTitle: String? = nil,
                rtspServerHeader: String? = nil,
                respondsToONVIF: Bool = false,
                bonjourServiceTypes: Set<String> = [],
                bonjourName: String? = nil) {
        self.address = address
        self.openPorts = openPorts
        self.httpServerHeader = httpServerHeader
        self.httpAuthRealm = httpAuthRealm
        self.htmlTitle = htmlTitle
        self.rtspServerHeader = rtspServerHeader
        self.respondsToONVIF = respondsToONVIF
        self.bonjourServiceTypes = bonjourServiceTypes
        self.bonjourName = bonjourName
    }
}

/// A single condition on an observation.
public enum Matcher: Equatable, Sendable {
    case httpServerContains(String)
    case authRealmContains(String)
    case htmlTitleContains(String)
    case rtspServerContains(String)
    case bonjourNameContains(String)
    case bonjourType(String)
    case portOpen(Int)
    case onvifResponds

    public func matches(_ observation: DeviceObservation) -> Bool {
        func has(_ haystack: String?, _ needle: String) -> Bool {
            guard let haystack else { return false }
            return haystack.lowercased().contains(needle.lowercased())
        }
        switch self {
        case .httpServerContains(let value): return has(observation.httpServerHeader, value)
        case .authRealmContains(let value): return has(observation.httpAuthRealm, value)
        case .htmlTitleContains(let value): return has(observation.htmlTitle, value)
        case .rtspServerContains(let value): return has(observation.rtspServerHeader, value)
        case .bonjourNameContains(let value): return has(observation.bonjourName, value)
        case .bonjourType(let value):
            return observation.bonjourServiceTypes.contains { $0.lowercased() == value.lowercased() }
        case .portOpen(let port): return observation.openPorts.contains(port)
        case .onvifResponds: return observation.respondsToONVIF
        }
    }
}

public enum DeviceKind: String, Equatable, Sendable {
    case camera
    /// A device that is a camera but is almost certainly the user's own, and
    /// should be cleared rather than flagged.
    case knownGoodCamera
    /// Not a camera at all. Matching one of these suppresses the finding.
    case notACamera
}

public struct FingerprintRule: Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let kind: DeviceKind
    /// Every matcher must hold.
    public let requires: [Matcher]
    /// 0...1 — how much a match should move the network channel's strength.
    public let confidence: Double

    public init(id: String, displayName: String, kind: DeviceKind,
                requires: [Matcher], confidence: Double) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.requires = requires
        self.confidence = confidence
    }

    public func matches(_ observation: DeviceObservation) -> Bool {
        !requires.isEmpty && requires.allSatisfy { $0.matches(observation) }
    }
}

public struct FingerprintMatch: Equatable, Sendable {
    public let rule: FingerprintRule
    public var confidence: Double { rule.confidence }
}

public struct FingerprintEngine: Sendable {
    public let rules: [FingerprintRule]

    public init(rules: [FingerprintRule] = FingerprintEngine.bundledRules) {
        self.rules = rules
    }

    public func matches(for observation: DeviceObservation) -> [FingerprintMatch] {
        rules.filter { $0.matches(observation) }
            .map(FingerprintMatch.init)
            .sorted { $0.confidence > $1.confidence }
    }

    /// Evidence for the network channel, or nil when the host looks like
    /// something that is not a camera, or is one the user already owns.
    ///
    /// Suppression is as important as detection here: an app that flags the
    /// household Chromecast and HomePod every sweep teaches its user to ignore
    /// it, and the one time it is right they will ignore that too.
    public func evidence(for observation: DeviceObservation) -> Evidence? {
        let found = matches(for: observation)
        guard !found.isEmpty else { return nil }
        if found.contains(where: { $0.rule.kind == .notACamera }) { return nil }
        if found.contains(where: { $0.rule.kind == .knownGoodCamera }) { return nil }
        guard let best = found.first(where: { $0.rule.kind == .camera }) else { return nil }
        return Evidence(channel: .networkService,
                        strength: best.confidence,
                        detail: "\(observation.address) — \(best.rule.displayName)")
    }

    /// Ports that carry most consumer camera stacks. Deliberately short: each
    /// extra port multiplies the traffic a scan puts on someone else's network.
    public static let cameraPorts: [Int] = [80, 443, 554, 8000, 8080, 8443, 8554, 8899, 34567, 37777]

    /// Bonjour service types the app declares in `NSBonjourServices`.
    ///
    /// iOS will only browse types listed in the Info.plist, so this array and
    /// that plist entry have to agree — a type added here without being added
    /// there silently returns nothing.
    public static let bonjourServiceTypes: [String] = [
        "_rtsp._tcp", "_onvif._tcp", "_http._tcp", "_https._tcp",
        "_axis-video._tcp", "_dahua._tcp", "_hap._tcp",
        "_googlecast._tcp", "_ipp._tcp", "_printer._tcp",
        "_raop._tcp", "_sonos._tcp", "_airplay._tcp"
    ]

    /// A starting table, not an authority.
    ///
    /// These patterns come from publicly documented banners and are the sort
    /// of thing that shifts with firmware. Anything shipping to users needs
    /// this validated against real hardware and updated as a signed bundle
    /// resource — which is also why the app makes no network call of its own
    /// during a sweep to fetch it.
    public static let bundledRules: [FingerprintRule] = [
        FingerprintRule(id: "onvif.generic",
                        displayName: "ONVIF camera service",
                        kind: .camera,
                        requires: [.onvifResponds],
                        confidence: 0.85),
        FingerprintRule(id: "rtsp.port",
                        displayName: "RTSP video stream",
                        kind: .camera,
                        requires: [.portOpen(554)],
                        confidence: 0.55),
        FingerprintRule(id: "rtsp.banner.dvr",
                        displayName: "DVR-style RTSP server",
                        kind: .camera,
                        requires: [.rtspServerContains("H264DVR")],
                        confidence: 0.80),
        FingerprintRule(id: "rtsp.banner.hipcam",
                        displayName: "Hipcam RTSP server",
                        kind: .camera,
                        requires: [.rtspServerContains("Hipcam")],
                        confidence: 0.85),
        FingerprintRule(id: "rtsp.banner.generic",
                        displayName: "Generic RTSP camera server",
                        kind: .camera,
                        requires: [.rtspServerContains("Rtsp Server")],
                        confidence: 0.70),
        FingerprintRule(id: "http.realm.ipcamera",
                        displayName: "Web login labelled as a camera",
                        kind: .camera,
                        requires: [.authRealmContains("IP Camera")],
                        confidence: 0.80),
        FingerprintRule(id: "http.realm.netcam",
                        displayName: "Web login labelled as a camera",
                        kind: .camera,
                        requires: [.authRealmContains("NetworkCamera")],
                        confidence: 0.80),
        FingerprintRule(id: "http.title.webcam",
                        displayName: "Camera web interface",
                        kind: .camera,
                        requires: [.htmlTitleContains("webcam")],
                        confidence: 0.55),
        FingerprintRule(id: "port.xmeye",
                        displayName: "XMeye/Sofia recorder port",
                        kind: .camera,
                        requires: [.portOpen(34567)],
                        confidence: 0.75),
        FingerprintRule(id: "port.dahua",
                        displayName: "Dahua service port",
                        kind: .camera,
                        requires: [.portOpen(37777)],
                        confidence: 0.75),
        FingerprintRule(id: "bonjour.axis",
                        displayName: "Axis video service",
                        kind: .camera,
                        requires: [.bonjourType("_axis-video._tcp")],
                        confidence: 0.85),
        FingerprintRule(id: "bonjour.onvif",
                        displayName: "ONVIF service advertisement",
                        kind: .camera,
                        requires: [.bonjourType("_onvif._tcp")],
                        confidence: 0.85),

        // Suppression rules. These stop the obvious household devices from
        // being reported every single sweep.
        FingerprintRule(id: "exclude.homekit",
                        displayName: "HomeKit accessory",
                        kind: .knownGoodCamera,
                        requires: [.bonjourType("_hap._tcp")],
                        confidence: 0.60),
        FingerprintRule(id: "exclude.chromecast",
                        displayName: "Chromecast",
                        kind: .notACamera,
                        requires: [.bonjourType("_googlecast._tcp")],
                        confidence: 0.90),
        FingerprintRule(id: "exclude.printer.ipp",
                        displayName: "Printer",
                        kind: .notACamera,
                        requires: [.bonjourType("_ipp._tcp")],
                        confidence: 0.90),
        FingerprintRule(id: "exclude.printer",
                        displayName: "Printer",
                        kind: .notACamera,
                        requires: [.bonjourType("_printer._tcp")],
                        confidence: 0.90),
        FingerprintRule(id: "exclude.sonos",
                        displayName: "Sonos speaker",
                        kind: .notACamera,
                        requires: [.bonjourType("_sonos._tcp")],
                        confidence: 0.90),
        FingerprintRule(id: "exclude.airplay",
                        displayName: "AirPlay receiver",
                        kind: .notACamera,
                        requires: [.bonjourType("_raop._tcp")],
                        confidence: 0.85)
    ]
}
