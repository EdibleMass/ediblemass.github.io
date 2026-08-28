import Foundation

/// Everything the classifier judges a single blob on.
public struct GlintFeatures: Equatable, Sendable {
    public var pixelDiameter: Double
    /// Size-invariant circularity — see `Blob.discLikeness`.
    public var roundness: Double
    public var aspect: Double
    public var peak: Float
    public var coreRatio: Double
    /// Distance to the blob, when the device has a depth sensor and the
    /// reading at that pixel is usable.
    public var depthMeters: Double?

    public init(pixelDiameter: Double,
                roundness: Double,
                aspect: Double,
                peak: Float,
                coreRatio: Double,
                depthMeters: Double? = nil) {
        self.pixelDiameter = pixelDiameter
        self.roundness = roundness
        self.aspect = aspect
        self.peak = peak
        self.coreRatio = coreRatio
        self.depthMeters = depthMeters
    }

    public init(blob: Blob, coreRatio: Double, depthMeters: Double? = nil) {
        self.init(pixelDiameter: blob.equivalentDiameter,
                  roundness: blob.discLikeness,
                  aspect: blob.aspect,
                  peak: blob.peak,
                  coreRatio: coreRatio,
                  depthMeters: depthMeters)
    }
}

/// Why a blob was thrown out. Surfaced in the debug view so a field failure
/// can be diagnosed without a rebuild — "everything was rejected as `dim`"
/// points at the torch, "everything was `notRound`" points at motion blur.
public enum GlintRejection: String, Equatable, Sendable {
    case tooSmall
    case tooLarge
    case notRound
    case elongated
    case noCore
    case dim
    case implausiblePhysicalSize
}

public enum GlintOutcome: Equatable, Sendable {
    case accepted(score: Double)
    case rejected(GlintRejection)

    public var score: Double {
        if case .accepted(let value) = self { return value }
        return 0
    }

    public var isAccepted: Bool {
        if case .accepted = self { return true }
        return false
    }
}

/// Judges a single observation of a blob.
///
/// This is deliberately only half the decision. Every feature here can be
/// mimicked by a screw head or a bead of glass in one frame; what actually
/// separates a lens from clutter is how the return behaves as the viewing
/// angle changes, which is `CandidateTracker`'s job. This stage exists to
/// throw out the obvious so the tracker has less to follow.
public struct GlintClassifier: Sendable {
    public struct Thresholds: Sendable {
        public var minPixelDiameter: Double = 2.0
        public var maxPixelDiameter: Double = 40.0
        /// Lower bound on `Blob.discLikeness`. A rasterised disc sits near
        /// 1.03 at any size; ragged, partially-thresholded returns sit lower,
        /// so this leaves generous headroom while still excluding streaks.
        public var minRoundness: Double = 0.60
        public var maxAspect: Double = 2.2
        public var minCoreRatio: Double = 2.0
        public var minPeak: Float = 0.10
        /// Plausible lens apertures, in millimetres. A pinhole camera's optic
        /// is around a millimetre; a large dome camera is a few centimetres.
        public var minPhysicalMillimetres: Double = 0.8
        public var maxPhysicalMillimetres: Double = 60.0

        public init() {}
    }

    public let thresholds: Thresholds
    public let intrinsics: CameraIntrinsics?

    public init(thresholds: Thresholds = Thresholds(), intrinsics: CameraIntrinsics? = nil) {
        self.thresholds = thresholds
        self.intrinsics = intrinsics
    }

    public func classify(_ features: GlintFeatures) -> GlintOutcome {
        if features.peak < thresholds.minPeak { return .rejected(.dim) }
        if features.pixelDiameter < thresholds.minPixelDiameter { return .rejected(.tooSmall) }
        if features.pixelDiameter > thresholds.maxPixelDiameter { return .rejected(.tooLarge) }
        if features.aspect > thresholds.maxAspect { return .rejected(.elongated) }
        if features.roundness < thresholds.minRoundness { return .rejected(.notRound) }
        if features.coreRatio < thresholds.minCoreRatio { return .rejected(.noCore) }

        // With depth available the apparent size becomes a real size, which
        // rules out both the distant streetlight and the nearby fleck of dust.
        if let depth = features.depthMeters, let intrinsics, depth > 0 {
            let millimetres = intrinsics.physicalSize(pixelSize: features.pixelDiameter,
                                                      depthMeters: depth) * 1000
            if millimetres < thresholds.minPhysicalMillimetres
                || millimetres > thresholds.maxPhysicalMillimetres {
                return .rejected(.implausiblePhysicalSize)
            }
        }

        return .accepted(score: score(features))
    }

    /// Blends the surviving features into 0...1.
    ///
    /// Core ratio dominates because it is the one feature tied to the physics
    /// of retroreflection rather than to the shape of an arbitrary bright spot.
    private func score(_ features: GlintFeatures) -> Double {
        let core = normalise(features.coreRatio, from: thresholds.minCoreRatio, to: 12.0)
        let round = normalise(features.roundness, from: thresholds.minRoundness, to: 1.05)
        let bright = normalise(Double(features.peak), from: Double(thresholds.minPeak), to: 0.7)
        let combined = 0.55 * core + 0.25 * round + 0.20 * bright
        return min(max(combined, 0), 1)
    }

    private func normalise(_ value: Double, from low: Double, to high: Double) -> Double {
        guard high > low else { return 0 }
        return min(max((value - low) / (high - low), 0), 1)
    }
}
