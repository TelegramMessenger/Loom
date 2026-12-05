#if os(iOS)
import Foundation

struct LoomTouchPanVelocity {
    private var position: CGPoint
    private var time: TimeInterval
    private var interval: TimeInterval = 0
    private var last = CGPoint.zero
    private(set) var value: CGPoint?

    init(at position: CGPoint, time: TimeInterval) {
        self.position = position
        self.time = time
    }

    mutating func move(to position: CGPoint, at time: TimeInterval) {
        let elapsed = time - self.time
        guard elapsed > 0 else { return }
        let speed = CGPoint(x: (position.x - self.position.x) / elapsed, y: (position.y - self.position.y) / elapsed)
        let previous = interval > 0x1p-23 ? last : .zero
        value = CGPoint(x: 0.2 * speed.x + 0.8 * previous.x, y: 0.2 * speed.y + 0.8 * previous.y)
        self.position = position
        self.time = time
        interval = elapsed
        last = speed
    }
}

struct LoomTouchReleaseDecision {
    enum Outcome: Equatable {
        case decelerate(velocity: CGPoint, vScale: CGFloat)
        case stop
    }

    static let decelerateThresholdSquared: CGFloat = 0.0625
    static let previousWeight: CGFloat = 0.75
    static let latestWeight: CGFloat = 0.25
    static let recognizerVelocityScale: CGFloat = 0.001
    static let fastFlickThresholdSquared: CGFloat = 0.36
    static let streakBreakThresholdSquared: CGFloat = 0.0169
    static let streakTimeout: TimeInterval = 1.0
    static let streakDistanceScale: CGFloat = 240.0
    static let streakDistanceCap: CGFloat = 0.9
    static let multiplierCap: CGFloat = 16.0
    static let streakGrowthFloor = 3

    private(set) var latest: CGPoint = .zero
    private(set) var previous: CGPoint = .zero

    private(set) var streakCount: Int = 0
    private(set) var multiplier: CGFloat = 1
    private(set) var startMultiplier: CGFloat = 1

    private var streakEndTime: TimeInterval?
    private var lastSignY: FloatingPointSign?

    mutating func beginGesture() {
        latest = .zero
        previous = .zero
        lastSignY = nil
    }

    mutating func beginTouchTracking(at t: TimeInterval) {
        previous = .zero
        if let end = streakEndTime, t > end + Self.streakTimeout {
            streakCount = 0
            multiplier = 1
        }
        startMultiplier = multiplier
    }

    mutating func resetStreakAfterDeceleration() {
        streakCount = 0
        multiplier = 1
    }

    mutating func note(recognizerVelocity: CGPoint, translation: CGPoint) {
        previous = latest
        latest = CGPoint(x: -recognizerVelocity.x * Self.recognizerVelocityScale,
                         y: -recognizerVelocity.y * Self.recognizerVelocityScale)

        if latest.y != 0 {
            let sign = latest.y.sign
            let reversed = lastSignY.map { $0 != sign } ?? false
            let magnitudeSquared = latest.x * latest.x + latest.y * latest.y
            if reversed || magnitudeSquared < Self.streakBreakThresholdSquared {
                streakCount = 0
                multiplier = 1
            }
            lastSignY = sign
        }

        if streakCount >= Self.streakGrowthFloor {
            let distance = CGFloat(Float(translation.x * translation.x
                                       + translation.y * translation.y).squareRoot())
            let steps = 1 + CGFloat(streakCount - Self.streakGrowthFloor) / 2
            let term = steps * Swift.min(distance / Self.streakDistanceScale, Self.streakDistanceCap)
            multiplier = Swift.min(startMultiplier + term, Self.multiplierCap)
        }
    }

    mutating func release(recognizerVelocity: CGPoint, at t: TimeInterval) -> Outcome {
        if recognizerVelocity == .zero {
            latest = .zero
        }

        let magnitudeSquared = latest.x * latest.x + latest.y * latest.y
        guard magnitudeSquared >= Self.decelerateThresholdSquared else {
            latest = .zero
            previous = .zero
            streakCount = 0
            multiplier = 1
            return .stop
        }

        if magnitudeSquared < Self.fastFlickThresholdSquared {
            streakCount = 0
            multiplier = 1
        } else {
            streakCount += 1
            streakEndTime = t
        }

        if previous != .zero {
            latest = CGPoint(x: Self.previousWeight * previous.x + Self.latestWeight * latest.x,
                             y: Self.previousWeight * previous.y + Self.latestWeight * latest.y)
        }

        return .decelerate(velocity: latest, vScale: multiplier)
    }
}

struct LoomTouchScrollDrag {
    private var band: ScrollRubberBandModel
    private var rawStart: Double
    private var lastTranslation: Double = 0
    private var lastOffset: Double
    private var openAnchor: CGFloat
    private var minOpen: Bool
    private var maxOpen: Bool

    init(offset: CGFloat, maxY: CGFloat, height: CGFloat, minY: CGFloat = 0, minOpen: Bool = false, maxOpen: Bool = false,
         bandCoefficient: Double = ScrollRubberBandModel.touchHyperbolicCoefficient) {
        self.minOpen = minOpen
        self.maxOpen = maxOpen
        openAnchor = offset
        let geometry = Self.geometry(minY: minY, maxY: maxY, height: height, anchor: offset, minOpen: minOpen, maxOpen: maxOpen)
        band = ScrollRubberBandModel(geometry: geometry, hyperbolicCoefficient: bandCoefficient)
        lastOffset = Double(offset)
        rawStart = band.touchOffset(Double(offset), inverse: true)
    }

    mutating func move(translation: CGFloat, displayed: CGFloat, maxY: CGFloat, height: CGFloat,
                       bounceTop: Bool, bounceBottom: Bool, minY: CGFloat = 0, minOpen: Bool = false, maxOpen: Bool = false) -> CGFloat {
        if self.minOpen != minOpen || self.maxOpen != maxOpen {
            openAnchor = displayed
            self.minOpen = minOpen
            self.maxOpen = maxOpen
        }
        let geometry = Self.geometry(minY: minY, maxY: maxY, height: height, anchor: openAnchor, minOpen: minOpen, maxOpen: maxOpen)
        if band.geometry != geometry || Double(displayed) != lastOffset {
            band.geometry = geometry
            rawStart = band.touchOffset(Double(displayed), inverse: true) + lastTranslation
        }
        lastTranslation = Double(translation)
        let raw = rawStart - lastTranslation
        let lower = minOpen ? Double(openAnchor - LoomTouchFlight.openEdgeDistance) : bounceTop ? -.infinity : Double(minY)
        let upper = maxOpen ? Double(openAnchor + LoomTouchFlight.openEdgeDistance) : bounceBottom ? .infinity : Double(maxY)
        let constrained = min(max(raw, lower), upper)
        rawStart += constrained - raw
        lastOffset = band.touchOffset(constrained)
        return CGFloat(lastOffset)
    }

    private static func geometry(minY: CGFloat, maxY: CGFloat, height: CGFloat, anchor: CGFloat,
                                 minOpen: Bool, maxOpen: Bool) -> ScrollRubberBandModel.Geometry {
        ScrollRubberBandModel.Geometry(minimumOffset: Double(minOpen ? anchor - LoomTouchFlight.openEdgeDistance : minY),
                                       maximumOffset: Double(maxOpen ? anchor + LoomTouchFlight.openEdgeDistance : maxY),
                                       clipHeight: Double(height))
    }
}

enum LoomTouchProjection {
    static func target(offset: CGFloat, velocity: CGFloat, lnRate: CGFloat,
                       vScale: CGFloat = 1, floor: CGFloat = 0.01) -> CGFloat {
        guard abs(velocity) > floor else { return offset }
        guard abs(lnRate) > .ulpOfOne else { return offset }
        let signed = (abs(velocity) - floor) * (velocity >= 0 ? 1 : -1)
        return offset - signed / lnRate * vScale
    }
}
#endif
