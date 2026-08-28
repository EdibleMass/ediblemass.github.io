import Foundation

/// One accepted blob, with where the phone was looking when it was seen.
public struct GlintObservation: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let imagePoint: Point2
    /// Unit vector for the device's viewing direction at capture time.
    /// Supplied by CoreMotion attitude on device; any consistent frame of
    /// reference works, since only the angle *between* directions is used.
    public let viewDirection: Vec3
    public let score: Double
    public let features: GlintFeatures

    public init(timestamp: TimeInterval,
                imagePoint: Point2,
                viewDirection: Vec3,
                score: Double,
                features: GlintFeatures) {
        self.timestamp = timestamp
        self.imagePoint = imagePoint
        self.viewDirection = viewDirection
        self.score = score
        self.features = features
    }
}

/// A place in the room that has returned light more than once.
public struct GlintCandidate: Identifiable, Equatable, Sendable {
    public let id: UUID
    public private(set) var observationCount: Int
    public private(set) var bestScore: Double
    public private(set) var meanScore: Double
    public private(set) var lastImagePoint: Point2
    public private(set) var firstSeen: TimeInterval
    public private(set) var lastSeen: TimeInterval
    public private(set) var bestFeatures: GlintFeatures
    /// Bounded sample of the directions this candidate has been seen from.
    public private(set) var directions: [Vec3]

    private var scoreTotal: Double
    private let directionLimit: Int

    init(observation: GlintObservation, directionLimit: Int) {
        self.id = UUID()
        self.observationCount = 1
        self.bestScore = observation.score
        self.scoreTotal = observation.score
        self.meanScore = observation.score
        self.lastImagePoint = observation.imagePoint
        self.firstSeen = observation.timestamp
        self.lastSeen = observation.timestamp
        self.bestFeatures = observation.features
        self.directions = [observation.viewDirection.normalized]
        self.directionLimit = directionLimit
    }

    mutating func absorb(_ observation: GlintObservation) {
        observationCount += 1
        scoreTotal += observation.score
        meanScore = scoreTotal / Double(observationCount)
        if observation.score > bestScore {
            bestScore = observation.score
            bestFeatures = observation.features
        }
        lastImagePoint = observation.imagePoint
        lastSeen = observation.timestamp

        // Keep directions that add angular information rather than the most
        // recent ones. Holding the phone still would otherwise fill the buffer
        // with near-identical directions and evict the spread that matters.
        let direction = observation.viewDirection.normalized
        if directions.count < directionLimit {
            directions.append(direction)
        } else if let nearest = directions.map({ $0.angle(to: direction) }).min(), nearest > 1.0 {
            // Evict whichever stored direction is most redundant — the one
            // closest to all the others — rather than the oldest.
            var mostRedundantIndex = 0
            var smallestSpread = Double.greatestFiniteMagnitude
            for index in directions.indices {
                let spread = directions.reduce(0.0) { $0 + directions[index].angle(to: $1) }
                if spread < smallestSpread {
                    smallestSpread = spread
                    mostRedundantIndex = index
                }
            }
            directions[mostRedundantIndex] = direction
        }
    }

    /// The widest angle between any two directions this candidate was seen from.
    ///
    /// This is the discriminator the whole optical channel rests on. A screw
    /// head or a glass edge mirrors the torch back only near the specular
    /// angle and vanishes within a degree or two. A lens keeps returning light
    /// toward the source across tens of degrees, because that is what a
    /// cat's-eye retroreflector does.
    public var angularSpanDegrees: Double {
        guard directions.count > 1 else { return 0 }
        var widest = 0.0
        for i in 0..<(directions.count - 1) {
            for j in (i + 1)..<directions.count {
                widest = max(widest, directions[i].angle(to: directions[j]))
            }
        }
        return widest
    }

    public var duration: TimeInterval { lastSeen - firstSeen }

    /// Confidence that this is a retroreflector rather than a specular flash,
    /// from the angular evidence alone.
    ///
    /// Deliberately conservative below `fullConfidenceDegrees`: a candidate
    /// seen across only a few degrees has not yet been distinguished from a
    /// screw, no matter how bright it was.
    public func persistenceScore(fullConfidenceDegrees: Double = 15.0) -> Double {
        guard fullConfidenceDegrees > 0 else { return 0 }
        return min(1.0, angularSpanDegrees / fullConfidenceDegrees)
    }
}

/// Groups repeated observations of the same spot into candidates.
///
/// Association is by image proximity. That is the honest limit of a build
/// without ARKit world anchors: it holds for a slow deliberate sweep, and
/// breaks if the phone whips across the room or the candidate is occluded and
/// reacquired. Moving to ARKit anchors replaces `associate` alone and leaves
/// the rest of this type unchanged.
public final class CandidateTracker {
    public struct Options: Sendable {
        /// How far a blob may move between frames and still count as the same
        /// thing, in pixels of the processed image.
        public var maxImageDistance: Double = 28
        /// After this long unseen, a candidate stops accepting new observations
        /// so a different object drifting through the same pixels cannot
        /// inherit its angular history.
        public var maxGap: TimeInterval = 1.2
        public var directionLimit: Int = 48

        public init() {}
    }

    public let options: Options
    public private(set) var candidates: [GlintCandidate] = []

    public init(options: Options = Options()) {
        self.options = options
    }

    @discardableResult
    public func add(_ observation: GlintObservation) -> GlintCandidate {
        if let index = associate(observation) {
            candidates[index].absorb(observation)
            return candidates[index]
        }
        let candidate = GlintCandidate(observation: observation,
                                       directionLimit: options.directionLimit)
        candidates.append(candidate)
        return candidate
    }

    private func associate(_ observation: GlintObservation) -> Int? {
        var bestIndex: Int?
        var bestDistance = options.maxImageDistance
        for (index, candidate) in candidates.enumerated() {
            guard observation.timestamp - candidate.lastSeen <= options.maxGap else { continue }
            let distance = candidate.lastImagePoint.distance(to: observation.imagePoint)
            if distance <= bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// Candidates worth showing, strongest first.
    ///
    /// A single frame's blob is not a finding — requiring repeat observations
    /// is what stops one hot pixel from becoming a pin on the wall.
    public func significantCandidates(minObservations: Int = 4,
                                      minAngularSpan: Double = 3.0) -> [GlintCandidate] {
        candidates
            .filter { $0.observationCount >= minObservations && $0.angularSpanDegrees >= minAngularSpan }
            .sorted { $0.bestScore * $0.persistenceScore() > $1.bestScore * $1.persistenceScore() }
    }

    public func reset() {
        candidates.removeAll()
    }
}
