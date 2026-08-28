import XCTest
@testable import SweepCore

/// Builds a synthetic frame: flat background plus optional bright discs.
private func frame(width: Int = 160,
                   height: Int = 120,
                   background: Float,
                   noise: Float = 0,
                   discs: [(x: Int, y: Int, radius: Double, peak: Float)] = [],
                   seed: UInt64 = 42) -> GrayImage {
    var generator = SplitMix64(seed: seed)
    var image = GrayImage(width: width, height: height, repeating: background)
    if noise > 0 {
        for y in 0..<height {
            for x in 0..<width {
                image[x, y] = min(1, max(0, image[x, y] + generator.nextUnit() * noise))
            }
        }
    }
    for disc in discs {
        let radius = disc.radius
        let lowY = max(0, Int(Double(disc.y) - radius - 1))
        let highY = min(height - 1, Int(Double(disc.y) + radius + 1))
        let lowX = max(0, Int(Double(disc.x) - radius - 1))
        let highX = min(width - 1, Int(Double(disc.x) + radius + 1))
        guard lowY <= highY, lowX <= highX else { continue }
        for y in lowY...highY {
            for x in lowX...highX {
                let dx = Double(x - disc.x), dy = Double(y - disc.y)
                if (dx * dx + dy * dy).squareRoot() <= radius {
                    image[x, y] = disc.peak
                }
            }
        }
    }
    return image
}

/// Deterministic generator so a failing test fails the same way twice.
private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Signed value in roughly -0.5...0.5.
    mutating func nextUnit() -> Float {
        Float(next() % 10_000) / 10_000.0 - 0.5
    }
}

final class GrayImageTests: XCTestCase {
    func testDifferenceCancelsAmbientAndKeepsTorchReturn() {
        // A lamp burning in both frames, and a glint only in the lit frame.
        let lit = frame(background: 0.2, discs: [(20, 20, 4, 0.95), (100, 60, 3, 0.9)])
        let dark = frame(background: 0.2, discs: [(20, 20, 4, 0.95)])
        let difference = GrayImage.difference(on: lit, off: dark)

        XCTAssertEqual(difference[20, 20], 0, accuracy: 1e-6,
                       "ambient light present in both frames must subtract to zero")
        XCTAssertGreaterThan(difference[100, 60], 0.6,
                             "the torch-only return must survive the subtraction")
    }

    func testDifferenceClampsNegatives() {
        let lit = GrayImage(width: 2, height: 1, pixels: [0.1, 0.9])
        let dark = GrayImage(width: 2, height: 1, pixels: [0.5, 0.2])
        let difference = GrayImage.difference(on: lit, off: dark)
        XCTAssertEqual(difference.pixels[0], 0, "a pixel that darkened is not a return")
        XCTAssertEqual(difference.pixels[1], 0.7, accuracy: 1e-6)
    }

    func testPercentileMatchesKnownDistribution() {
        let pixels = (0..<1000).map { Float($0) / 999.0 }
        let image = GrayImage(width: 1000, height: 1, pixels: pixels)
        XCTAssertEqual(image.percentile(50), 0.5, accuracy: 0.01)
        XCTAssertEqual(image.percentile(99), 0.99, accuracy: 0.01)
        XCTAssertEqual(image.percentile(0), 0.0, accuracy: 0.01)
    }

    func testPercentileOnFlatImage() {
        let image = GrayImage(width: 8, height: 8, repeating: 0.25)
        XCTAssertEqual(image.percentile(99.7), 0.25, accuracy: 1e-6)
    }

    func testDownsampleAveragesRatherThanDropsPixels() {
        // One hot pixel in an otherwise black 2x2 cell must survive as a
        // quarter-value pixel, not disappear.
        var image = GrayImage(width: 2, height: 2, repeating: 0)
        image[1, 1] = 1.0
        let small = image.downsampled(by: 2)
        XCTAssertEqual(small.width, 1)
        XCTAssertEqual(small.pixels[0], 0.25, accuracy: 1e-6)
    }
}

final class BlobDetectorTests: XCTestCase {
    func testFindsTwoSeparateDiscs() {
        let image = frame(background: 0.0, discs: [(30, 30, 3, 0.9), (120, 80, 2.5, 0.8)])
        let blobs = BlobDetector().detect(in: image)
        XCTAssertEqual(blobs.count, 2)
        XCTAssertEqual(blobs[0].peak, 0.9, accuracy: 1e-6, "blobs come back strongest first")
        let centres = blobs.map { ($0.centroid.x, $0.centroid.y) }
        XCTAssertTrue(centres.contains { abs($0.0 - 30) < 1.5 && abs($0.1 - 30) < 1.5 })
        XCTAssertTrue(centres.contains { abs($0.0 - 120) < 1.5 && abs($0.1 - 80) < 1.5 })
    }

    func testNoiseAloneProducesNoDetections() {
        // The regression that matters: a percentile threshold always finds a
        // tail, so without the absolute floor this returns blobs every frame.
        let image = frame(background: 0.03, noise: 0.02, seed: 7)
        let blobs = BlobDetector().detect(in: image)
        XCTAssertTrue(blobs.isEmpty, "sensor noise must not produce candidates, got \(blobs.count)")
    }

    func testRoundnessSeparatesDiscFromStreak() {
        let disc = frame(background: 0, discs: [(80, 60, 5, 0.9)])
        var streak = GrayImage(width: 160, height: 120, repeating: 0)
        for x in 60..<100 { streak[x, 60] = 0.9 }

        let discBlob = BlobDetector().detect(in: disc).first
        let streakBlob = BlobDetector().detect(in: streak).first
        XCTAssertNotNil(discBlob)
        XCTAssertNotNil(streakBlob)
        XCTAssertEqual(discBlob!.discLikeness, 1.0, accuracy: 0.15)
        XCTAssertLessThan(discBlob!.aspect, 1.3)
        XCTAssertLessThan(streakBlob!.discLikeness, 0.1)
        XCTAssertGreaterThan(streakBlob!.aspect, 10, "a lens-flare streak must read as elongated")
    }

    func testRoundnessIsSizeInvariantAcrossRealisticReturnSizes() {
        // The regression behind this metric: bounding-box fill ratio falls to
        // ~0.52 for a small disc, so a fixed threshold on it rejects exactly
        // the tiny returns a pinhole camera produces. discLikeness must not
        // drift with size.
        for radius in [2.0, 3.0, 5.0, 8.0] {
            let image = frame(background: 0, discs: [(80, 60, radius, 0.9)])
            guard let blob = BlobDetector().detect(in: image).first else {
                return XCTFail("expected a blob at radius \(radius)")
            }
            XCTAssertEqual(blob.discLikeness, 1.0, accuracy: 0.2,
                           "radius \(radius) drifted: \(blob.discLikeness)")
            XCTAssertTrue(
                GlintClassifier().classify(GlintFeatures(blob: blob, coreRatio: 8)).isAccepted,
                "a clean disc of radius \(radius) must not be rejected as notRound")
        }
    }

    func testCoreRatioIsHighForHardCoreAndLowForDiffuseGlow() {
        let hard = frame(background: 0.0, discs: [(80, 60, 2, 1.0)])

        var diffuse = GrayImage(width: 160, height: 120, repeating: 0)
        for y in 40..<80 {
            for x in 60..<100 {
                let dx = Double(x - 80), dy = Double(y - 60)
                let distance = (dx * dx + dy * dy).squareRoot()
                diffuse[x, y] = Float(max(0, 1.0 - distance / 20.0)) * 0.9
            }
        }

        let detector = BlobDetector()
        guard let hardBlob = detector.detect(in: hard).first,
              let diffuseBlob = detector.detect(in: diffuse).first else {
            return XCTFail("expected a blob in each image")
        }
        let hardRatio = detector.coreRatio(of: hardBlob, in: hard)
        let diffuseRatio = detector.coreRatio(of: diffuseBlob, in: diffuse)
        XCTAssertGreaterThan(hardRatio, 5.0, "a retroreflection collapses to background fast")
        XCTAssertLessThan(diffuseRatio, 3.0, "a soft glow must not look like a lens")
        XCTAssertGreaterThan(hardRatio, diffuseRatio * 2)
    }

    func testRunawayRegionDoesNotHang() {
        // A floodlit window: essentially the whole frame over threshold.
        let image = frame(background: 0.9, noise: 0.02)
        let blobs = BlobDetector().detect(in: image)
        XCTAssertTrue(blobs.count <= BlobDetector.Options().maxBlobs)
    }
}

final class GlintClassifierTests: XCTestCase {
    private func features(diameter: Double = 6,
                          roundness: Double = 1.02,
                          aspect: Double = 1.05,
                          peak: Float = 0.6,
                          core: Double = 8,
                          depth: Double? = nil) -> GlintFeatures {
        GlintFeatures(pixelDiameter: diameter, roundness: roundness, aspect: aspect,
                      peak: peak, coreRatio: core, depthMeters: depth)
    }

    func testAcceptsALensLikeBlob() {
        let outcome = GlintClassifier().classify(features())
        XCTAssertTrue(outcome.isAccepted)
        XCTAssertGreaterThan(outcome.score, 0.5)
    }

    func testRejectionReasonsAreSpecific() {
        let classifier = GlintClassifier()
        XCTAssertEqual(classifier.classify(features(peak: 0.02)), .rejected(.dim))
        XCTAssertEqual(classifier.classify(features(diameter: 1.0)), .rejected(.tooSmall))
        XCTAssertEqual(classifier.classify(features(diameter: 90)), .rejected(.tooLarge))
        XCTAssertEqual(classifier.classify(features(aspect: 6)), .rejected(.elongated))
        XCTAssertEqual(classifier.classify(features(roundness: 0.2)), .rejected(.notRound))
        XCTAssertEqual(classifier.classify(features(core: 1.1)), .rejected(.noCore))
    }

    func testDepthRulesOutImplausibleSizes() {
        // 6 px across at 60 m would be a half-metre lens.
        let classifier = GlintClassifier(intrinsics: CameraIntrinsics(focalLengthPixels: 700))
        XCTAssertEqual(classifier.classify(features(depth: 60)),
                       .rejected(.implausiblePhysicalSize))
        // The same blob at 1.5 m is about 13 mm — an ordinary small lens.
        XCTAssertTrue(classifier.classify(features(depth: 1.5)).isAccepted)
    }

    func testWithoutIntrinsicsDepthIsIgnoredRatherThanGuessed() {
        let classifier = GlintClassifier(intrinsics: nil)
        XCTAssertTrue(classifier.classify(features(depth: 60)).isAccepted)
    }
}
