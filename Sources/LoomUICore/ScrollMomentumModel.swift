import Foundation

package struct LoomScrollMomentum {
    package static let elasticAmplitude = 0.31
    package static let elasticPeriod = 1.6
    package static let elasticStiffness = 20.0
    package static let elasticVelocityLimit = 20000.0
    package static let defaultMomentumConstant = 1000.0
    package static let boundsEpsilon = 0.0001
    package static let settledMagnitude = 0.5
    package static let settleSearchLimit = 1.5
    package static let settleSearchStep = 0.01
    package static let elasticVelocityProbe = 0.001
    package static let freeFlightCap = 2.0
    package static let velocityVectorFloor = 1.0 / 8388608.0
    package static let settlingVelocityFloor = 1.0
    package static let snapDistance = 0.125

    package let initialOrigin: Double
    package let documentOrigin: Double
    package let documentHeight: Double
    package let clipHeight: Double
    package let constrainedMinOrigin: Double
    package let tolerance: Double
    package let roundsToPoints: Bool

    package private(set) var initialVelocity: Double
    package private(set) var decelerationRate: Double
    package private(set) var destinationOrigin: Double = 0
    package private(set) var durationUntilStop: Double = 0
    package private(set) var freeFlightDuration: Double = 0
    package private(set) var freeFlightDestination: Double = 0
    package private(set) var freeFlightDisplacement: Double = 0
    package private(set) var durationUntilRubberBand: Double = -1
    package private(set) var rubberBandsAtEdge = false
    package private(set) var elasticOffset: Double = 0
    package private(set) var elasticVelocity: Double = 0

    package init(
        initialOrigin: Double,
        velocity: Double,
        documentHeight: Double,
        clipHeight: Double,
        constrainedMinOrigin: Double,
        documentOrigin: Double = 0,
        tolerance: Double = 0.5,
        decelerationRate: Double = 0,
        roundsToPoints: Bool = true
    ) {
        self.initialOrigin = initialOrigin
        self.initialVelocity = velocity
        self.documentOrigin = documentOrigin
        self.documentHeight = documentHeight
        self.clipHeight = clipHeight
        self.constrainedMinOrigin = constrainedMinOrigin
        self.tolerance = tolerance
        self.decelerationRate = decelerationRate
        self.roundsToPoints = roundsToPoints
        calculateDestination()
    }

    package var momentumConstant: Double {
        decelerationRate > 0 ? decelerationRate : Self.defaultMomentumConstant
    }

    package func settling(at destination: Double) -> LoomScrollMomentum {
        var momentum = self
        momentum.destinationOrigin = destination
        momentum.freeFlightDestination = destination
        momentum.durationUntilRubberBand = -1
        momentum.rubberBandsAtEdge = false
        let displacement = destination - initialOrigin
        let distance = abs(displacement)
        if distance > 0, abs(initialVelocity) >= Self.settlingVelocityFloor, displacement.sign == initialVelocity.sign {
            momentum.decelerationRate = pow(abs(initialVelocity) / (4 * pow(distance, 0.75)), 4)
        } else {
            momentum.decelerationRate = 0
            momentum.initialVelocity = copysign(4 * pow(Self.defaultMomentumConstant, 0.25) * pow(distance, 0.75), displacement)
        }
        momentum.calculateCachedProperties()
        return momentum
    }

    package func position(at time: Double) -> Double {
        time < durationUntilStop ? calculatedPosition(at: time) : destinationOrigin
    }

    package func isRubberBanding(at time: Double) -> Bool {
        durationUntilRubberBand >= 0 && !(time < durationUntilRubberBand)
    }

    package func speed(at time: Double) -> Double {
        if durationUntilRubberBand >= 0 && !(time < durationUntilRubberBand) {
            let elapsed = time - durationUntilRubberBand
            let start = Self.elastic(elasticOffset, elasticVelocity, elapsed)
            let probed = Self.elastic(elasticOffset, elasticVelocity, elapsed + Self.elasticVelocityProbe)
            return abs(probed - start) / Self.elasticVelocityProbe
        }
        let fourK = momentumConstant * 4
        return fourK * pow(freeFlightDuration - time, 3.0)
    }

    package func velocity(at time: Double) -> Double {
        let current = speed(at: time)
        let magnitude = sqrt(initialVelocity * initialVelocity)
        if magnitude > Self.velocityVectorFloor && abs(current) > Self.velocityVectorFloor {
            return current * initialVelocity / magnitude
        }
        return 0
    }

    package func calculatedPosition(at time: Double) -> Double {
        let constant = momentumConstant
        let bouncing = durationUntilRubberBand >= 0 && !(time < durationUntilRubberBand)
        let elasticActive = bouncing && rubberBandsAtEdge
        if freeFlightDisplacement <= 0 {
            return roundsToPoints ? Self.snappedToPoint(destinationOrigin) : destinationOrigin
        }
        if elasticActive {
            let elapsed = time - durationUntilRubberBand
            var delta = Self.elastic(-elasticOffset, elasticVelocity, elapsed)
            if roundsToPoints { delta = Self.snappedToPoint(delta) }
            return destinationOrigin - delta
        }
        let remaining = max(freeFlightDuration - time, 0)
        let fraction = (freeFlightDisplacement - constant * pow(remaining, 4.0)) / freeFlightDisplacement
        var travel = fraction * (freeFlightDestination - initialOrigin)
        if roundsToPoints { travel = Self.snappedToPoint(travel) }
        return initialOrigin + travel
    }

    package static func snappedToPoint(_ value: Double) -> Double {
        let nearest = value.rounded(.toNearestOrAwayFromZero)
        let snapped = abs(value - nearest) < snapDistance ? nearest : value
        if snapped > 0 {
            return (snapped + -0.5).rounded(.up)
        }
        return (snapped + 0.5).rounded(.down)
    }

    package static func elastic(_ offset: Double, _ velocity: Double, _ time: Double) -> Double {
        let decay = exp(-(time * elasticStiffness) / elasticPeriod)
        let limited = velocity < elasticVelocityLimit ? velocity : elasticVelocityLimit
        let negated = limited < -elasticVelocityLimit ? elasticVelocityLimit : -limited
        let travel = time * negated
        return decay * offset.addingProduct(travel, elasticAmplitude)
    }

    private func boundsStretch(ofClipOrigin clipOrigin: Double) -> Double {
        let documentLarger = documentHeight > clipHeight + Self.boundsEpsilon
        let boundsOrigin = documentLarger ? documentOrigin : constrainedMinOrigin
        let boundsHeight = documentLarger ? documentHeight : clipHeight
        let clipEnd = clipOrigin + clipHeight
        let boundsEnd = boundsOrigin + boundsHeight
        let overlapOrigin = max(clipOrigin, boundsOrigin)
        let overlapEnd = min(clipEnd, boundsEnd)
        let overlapHeight = overlapEnd - overlapOrigin
        let overlaps = overlapHeight > 0
        let intersectionOrigin = overlaps ? overlapOrigin : 0
        let intersectionHeight = overlaps ? overlapHeight : 0
        if boundsHeight > 0 && clipOrigin == intersectionOrigin && clipHeight == intersectionHeight { return 0 }
        let anchor = overlaps ? overlapOrigin : boundsOrigin
        let extent = overlaps ? overlapHeight : boundsHeight
        let value = clipOrigin < anchor ? anchor - clipOrigin : (extent + anchor) - clipEnd
        return -value
    }

    private mutating func calculateDestination() {
        let constant = momentumConstant
        durationUntilRubberBand = -1
        rubberBandsAtEdge = false
        let fourK = constant * 4
        let direction = copysign(1.0, initialVelocity)
        let travel = constant * pow(abs(initialVelocity) / fourK, 4.0 / 3.0)
        let raw = initialOrigin + direction * travel
        freeFlightDestination = roundsToPoints ? Self.snappedToPoint(raw) : raw
        calculateCachedProperties()

        let destinationStretch = boundsStretch(ofClipOrigin: freeFlightDestination)
        if 0 < tolerance && abs(destinationStretch) < tolerance {
            destinationOrigin = freeFlightDestination
            durationUntilRubberBand = -1
        } else if destinationStretch == 0 || destinationStretch.isNaN {
            destinationOrigin = freeFlightDestination
            durationUntilRubberBand = -1
        } else {
            rubberBandsAtEdge = true
            destinationOrigin = freeFlightDestination - destinationStretch
            calculateCachedProperties()
            let startStretch = boundsStretch(ofClipOrigin: initialOrigin)
            if startStretch == 0 {
                let distance = abs(destinationOrigin - initialOrigin)
                let rest = (freeFlightDisplacement - distance) / constant
                durationUntilRubberBand = freeFlightDuration - pow(rest, 0.25)
                let remaining = freeFlightDuration - durationUntilRubberBand
                let edgeSpeed = fourK * pow(remaining, 3.0)
                let share = abs(initialOrigin - freeFlightDestination) / freeFlightDisplacement
                elasticVelocity = direction * (share * edgeSpeed)
            } else {
                elasticOffset = startStretch
                durationUntilRubberBand = 0
                elasticVelocity = initialVelocity
                freeFlightDestination = destinationOrigin
            }
            calculateCachedProperties()
        }

        if !(decelerationRate > 0) && freeFlightDuration > Self.freeFlightCap && durationUntilRubberBand < 0 {
            destinationOrigin = calculatedPosition(at: Self.freeFlightCap)
            calculateToReachDestination()
        }
    }

    private mutating func calculateCachedProperties() {
        let constant = momentumConstant
        freeFlightDisplacement = abs(initialOrigin - freeFlightDestination)
        freeFlightDuration = pow(freeFlightDisplacement / constant, 0.25)
        guard durationUntilRubberBand >= 0 else {
            durationUntilStop = freeFlightDuration
            return
        }
        var settled = 0.0
        var unsettled = Self.settleSearchLimit
        var width = Self.settleSearchLimit
        repeat {
            let middle = width * 0.5 + settled
            let magnitude = abs(Self.elastic(elasticOffset, elasticVelocity, middle))
            if magnitude < Self.settledMagnitude {
                unsettled = middle
            } else {
                settled = middle
            }
            width = unsettled - settled
        } while width > Self.settleSearchStep
        durationUntilStop = settled + durationUntilRubberBand
    }

    private mutating func calculateToReachDestination() {
        let constant = momentumConstant
        durationUntilRubberBand = -1
        freeFlightDestination = destinationOrigin
        let fourK = constant * 4
        let direction = copysign(1.0, initialVelocity)
        let velocityTravel = direction * (constant * pow(abs(initialVelocity) / fourK, 4.0 / 3.0))
        let roundedTravel = roundsToPoints ? Self.snappedToPoint(velocityTravel) : velocityTravel
        let rawRequired = destinationOrigin - initialOrigin
        let required = roundsToPoints ? Self.snappedToPoint(rawRequired) : rawRequired
        let velocityDistance = abs(roundedTravel)
        let requiredDistance = abs(required)
        if requiredDistance <= 0.5 {
            calculateCachedProperties()
            return
        }
        let currentSpeed = fourK * pow(freeFlightDuration, 3.0)
        let directionChanged = required != 0 && required.sign != roundedTravel.sign
        if directionChanged || requiredDistance > velocityDistance {
            initialVelocity = (required / requiredDistance) * currentSpeed
        } else {
            let magnitude = sqrt(initialVelocity * initialVelocity)
            let denominator = pow(requiredDistance, 0.75) * 4
            let refitted = pow(magnitude / denominator, 4.0)
            if !refitted.isNaN {
                decelerationRate = refitted
                initialVelocity = (required / requiredDistance) * magnitude
            }
        }
        calculateCachedProperties()
    }
}
