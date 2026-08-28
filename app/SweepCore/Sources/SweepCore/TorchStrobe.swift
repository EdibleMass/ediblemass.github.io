import Foundation

/// One frame's worth of what the strobe classifier needs to know.
public struct FrameSample: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let meanLuminance: Float

    public init(timestamp: TimeInterval, meanLuminance: Float) {
        self.timestamp = timestamp
        self.meanLuminance = meanLuminance
    }
}

/// Which half of the strobe cycle a frame belongs to.
public enum TorchPhase: String, Equatable, Sendable {
    /// Captured with the torch fully on.
    case lit
    /// Captured with the torch fully off.
    case dark
    /// Caught mid-ramp. Unusable — the difference would be a fraction of the
    /// real return and would drift the threshold.
    case transition
    /// The torch is making no measurable difference to the frame. Either the
    /// room is far too bright, the subject is out of the torch's range, or the
    /// LED is being thermally throttled. Never treat this as "nothing found".
    case indeterminate
}

/// Decides which frames were lit and which were dark by *measuring*, never by
/// trusting the command that was issued.
///
/// `setTorchModeOn(level:)` returns before the LED has changed, the LED ramps
/// rather than switching, and frame delivery is a third independent pipeline.
/// Assuming a frame is lit because the torch was told to be on is the classic
/// way to end up differencing two lit frames and finding nothing at all.
public struct TorchStrobeClassifier {
    public struct Options: Sendable {
        /// How far above the dark level a frame must sit to count as lit.
        public var litFraction: Float = 0.65
        /// How far below the lit level a frame must sit to count as dark.
        public var darkFraction: Float = 0.35
        /// Minimum lit-to-dark spread before the torch is considered effective.
        public var minimumContrast: Float = 0.012
        /// How many recent frames define the current lit and dark levels.
        public var windowSize: Int = 24

        public init() {}
    }

    public let options: Options
    private var window: [Float] = []

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Feeds one frame and returns its phase.
    ///
    /// The lit and dark reference levels come from robust percentiles of a
    /// sliding window rather than from the running min and max, so a single
    /// blown-out frame — someone's phone screen sweeping through shot — does
    /// not redefine "lit" for the next second of capture.
    public mutating func classify(_ sample: FrameSample) -> TorchPhase {
        window.append(sample.meanLuminance)
        if window.count > options.windowSize {
            window.removeFirst(window.count - options.windowSize)
        }
        // Until the window holds both halves of a cycle there is nothing to
        // compare against.
        guard window.count >= 4 else { return .indeterminate }

        let sorted = window.sorted()
        let darkLevel = sorted[max(0, Int(Double(sorted.count - 1) * 0.10))]
        let litLevel = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.90))]
        let contrast = litLevel - darkLevel
        guard contrast >= options.minimumContrast else { return .indeterminate }

        let value = sample.meanLuminance
        if value >= darkLevel + options.litFraction * contrast { return .lit }
        if value <= darkLevel + options.darkFraction * contrast { return .dark }
        return .transition
    }

    /// Clears the history. Call when capture restarts or the torch level changes.
    public mutating func reset() {
        window.removeAll(keepingCapacity: true)
    }
}

/// Pairs each lit frame with the nearest dark frame in time.
///
/// Frames arrive one at a time, so the pairer keeps the most recent usable
/// frame of each phase and emits a pair as soon as it holds one of each within
/// the allowed interval. Pairing across too long a gap is what turns hand
/// motion into a field of false blobs, so `maximumInterval` is deliberately
/// tight.
public struct StrobePairer {
    public struct Pair: Equatable, Sendable {
        public let lit: TimeInterval
        public let dark: TimeInterval
        public var interval: TimeInterval { abs(lit - dark) }
    }

    public var maximumInterval: TimeInterval

    private var lastLit: TimeInterval?
    private var lastDark: TimeInterval?

    public init(maximumInterval: TimeInterval = 0.06) {
        self.maximumInterval = maximumInterval
    }

    /// Offers a classified frame; returns a pair when one completes.
    public mutating func offer(timestamp: TimeInterval, phase: TorchPhase) -> Pair? {
        switch phase {
        case .lit:
            lastLit = timestamp
        case .dark:
            lastDark = timestamp
        case .transition, .indeterminate:
            // Deliberately keeps the stored frames: a transition between a
            // usable dark frame and the lit frame that follows it does not
            // invalidate either one.
            return nil
        }

        guard let lit = lastLit, let dark = lastDark else { return nil }
        guard abs(lit - dark) <= maximumInterval else { return nil }

        lastLit = nil
        lastDark = nil
        return Pair(lit: lit, dark: dark)
    }

    public mutating func reset() {
        lastLit = nil
        lastDark = nil
    }
}
