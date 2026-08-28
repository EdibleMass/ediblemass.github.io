import AVFoundation
import Combine
import CoreGraphics
import CoreMedia
import Foundation
import SweepCore

/// Live state of an optical sweep, published to the UI.
struct SweepStatus {
    var candidates: [GlintCandidate] = []
    var framesProcessed: Int = 0
    /// Dimensions of the image candidates were detected in. Changes when
    /// thermal throttling alters the downsample factor, so the UI must read it
    /// rather than assume a fixed size.
    var processedSize: CGSize = .zero
    var pairsProcessed: Int = 0
    /// Set when the torch is making no measurable difference, which means the
    /// sweep is not working and the user must be told rather than shown a
    /// reassuring empty list.
    var torchIneffective: Bool = false
    var rejectionCounts: [GlintRejection: Int] = [:]
}

/// Drives capture, strobes the torch, and turns frame pairs into candidates.
///
/// Everything heavy happens on `processingQueue`; only immutable snapshots
/// cross to the main actor.
final class SweepEngine: NSObject, ObservableObject {
    @Published private(set) var status = SweepStatus()
    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "sweep.session")
    private let processingQueue = DispatchQueue(label: "sweep.processing", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let attitude = AttitudeProvider()

    private var device: AVCaptureDevice?
    private var torchTimer: DispatchSourceTimer?
    private var torchIsOn = false

    // Owned by processingQueue.
    private var classifier = TorchStrobeClassifier()
    private var pairer = StrobePairer()
    private var tracker = CandidateTracker()
    private var glintClassifier = GlintClassifier()
    private let detector = BlobDetector()
    private var recentFrames: [TimeInterval: GrayImage] = [:]
    private var frameCount = 0
    private var pairCount = 0
    private var rejections: [GlintRejection: Int] = [:]
    private var indeterminateStreak = 0
    private var lastProcessedSize = CGSize.zero

    /// How long each half of the strobe cycle lasts.
    ///
    /// At 40 ms the LED has settled well before the next frame is captured,
    /// and a pair spans at most ~50 ms of hand motion. Faster switching pairs
    /// tighter in time but risks catching more frames mid-ramp; iOS also
    /// throttles the torch if it is driven hard for long.
    private let strobeHalfPeriod: TimeInterval = 0.040

    /// Downsample factor applied to every frame before detection.
    private var downsampleFactor = 2

    // MARK: - Lifecycle

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.configureSessionIfNeeded()
            } catch {
                DispatchQueue.main.async { self.lastError = error.localizedDescription }
                return
            }
            self.resetPipeline()
            self.attitude.start()
            if !self.session.isRunning { self.session.startRunning() }
            self.startStrobe()
            DispatchQueue.main.async { self.isRunning = true }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.stopStrobe()
            self.attitude.stop()
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    /// Snapshot of the candidates worth showing, for handing to fusion.
    func significantCandidates() -> [GlintCandidate] {
        processingQueue.sync { tracker.significantCandidates() }
    }

    // MARK: - Configuration

    private enum ConfigurationError: LocalizedError {
        case noCamera
        case noTorch

        var errorDescription: String? {
            switch self {
            case .noCamera: return "No rear camera is available on this device."
            case .noTorch:
                return "This device has no torch, so the sweep cannot light the room."
            }
        }
    }

    private var isConfigured = false

    private func configureSessionIfNeeded() throws {
        guard !isConfigured else { return }

        // The ultra-wide covers far more of a room per second of sweeping.
        // Falling back to the wide angle keeps older devices working, with
        // narrower coverage per pass.
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera],
            mediaType: .video,
            position: .back)
        guard let camera = discovery.devices.first else { throw ConfigurationError.noCamera }
        guard camera.hasTorch else { throw ConfigurationError.noTorch }
        device = camera

        session.beginConfiguration()
        session.sessionPreset = .hd1280x720

        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw ConfigurationError.noCamera
        }
        session.addInput(input)

        // Bi-planar YCbCr so plane 0 is luminance and no conversion is needed.
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String:
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        // Dropping late frames is correct here: a stale frame paired with a
        // current one is a difference image full of motion.
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: processingQueue)
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            throw ConfigurationError.noCamera
        }
        session.addOutput(videoOutput)
        session.commitConfiguration()

        try lockExposure(on: camera)
        isConfigured = true
    }

    /// Pins exposure, focus and white balance for the whole sweep.
    ///
    /// Without this, auto-exposure chases the torch: it darkens the lit frames
    /// and brightens the dark ones until the difference image is mostly noise,
    /// which looks exactly like a room with nothing in it.
    private func lockExposure(on camera: AVCaptureDevice) throws {
        try camera.lockForConfiguration()
        defer { camera.unlockForConfiguration() }

        if camera.isExposureModeSupported(.custom) {
            let duration = CMTimeMake(value: 1, timescale: 250)
            let iso = max(camera.activeFormat.minISO,
                          min(camera.activeFormat.maxISO, 100))
            camera.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
        } else if camera.isExposureModeSupported(.locked) {
            camera.exposureMode = .locked
        }

        if camera.isWhiteBalanceModeSupported(.locked) {
            camera.whiteBalanceMode = .locked
        }
        if camera.isFocusModeSupported(.locked) {
            // Fixed at a typical sweep distance rather than hunting, which
            // would blur candidates in and out across the very frames the
            // tracker is trying to associate.
            camera.setFocusModeLocked(lensPosition: 0.7, completionHandler: nil)
        }
    }

    // MARK: - Torch strobe

    private func startStrobe() {
        let timer = DispatchSource.makeTimerSource(queue: sessionQueue)
        timer.schedule(deadline: .now(), repeating: strobeHalfPeriod)
        timer.setEventHandler { [weak self] in self?.toggleTorch() }
        torchTimer = timer
        timer.resume()
    }

    private func stopStrobe() {
        torchTimer?.cancel()
        torchTimer = nil
        setTorch(on: false)
    }

    private func toggleTorch() {
        torchIsOn.toggle()
        setTorch(on: torchIsOn)
    }

    private func setTorch(on: Bool) {
        guard let device, device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if on {
                // Full brightness: retroreflected return falls off with the
                // square of distance, and the useful sweep range is metres.
                try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
            } else {
                device.torchMode = .off
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.lastError = "Torch unavailable: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Pipeline

    private func resetPipeline() {
        processingQueue.sync {
            classifier.reset()
            pairer.reset()
            tracker.reset()
            recentFrames.removeAll()
            frameCount = 0
            pairCount = 0
            rejections.removeAll()
            indeterminateStreak = 0
        }
        DispatchQueue.main.async { [weak self] in self?.status = SweepStatus() }
    }

    /// Handles one frame. Runs on `processingQueue`.
    private func process(image: GrayImage, timestamp: TimeInterval) {
        frameCount += 1
        lastProcessedSize = CGSize(width: image.width, height: image.height)

        let phase = classifier.classify(FrameSample(timestamp: timestamp,
                                                    meanLuminance: image.mean))
        if phase == .indeterminate {
            indeterminateStreak += 1
        } else {
            indeterminateStreak = 0
        }

        if phase == .lit || phase == .dark {
            recentFrames[timestamp] = image
        }
        // Bounded so a sweep in a room the torch cannot light does not grow
        // this dictionary without limit.
        if recentFrames.count > 8 {
            for key in recentFrames.keys.sorted().prefix(recentFrames.count - 8) {
                recentFrames.removeValue(forKey: key)
            }
        }

        if let pair = pairer.offer(timestamp: timestamp, phase: phase),
           let lit = recentFrames[pair.lit],
           let dark = recentFrames[pair.dark] {
            recentFrames.removeValue(forKey: pair.lit)
            recentFrames.removeValue(forKey: pair.dark)
            processPair(lit: lit, dark: dark, timestamp: timestamp)
        }

        publishStatus()
    }

    private func processPair(lit: GrayImage, dark: GrayImage, timestamp: TimeInterval) {
        pairCount += 1
        let difference = GrayImage.difference(on: lit, off: dark)
        let direction = attitude.currentDirection()

        for blob in detector.detect(in: difference) {
            let core = detector.coreRatio(of: blob, in: difference)
            let features = GlintFeatures(blob: blob, coreRatio: core)
            switch glintClassifier.classify(features) {
            case .rejected(let reason):
                rejections[reason, default: 0] += 1
            case .accepted(let score):
                tracker.add(GlintObservation(timestamp: timestamp,
                                             imagePoint: blob.centroid,
                                             viewDirection: direction,
                                             score: score,
                                             features: features))
            }
        }
    }

    private func publishStatus() {
        // Roughly four updates a second: the UI cannot use more, and hopping
        // to the main actor on every frame is a measurable share of the budget.
        guard frameCount % 15 == 0 else { return }
        let snapshot = SweepStatus(
            candidates: tracker.significantCandidates(),
            framesProcessed: frameCount,
            processedSize: lastProcessedSize,
            pairsProcessed: pairCount,
            torchIneffective: indeterminateStreak > 45,
            rejectionCounts: rejections)
        DispatchQueue.main.async { [weak self] in self?.status = snapshot }
    }

    /// Reduces work when the device is running hot.
    ///
    /// Torch, capture and detection together heat a phone quickly, and once
    /// iOS starts throttling it will dim the torch — which silently destroys
    /// the difference image. Degrading first is better than being throttled.
    func applyThermalState(_ state: ProcessInfo.ThermalState) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            switch state {
            case .nominal, .fair: self.downsampleFactor = 2
            case .serious: self.downsampleFactor = 3
            case .critical: self.downsampleFactor = 4
            @unknown default: self.downsampleFactor = 2
            }
        }
    }
}

extension SweepEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let image = GrayImage(luminanceOf: buffer,
                                    downsampleFactor: downsampleFactor) else { return }
        let timestamp = CMTimeGetSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        process(image: image, timestamp: timestamp)
    }
}
