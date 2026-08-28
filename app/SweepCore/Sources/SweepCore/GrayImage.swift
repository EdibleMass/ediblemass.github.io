import Foundation

/// A point in image space, in pixels.
public struct Point2: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: Point2) -> Double {
        let dx = x - other.x, dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// A single-channel image with values nominally in 0...1.
///
/// The pipeline never needs colour. A camera buffer in 4:2:0 already carries
/// luminance as a separate plane, so on device the Y plane is copied straight
/// into `pixels` with no colour conversion at all.
public struct GrayImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public private(set) var pixels: [Float]

    public init(width: Int, height: Int, pixels: [Float]) {
        precondition(width > 0 && height > 0, "image must have positive extent")
        precondition(pixels.count == width * height, "pixel count must equal width * height")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(width: Int, height: Int, repeating value: Float = 0) {
        self.init(width: width,
                  height: height,
                  pixels: [Float](repeating: value, count: width * height))
    }

    /// Builds an image from 8-bit samples, as delivered by a camera's Y plane.
    public init(width: Int, height: Int, bytes: [UInt8]) {
        precondition(bytes.count == width * height, "byte count must equal width * height")
        self.init(width: width,
                  height: height,
                  pixels: bytes.map { Float($0) / 255.0 })
    }

    public subscript(x: Int, y: Int) -> Float {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    public func contains(x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x < width && y < height
    }

    public var count: Int { pixels.count }

    public var mean: Float {
        guard !pixels.isEmpty else { return 0 }
        var total = Float(0)
        for value in pixels { total += value }
        return total / Float(pixels.count)
    }

    /// Percentile by histogram rather than by sorting.
    ///
    /// A sweep frame is hundreds of thousands of pixels and this runs on every
    /// frame pair, so an O(n) pass over a fixed number of bins beats an
    /// O(n log n) sort. The bin width sets the precision of the answer, which
    /// is far finer than the thresholds care about.
    public func percentile(_ p: Double, bins: Int = 1024) -> Float {
        guard !pixels.isEmpty else { return 0 }
        guard bins > 1 else { return mean }
        let target = min(max(p, 0), 100)

        var low = Float.greatestFiniteMagnitude
        var high = -Float.greatestFiniteMagnitude
        for value in pixels {
            low = Swift.min(low, value)
            high = Swift.max(high, value)
        }
        guard high > low else { return low }

        let scale = Float(bins - 1) / (high - low)
        var histogram = [Int](repeating: 0, count: bins)
        for value in pixels {
            let bin = Int((value - low) * scale)
            histogram[Swift.min(Swift.max(bin, 0), bins - 1)] += 1
        }

        let rank = Int((target / 100.0) * Double(pixels.count - 1))
        var cumulative = 0
        for (index, occupants) in histogram.enumerated() {
            cumulative += occupants
            if cumulative > rank {
                return low + Float(index) / scale
            }
        }
        return high
    }

    /// The strobe difference: what the torch brought back, and nothing else.
    ///
    /// Anything lit by the room appears in both frames and subtracts to zero.
    /// Negative results are clamped away — a pixel that got *darker* when the
    /// torch fired is sensor noise or motion, never a retroreflection.
    public static func difference(on: GrayImage, off: GrayImage) -> GrayImage {
        precondition(on.width == off.width && on.height == off.height,
                     "difference requires images of equal size")
        var result = [Float](repeating: 0, count: on.pixels.count)
        for index in 0..<on.pixels.count {
            result[index] = Swift.max(0, on.pixels[index] - off.pixels[index])
        }
        return GrayImage(width: on.width, height: on.height, pixels: result)
    }

    /// Box-downsamples by an integer factor, averaging each cell.
    ///
    /// Used to trade angular resolution for throughput when the device is
    /// thermally throttled. Averaging rather than dropping pixels matters here:
    /// a glint is often a single very bright pixel, and nearest-neighbour
    /// sampling would sometimes discard exactly the pixel being hunted.
    public func downsampled(by factor: Int) -> GrayImage {
        guard factor > 1 else { return self }
        let newWidth = width / factor
        let newHeight = height / factor
        guard newWidth > 0, newHeight > 0 else { return self }

        var result = [Float](repeating: 0, count: newWidth * newHeight)
        let cellArea = Float(factor * factor)
        for y in 0..<newHeight {
            for x in 0..<newWidth {
                var total = Float(0)
                for dy in 0..<factor {
                    for dx in 0..<factor {
                        total += self[x * factor + dx, y * factor + dy]
                    }
                }
                result[y * newWidth + x] = total / cellArea
            }
        }
        return GrayImage(width: newWidth, height: newHeight, pixels: result)
    }
}
