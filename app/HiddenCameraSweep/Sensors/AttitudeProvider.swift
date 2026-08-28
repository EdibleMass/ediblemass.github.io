import CoreMotion
import Foundation
import SweepCore

/// Supplies the direction the phone is pointing, so the tracker can measure
/// how far the viewing angle moved between two sightings of the same spot.
///
/// CoreMotion rather than ARKit, deliberately. Angular span only needs
/// *relative* angles between directions, which device attitude gives cheaply,
/// without a second camera pipeline competing for thermal budget. What ARKit
/// would add is world-anchored candidates that survive occlusion and can be
/// navigated back to — a real upgrade, and the reason `CandidateTracker`
/// isolates association in one method.
final class AttitudeProvider {
    private let motionManager = CMMotionManager()
    private let queue = OperationQueue()

    /// Last known pointing direction. Read from the capture queue, so access
    /// is serialised through a lock rather than assumed safe.
    private var lastDirection = Vec3(x: 0, y: 0, z: 1)
    private let lock = NSLock()

    var isAvailable: Bool { motionManager.isDeviceMotionAvailable }

    func start() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
        queue.name = "sweep.attitude"
        queue.maxConcurrentOperationCount = 1

        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) {
            [weak self] motion, _ in
            guard let self, let motion else { return }
            let matrix = motion.attitude.rotationMatrix
            // The device's optical axis, expressed in the attitude reference
            // frame. The exact sign convention does not matter: every angle
            // this feeds is measured between two of these vectors, and a fixed
            // rotation applied to both leaves that angle unchanged.
            let direction = Vec3(x: -matrix.m31, y: -matrix.m32, z: -matrix.m33)
            self.lock.lock()
            self.lastDirection = direction.normalized
            self.lock.unlock()
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
    }

    func currentDirection() -> Vec3 {
        lock.lock()
        defer { lock.unlock() }
        return lastDirection
    }
}
