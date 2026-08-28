import Foundation

/// A 3-vector.
///
/// Deliberately hand-rolled rather than `simd`: `simd` is a Darwin framework,
/// and keeping this type in plain Swift is what lets the whole scoring layer
/// build and run its tests on Linux CI. The iOS layer converts at the boundary.
public struct Vec3: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(x: 0, y: 0, z: 0)

    public var length: Double { (x * x + y * y + z * z).squareRoot() }

    public var normalized: Vec3 {
        let magnitude = length
        guard magnitude > 1e-12 else { return Vec3(x: 0, y: 0, z: 1) }
        return Vec3(x: x / magnitude, y: y / magnitude, z: z / magnitude)
    }

    public func dot(_ other: Vec3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    /// Angle between two directions, in degrees.
    public func angle(to other: Vec3) -> Double {
        let cosine = normalized.dot(other.normalized)
        return acos(min(max(cosine, -1), 1)) * 180.0 / Double.pi
    }

    public static func - (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z)
    }

    public static func + (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(x: lhs.x + rhs.x, y: lhs.y + rhs.y, z: lhs.z + rhs.z)
    }
}

/// The bits of the camera model the scoring needs to reason about real size.
public struct CameraIntrinsics: Equatable, Sendable {
    /// Focal length expressed in pixels of the image actually being processed.
    /// If frames are downsampled before detection, scale this to match.
    public let focalLengthPixels: Double

    public init(focalLengthPixels: Double) {
        self.focalLengthPixels = focalLengthPixels
    }

    /// Converts an apparent size in pixels at a known distance into metres.
    ///
    /// This is what lets the classifier reject a bright speck that would have
    /// to be four metres across to explain the pixels it occupies, and equally
    /// a "lens" that would have to be a tenth of a millimetre.
    public func physicalSize(pixelSize: Double, depthMeters: Double) -> Double {
        guard focalLengthPixels > 0 else { return 0 }
        return pixelSize * depthMeters / focalLengthPixels
    }
}
