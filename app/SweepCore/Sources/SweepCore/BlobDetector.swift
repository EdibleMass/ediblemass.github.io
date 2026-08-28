import Foundation

/// A connected bright region in a difference image.
public struct Blob: Equatable, Sendable {
    public let pixelCount: Int
    public let centroid: Point2
    public let minX: Int
    public let minY: Int
    public let maxX: Int
    public let maxY: Int
    public let peak: Float
    public let total: Float

    public init(pixelCount: Int, centroid: Point2,
                minX: Int, minY: Int, maxX: Int, maxY: Int,
                peak: Float, total: Float) {
        self.pixelCount = pixelCount
        self.centroid = centroid
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
        self.peak = peak
        self.total = total
    }

    public var boundingWidth: Int { maxX - minX + 1 }
    public var boundingHeight: Int { maxY - minY + 1 }

    /// Fraction of the bounding box the blob actually occupies.
    ///
    /// Kept for diagnostics, but *not* used for classification. On a rasterised
    /// disc it is strongly size-dependent — measured at 0.52 for a 5-pixel-wide
    /// return, 0.67 at 11 pixels, approaching π/4 only for large blobs — so any
    /// fixed threshold on it rejects small returns, which are exactly the ones
    /// a pinhole camera produces. Use `discLikeness` instead.
    public var fillRatio: Double {
        Double(pixelCount) / Double(boundingWidth * boundingHeight)
    }

    /// How close the blob is to a filled circle, independent of its size.
    ///
    /// Compares the pixel count against the area of a disc inscribed in the
    /// bounding box. A rasterised disc scores ≈1.03 at every radius from 2
    /// pixels up; a 40×1 lens-flare streak scores 0.03. Very small blobs
    /// overshoot (a 3×3 return scores ≈1.6) because rasterisation is coarse
    /// there, which is why only a lower bound is applied.
    public var discLikeness: Double {
        let radius = Double(max(boundingWidth, boundingHeight) - 1) / 2
        guard radius > 0 else { return 1 }
        return Double(pixelCount) / (Double.pi * radius * radius)
    }

    /// Long side over short side. Round things sit near 1.
    public var aspect: Double {
        let long = Double(max(boundingWidth, boundingHeight))
        let short = Double(max(1, min(boundingWidth, boundingHeight)))
        return long / short
    }

    /// Diameter of a circle with the same area, in pixels.
    public var equivalentDiameter: Double {
        2 * (Double(pixelCount) / Double.pi).squareRoot()
    }
}

/// Finds candidate returns in a strobe difference image.
public struct BlobDetector: Sendable {
    public struct Options: Sendable {
        /// Where to put the threshold. A retroreflected lens is in the extreme
        /// tail of the difference histogram, so this sits very high.
        public var thresholdPercentile: Double = 99.7
        /// Floor beneath which nothing counts however the histogram looks.
        /// Without this, a difference image of pure sensor noise produces a
        /// full set of "detections" every single frame, because a percentile
        /// always finds something in the tail.
        public var absoluteFloor: Float = 0.06
        public var minPixels: Int = 3
        public var maxPixels: Int = 4000
        /// Cap on blobs returned per frame, strongest first. A frame that
        /// exceeds this is usually a mirror or a window, not fifty cameras.
        public var maxBlobs: Int = 64

        public init() {}
    }

    public let options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Extracts blobs by flood fill over 8-connected neighbours.
    public func detect(in image: GrayImage) -> [Blob] {
        let threshold = max(image.percentile(options.thresholdPercentile),
                            options.absoluteFloor)
        var visited = [Bool](repeating: false, count: image.count)
        var blobs: [Blob] = []
        // Reused across flood fills to avoid a fresh allocation per blob.
        var stack: [Int] = []
        stack.reserveCapacity(256)

        for startIndex in 0..<image.count {
            if visited[startIndex] { continue }
            visited[startIndex] = true
            if image.pixels[startIndex] < threshold { continue }

            stack.removeAll(keepingCapacity: true)
            stack.append(startIndex)

            var pixelCount = 0
            var sumX = 0.0, sumY = 0.0
            var minX = Int.max, minY = Int.max
            var maxX = Int.min, maxY = Int.min
            var peak = Float(0)
            var total = Float(0)

            while let index = stack.popLast() {
                let value = image.pixels[index]
                let x = index % image.width
                let y = index / image.width

                pixelCount += 1
                sumX += Double(x)
                sumY += Double(y)
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                peak = max(peak, value)
                total += value

                // Bail out on runaway regions — a floodlit window can otherwise
                // swallow the whole frame and stall the sweep.
                if pixelCount > options.maxPixels { break }

                for dy in -1...1 {
                    for dx in -1...1 where !(dx == 0 && dy == 0) {
                        let nx = x + dx, ny = y + dy
                        guard image.contains(x: nx, y: ny) else { continue }
                        let neighbour = ny * image.width + nx
                        if visited[neighbour] { continue }
                        visited[neighbour] = true
                        if image.pixels[neighbour] >= threshold {
                            stack.append(neighbour)
                        }
                    }
                }
            }

            guard pixelCount >= options.minPixels, pixelCount <= options.maxPixels else { continue }
            blobs.append(Blob(
                pixelCount: pixelCount,
                centroid: Point2(x: sumX / Double(pixelCount), y: sumY / Double(pixelCount)),
                minX: minX, minY: minY, maxX: maxX, maxY: maxY,
                peak: peak, total: total))
        }

        blobs.sort { $0.peak > $1.peak }
        if blobs.count > options.maxBlobs {
            blobs.removeSubrange(options.maxBlobs...)
        }
        return blobs
    }

    /// Ratio of the blob's peak to the ring of image around it.
    ///
    /// This is the shape of the falloff, and it separates a retroreflection
    /// from a diffuse bright patch. A lens throws back a hard core that
    /// collapses to background within a couple of pixels; a white wall lit by
    /// the torch, or a smear of dust, fades gently and scores near 1.
    public func coreRatio(of blob: Blob,
                          in image: GrayImage,
                          innerScale: Double = 1.5,
                          outerScale: Double = 3.0) -> Double {
        let radius = max(1.0, blob.equivalentDiameter / 2)
        let inner = radius * innerScale
        let outer = radius * outerScale
        let cx = blob.centroid.x, cy = blob.centroid.y

        var total = Double(0)
        var samples = 0
        let lowY = max(0, Int(cy - outer)), highY = min(image.height - 1, Int(cy + outer))
        let lowX = max(0, Int(cx - outer)), highX = min(image.width - 1, Int(cx + outer))
        guard lowY <= highY, lowX <= highX else { return 1 }

        for y in lowY...highY {
            for x in lowX...highX {
                let dx = Double(x) - cx, dy = Double(y) - cy
                let distance = (dx * dx + dy * dy).squareRoot()
                if distance >= inner && distance <= outer {
                    total += Double(image[x, y])
                    samples += 1
                }
            }
        }
        guard samples > 0 else { return 1 }
        let annulusMean = total / Double(samples)
        // Epsilon keeps a perfectly black surround from reporting an infinite
        // ratio, which would let a single hot noise pixel outrank a real lens.
        return Double(blob.peak) / max(annulusMean, 1e-4)
    }
}
