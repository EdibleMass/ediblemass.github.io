import XCTest
@testable import SweepCore

final class TorchStrobeTests: XCTestCase {
    /// A clean alternating strobe in a dim room.
    private func strobeSequence(count: Int,
                                dark: Float = 0.08,
                                lit: Float = 0.42,
                                period: TimeInterval = 1.0 / 60.0) -> [FrameSample] {
        (0..<count).map { index in
            FrameSample(timestamp: Double(index) * period,
                        meanLuminance: index % 2 == 0 ? lit : dark)
        }
    }

    func testClassifiesAlternatingFramesOnceWarmedUp() {
        var classifier = TorchStrobeClassifier()
        var phases: [TorchPhase] = []
        for sample in strobeSequence(count: 40) {
            phases.append(classifier.classify(sample))
        }
        let settled = Array(phases.suffix(20))
        XCTAssertFalse(settled.contains(.indeterminate))
        XCTAssertFalse(settled.contains(.transition))
        // Even indices were the lit frames.
        for (offset, phase) in settled.enumerated() {
            let absoluteIndex = phases.count - 20 + offset
            XCTAssertEqual(phase, absoluteIndex % 2 == 0 ? .lit : .dark)
        }
    }

    func testBrightRoomReportsIndeterminateRatherThanClear() {
        // The torch cannot compete with daylight: the two phases differ by
        // almost nothing. The pipeline must say so rather than difference two
        // effectively identical frames and report an empty room.
        var classifier = TorchStrobeClassifier()
        var phases: [TorchPhase] = []
        for index in 0..<40 {
            let value: Float = index % 2 == 0 ? 0.9020 : 0.9000
            phases.append(classifier.classify(FrameSample(timestamp: Double(index) / 60.0,
                                                          meanLuminance: value)))
        }
        XCTAssertTrue(phases.suffix(20).allSatisfy { $0 == .indeterminate })
    }

    func testMidRampFrameIsRejectedAsTransition() {
        var classifier = TorchStrobeClassifier()
        for sample in strobeSequence(count: 30) { _ = classifier.classify(sample) }
        let phase = classifier.classify(FrameSample(timestamp: 1.0, meanLuminance: 0.25))
        XCTAssertEqual(phase, .transition, "an LED caught mid-ramp is not a usable frame")
    }

    func testASingleBlownFrameDoesNotRedefineLit() {
        // Someone's screen sweeps through shot for one frame. The robust
        // percentiles must ignore it, so the next genuine lit frame is still
        // classified as lit rather than demoted to a transition.
        var classifier = TorchStrobeClassifier()
        for sample in strobeSequence(count: 30) { _ = classifier.classify(sample) }
        _ = classifier.classify(FrameSample(timestamp: 0.5, meanLuminance: 1.0))
        let phase = classifier.classify(FrameSample(timestamp: 0.52, meanLuminance: 0.42))
        XCTAssertEqual(phase, .lit)
    }
}

final class StrobePairerTests: XCTestCase {
    func testPairsAdjacentLitAndDarkFrames() {
        var pairer = StrobePairer(maximumInterval: 0.05)
        XCTAssertNil(pairer.offer(timestamp: 0.00, phase: .lit))
        let pair = pairer.offer(timestamp: 0.016, phase: .dark)
        XCTAssertNotNil(pair)
        XCTAssertEqual(pair?.interval ?? 0, 0.016, accuracy: 1e-9)
    }

    func testRefusesToPairAcrossALongGap() {
        // Differencing frames half a second apart turns hand motion into a
        // field of false blobs.
        var pairer = StrobePairer(maximumInterval: 0.05)
        _ = pairer.offer(timestamp: 0.0, phase: .lit)
        XCTAssertNil(pairer.offer(timestamp: 0.6, phase: .dark))
    }

    func testTransitionFramesDoNotDiscardStoredFrames() {
        var pairer = StrobePairer(maximumInterval: 0.05)
        _ = pairer.offer(timestamp: 0.00, phase: .dark)
        XCTAssertNil(pairer.offer(timestamp: 0.01, phase: .transition))
        XCTAssertNotNil(pairer.offer(timestamp: 0.02, phase: .lit))
    }

    func testEachPairIsEmittedOnce() {
        var pairer = StrobePairer(maximumInterval: 0.05)
        _ = pairer.offer(timestamp: 0.0, phase: .lit)
        XCTAssertNotNil(pairer.offer(timestamp: 0.01, phase: .dark))
        XCTAssertNil(pairer.offer(timestamp: 0.02, phase: .dark),
                     "a consumed frame must not be reused for a second pair")
    }
}

final class CandidateTrackerTests: XCTestCase {
    /// A direction rotated `degrees` about the y axis.
    private func direction(degrees: Double) -> Vec3 {
        let radians = degrees * Double.pi / 180
        return Vec3(x: sin(radians), y: 0, z: cos(radians))
    }

    private func observation(at time: TimeInterval,
                             point: Point2,
                             degrees: Double,
                             score: Double = 0.8) -> GlintObservation {
        GlintObservation(timestamp: time,
                         imagePoint: point,
                         viewDirection: direction(degrees: degrees),
                         score: score,
                         features: GlintFeatures(pixelDiameter: 6, roundness: 1.02,
                                                 aspect: 1.0, peak: 0.6, coreRatio: 8))
    }

    func testMergesNearbyObservationsIntoOneCandidate() {
        let tracker = CandidateTracker()
        for index in 0..<10 {
            tracker.add(observation(at: Double(index) * 0.03,
                                    point: Point2(x: 100 + Double(index), y: 80),
                                    degrees: Double(index)))
        }
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(tracker.candidates[0].observationCount, 10)
    }

    func testDistantObservationsStaySeparate() {
        let tracker = CandidateTracker()
        tracker.add(observation(at: 0, point: Point2(x: 20, y: 20), degrees: 0))
        tracker.add(observation(at: 0.03, point: Point2(x: 300, y: 200), degrees: 1))
        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testALongGapStartsANewCandidate() {
        // Otherwise a different object drifting through the same pixels
        // inherits the angular history of the first one.
        let tracker = CandidateTracker()
        tracker.add(observation(at: 0, point: Point2(x: 100, y: 80), degrees: 0))
        tracker.add(observation(at: 5.0, point: Point2(x: 100, y: 80), degrees: 1))
        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testAngularSpanMeasuresTheSweptAngle() {
        let tracker = CandidateTracker()
        for index in 0...20 {
            tracker.add(observation(at: Double(index) * 0.03,
                                    point: Point2(x: 100, y: 80),
                                    degrees: Double(index)))
        }
        XCTAssertEqual(tracker.candidates[0].angularSpanDegrees, 20, accuracy: 0.5)
    }

    func testScrewLikeFlashScoresLowAndLensLikeReturnScoresHigh() {
        // The core discrimination. Both are bright and round; only one keeps
        // returning light as the viewing angle changes.
        let screw = CandidateTracker()
        for index in 0...6 {
            screw.add(observation(at: Double(index) * 0.03,
                                  point: Point2(x: 50, y: 50),
                                  degrees: Double(index) * 0.2))   // ~1.2 degrees total
        }
        let lens = CandidateTracker()
        for index in 0...30 {
            lens.add(observation(at: Double(index) * 0.03,
                                 point: Point2(x: 50, y: 50),
                                 degrees: Double(index)))          // 30 degrees
        }

        XCTAssertLessThan(screw.candidates[0].persistenceScore(), 0.15)
        XCTAssertEqual(lens.candidates[0].persistenceScore(), 1.0, accuracy: 1e-6)
        XCTAssertTrue(screw.significantCandidates().isEmpty,
                      "a flash across a degree of arc is not a finding")
        XCTAssertEqual(lens.significantCandidates().count, 1)
    }

    func testDirectionBufferKeepsSpreadWhenOverfilled() {
        // Holding the phone still for a long time must not evict the angular
        // spread that was already earned.
        var options = CandidateTracker.Options()
        options.directionLimit = 8
        let tracker = CandidateTracker(options: options)
        for index in 0...40 {
            tracker.add(observation(at: Double(index) * 0.03,
                                    point: Point2(x: 100, y: 80),
                                    degrees: Double(index)))
        }
        for index in 0..<100 {
            tracker.add(observation(at: 1.3 + Double(index) * 0.03,
                                    point: Point2(x: 100, y: 80),
                                    degrees: 40))
        }
        XCTAssertGreaterThan(tracker.candidates[0].angularSpanDegrees, 25,
                             "the earned spread must survive a long static tail")
    }
}
