import Foundation

public struct IPv4Address: Equatable, Hashable, Comparable, CustomStringConvertible, Sendable {
    public let raw: UInt32

    public init(raw: UInt32) {
        self.raw = raw
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            // Rejects "01", "+1" and "1 " as well as out-of-range octets:
            // a permissive parser here would silently scan the wrong subnet.
            guard part.count <= 3, !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let octet = UInt32(part), octet <= 255 else { return nil }
            value = (value << 8) | octet
        }
        self.raw = value
    }

    public var description: String {
        "\((raw >> 24) & 0xFF).\((raw >> 16) & 0xFF).\((raw >> 8) & 0xFF).\(raw & 0xFF)"
    }

    public static func < (lhs: IPv4Address, rhs: IPv4Address) -> Bool { lhs.raw < rhs.raw }
}

/// An IPv4 subnet, derived from the interface address and netmask the device
/// reports for its own Wi-Fi interface.
public struct IPv4Subnet: Equatable, Sendable {
    public let address: IPv4Address
    public let prefixLength: Int

    public init(address: IPv4Address, prefixLength: Int) {
        precondition((0...32).contains(prefixLength), "prefix length must be 0...32")
        self.address = address
        self.prefixLength = prefixLength
    }

    /// Fails on a non-contiguous mask rather than guessing. Anything other
    /// than a run of ones followed by a run of zeroes is not a mask this can
    /// enumerate, and quietly picking a prefix would scan the wrong hosts.
    public init?(address: String, netmask: String) {
        guard let parsedAddress = IPv4Address(address),
              let parsedMask = IPv4Address(netmask) else { return nil }
        let mask = parsedMask.raw
        // A valid mask is a run of ones then a run of zeroes, so the prefix
        // length is 32 minus the trailing zeroes. Rebuilding the mask from
        // that prefix and demanding it match is what rejects a mask like
        // 255.0.255.0, where a prefix can be computed but means nothing.
        let trailingZeros = mask == 0 ? 32 : mask.trailingZeroBitCount
        let prefix = 32 - trailingZeros
        guard prefix >= 0, prefix <= 32 else { return nil }
        let rebuilt: UInt32 = prefix == 0 ? 0 : (UInt32.max << (32 - UInt32(prefix)))
        guard rebuilt == mask else { return nil }
        self.init(address: parsedAddress, prefixLength: prefix)
    }

    public var maskRaw: UInt32 {
        prefixLength == 0 ? 0 : (UInt32.max << (32 - UInt32(prefixLength)))
    }

    public var networkAddress: IPv4Address { IPv4Address(raw: address.raw & maskRaw) }

    public var broadcastAddress: IPv4Address { IPv4Address(raw: address.raw | ~maskRaw) }

    /// Addressable hosts, excluding network and broadcast.
    public var hostCount: Int {
        guard prefixLength <= 30 else { return prefixLength == 32 ? 1 : 2 }
        return Int(pow(2.0, Double(32 - prefixLength))) - 2
    }

    /// Above this, a connect sweep is no longer something to run on someone
    /// else's network from a phone: a /16 is 65,534 hosts, which is minutes of
    /// traffic, a flat battery, and a scan that looks like an attack.
    public func isTooLargeToScan(limit: Int = 1024) -> Bool { hostCount > limit }

    /// The hosts to probe, in order, with the device's own address left out.
    public func hostAddresses(excluding own: IPv4Address? = nil, limit: Int = 1024) -> [IPv4Address] {
        guard prefixLength <= 30 else { return [] }
        let first = networkAddress.raw &+ 1
        let last = broadcastAddress.raw &- 1
        guard first <= last else { return [] }

        var result: [IPv4Address] = []
        result.reserveCapacity(min(hostCount, limit))
        var current = first
        while current <= last && result.count < limit {
            if own?.raw != current {
                result.append(IPv4Address(raw: current))
            }
            // Guards the top of the address space, where &+ 1 would wrap.
            if current == UInt32.max { break }
            current &+= 1
        }
        return result
    }
}
