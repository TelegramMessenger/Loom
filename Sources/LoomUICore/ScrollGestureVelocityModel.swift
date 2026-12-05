import Foundation

package struct ScrollGestureVelocityModel {
    package struct Phase: OptionSet, Equatable {
        package let rawValue: UInt

        package init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        package static let began = Phase(rawValue: 0x1)
        package static let stationary = Phase(rawValue: 0x2)
        package static let changed = Phase(rawValue: 0x4)
        package static let ended = Phase(rawValue: 0x8)
        package static let cancelled = Phase(rawValue: 0x10)
        package static let mayBegin = Phase(rawValue: 0x20)
    }

    package enum PredominantAxisMode: Int {
        case passthrough = 0
        case horizontalOnly = 1
        case verticalOnly = 2
        case automatic = 3
        case perEvent = 4
    }

    package struct Event {
        package var acceleratedDeltaX: Double
        package var acceleratedDeltaY: Double
        package var unacceleratedDeltaX: Double
        package var unacceleratedDeltaY: Double
        package var timestamp: Double
        package var phase: Phase
        package var momentumPhase: Phase
        package var scrollCount: Int

        package init(
            acceleratedDeltaX: Double,
            acceleratedDeltaY: Double,
            unacceleratedDeltaX: Double? = nil,
            unacceleratedDeltaY: Double? = nil,
            timestamp: Double,
            phase: Phase,
            momentumPhase: Phase = [],
            scrollCount: Int = 0
        ) {
            self.acceleratedDeltaX = acceleratedDeltaX
            self.acceleratedDeltaY = acceleratedDeltaY
            self.unacceleratedDeltaX = unacceleratedDeltaX ?? acceleratedDeltaX
            self.unacceleratedDeltaY = unacceleratedDeltaY ?? acceleratedDeltaY
            self.timestamp = timestamp
            self.phase = phase
            self.momentumPhase = momentumPhase
            self.scrollCount = scrollCount
        }
    }

    package struct Consumed: Equatable {
        package var deltaX: Double
        package var deltaY: Double
        package var velocityX: Double
        package var velocityY: Double
    }

    package struct VelocityFilter {
        package static let emaWeight = 0.8
        package static let staleInterval = 0.2
        package static let minimumInterval = 0.002

        package private(set) var lastTimestamp = Double.greatestFiniteMagnitude
        package private(set) var rawVelocity = Double.nan

        package init() {}

        package var filteredVelocity: Double {
            return rawVelocity.isNaN ? 0 : rawVelocity
        }

        package mutating func reset() {
            lastTimestamp = Double.greatestFiniteMagnitude
            rawVelocity = Double.nan
        }

        package func isOutOfDate(at timestamp: Double) -> Bool {
            return timestamp - lastTimestamp > VelocityFilter.staleInterval
        }

        @discardableResult
        package mutating func resetIfOutOfDate(at timestamp: Double) -> Bool {
            let outOfDate = isOutOfDate(at: timestamp)
            if outOfDate {
                reset()
            }
            return outOfDate
        }

        package mutating func addDelta(_ delta: Double, at timestamp: Double) {
            let interval = timestamp - lastTimestamp
            if interval > VelocityFilter.staleInterval {
                reset()
                lastTimestamp = timestamp
                return
            }
            if !(interval > 0) {
                lastTimestamp = timestamp
                return
            }
            if delta != 0 && delta.sign != rawVelocity.sign {
                reset()
            }
            if interval < VelocityFilter.minimumInterval {
                return
            }
            let instantaneous = delta / interval
            if rawVelocity.isNaN {
                rawVelocity = instantaneous
            } else {
                let keptWeight = 1.0 - VelocityFilter.emaWeight
                rawVelocity = (rawVelocity * keptWeight).addingProduct(VelocityFilter.emaWeight, instantaneous)
            }
            lastTimestamp = timestamp
        }
    }

    package struct PredominantAxisFilter {
        package var mode: PredominantAxisMode
        package private(set) var horizontal = VelocityFilter()
        package private(set) var vertical = VelocityFilter()

        package init(mode: PredominantAxisMode) {
            self.mode = mode
        }

        package var velocityX: Double {
            return horizontal.filteredVelocity
        }

        package var velocityY: Double {
            return vertical.filteredVelocity
        }

        package mutating func reset() {
            horizontal.reset()
            vertical.reset()
        }

        @discardableResult
        package mutating func resetIfOutOfDate(at timestamp: Double) -> Bool {
            let horizontalReset = horizontal.resetIfOutOfDate(at: timestamp)
            let verticalReset = vertical.resetIfOutOfDate(at: timestamp)
            return horizontalReset || verticalReset
        }

        package mutating func filter(deltaX: Double, deltaY: Double, at timestamp: Double) -> (deltaX: Double, deltaY: Double) {
            var outputX = deltaX
            var outputY = deltaY
            switch mode {
            case .passthrough:
                break
            case .horizontalOnly:
                outputY = 0
            case .verticalOnly:
                outputX = 0
            case .automatic, .perEvent:
                if abs(deltaY) < abs(deltaX) {
                    outputY = 0
                } else {
                    outputX = 0
                }
            }
            horizontal.addDelta(outputX, at: timestamp)
            vertical.addDelta(outputY, at: timestamp)
            return (outputX, outputY)
        }
    }

    package static let unacceleratedScrollCountLimit = 2
    package static let acceleratedMomentumEndMinimumSpeed = 70.0

    package private(set) var axisFilter: PredominantAxisFilter
    package private(set) var pendingDeltaX: Double
    package private(set) var pendingDeltaY: Double
    package private(set) var velocityX: Double
    package private(set) var velocityY: Double
    package private(set) var deltaIsAccelerated = false
    package var shouldUseUnacceleratedDelta = false
    package var shouldCoalesceDeltas = true

    package init(initialDeltaX: Double, initialDeltaY: Double, timestamp: Double, predominantAxisMode: PredominantAxisMode = .perEvent) {
        axisFilter = PredominantAxisFilter(mode: predominantAxisMode)
        let output = axisFilter.filter(deltaX: initialDeltaX, deltaY: initialDeltaY, at: timestamp)
        pendingDeltaX = output.deltaX
        pendingDeltaY = output.deltaY
        velocityX = axisFilter.velocityX
        velocityY = axisFilter.velocityY
    }

    package mutating func monitor(_ event: Event) {
        let phase = event.phase
        let momentumPhase = event.momentumPhase
        if phase.isEmpty && momentumPhase.isEmpty {
            return
        }
        let inputX = shouldUseUnacceleratedDelta ? event.unacceleratedDeltaX : event.acceleratedDeltaX
        let inputY = shouldUseUnacceleratedDelta ? event.unacceleratedDeltaY : event.acceleratedDeltaY
        var outputX = inputX
        var outputY = inputY
        if !shouldUseUnacceleratedDelta && momentumPhase.isEmpty {
            deltaIsAccelerated = event.scrollCount > ScrollGestureVelocityModel.unacceleratedScrollCountLimit
        }
        if phase == .mayBegin {
            axisFilter.reset()
            velocityX = 0
            velocityY = 0
        } else if phase == .ended || momentumPhase == .ended {
            if axisFilter.resetIfOutOfDate(at: event.timestamp) {
                velocityX = 0
                velocityY = 0
            }
        } else {
            if phase == .began {
                axisFilter.reset()
                velocityX = 0
                velocityY = 0
            }
            let output = axisFilter.filter(deltaX: inputX, deltaY: inputY, at: event.timestamp)
            outputX = output.deltaX
            outputY = output.deltaY
            velocityX = axisFilter.velocityX
            velocityY = axisFilter.velocityY
        }
        if shouldCoalesceDeltas {
            pendingDeltaX += outputX
            pendingDeltaY += outputY
        } else {
            pendingDeltaX = outputX
            pendingDeltaY = outputY
        }
    }

    package func systemMomentumEndFreezesGlide(isStretched: Bool) -> Bool {
        if isStretched {
            return false
        }
        let minimumSpeed = deltaIsAccelerated ? ScrollGestureVelocityModel.acceleratedMomentumEndMinimumSpeed : 0
        return abs(velocityX) >= minimumSpeed || abs(velocityY) >= minimumSpeed
    }

    package mutating func consume() -> Consumed {
        let consumed = Consumed(deltaX: pendingDeltaX, deltaY: pendingDeltaY, velocityX: velocityX, velocityY: velocityY)
        pendingDeltaX = 0
        pendingDeltaY = 0
        return consumed
    }
}

package struct ScrollTrackpadGestureModel {
    package struct Tick: Equatable {
        package var consumed: ScrollGestureVelocityModel.Consumed
        package var filteredDeltaY: Double
        package var filteredVelocityY: Double
        package var canonicalOrigin: Double
        package var releaseVelocity: Double
        package var isStretched: Bool
        package var appliedDelta: Bool
    }

    package private(set) var monitor: ScrollGestureVelocityModel
    package private(set) var rubberBand: ScrollRubberBandModel
    package var geometry: ScrollRubberBandModel.Geometry
    package private(set) var canonicalOrigin: Double
    package private(set) var releaseVelocity: Double
    package private(set) var isStretched: Bool

    package init(
        origin: Double,
        geometry: ScrollRubberBandModel.Geometry,
        initialDeltaX: Double,
        initialDeltaY: Double,
        timestamp: Double,
        predominantAxisMode: ScrollGestureVelocityModel.PredominantAxisMode = .perEvent,
        hyperbolicCoefficient: Double = ScrollRubberBandModel.trackpadHyperbolicCoefficient,
        pointsPerPixel: Double = ScrollRubberBandModel.defaultPointsPerPixel
    ) {
        monitor = ScrollGestureVelocityModel(initialDeltaX: initialDeltaX, initialDeltaY: initialDeltaY, timestamp: timestamp, predominantAxisMode: predominantAxisMode)
        rubberBand = ScrollRubberBandModel(geometry: geometry, scrollPosition: origin, hyperbolicCoefficient: hyperbolicCoefficient, pointsPerPixel: pointsPerPixel)
        self.geometry = geometry
        canonicalOrigin = origin
        releaseVelocity = 0
        isStretched = false
    }

    package mutating func receive(_ event: ScrollGestureVelocityModel.Event) {
        monitor.monitor(event)
    }

    package func systemMomentumEndFreezesGlide(atShownOrigin shownOrigin: Double) -> Bool {
        let shownStretch = geometry.stretch(atScrollPosition: shownOrigin)
        return monitor.systemMomentumEndFreezesGlide(isStretched: abs(shownStretch) >= rubberBand.pointsPerPixel)
    }

    package mutating func moveCanonicalOrigin(to origin: Double) {
        canonicalOrigin = origin
    }

    @discardableResult
    package mutating func synchronize() -> Tick {
        let consumed = monitor.consume()
        let applied = rubberBand.synchronize(
            canonicalOrigin: canonicalOrigin,
            geometry: geometry,
            consumedDeltaX: consumed.deltaX,
            consumedDeltaY: consumed.deltaY,
            velocityY: consumed.velocityY
        )
        if applied {
            isStretched = rubberBand.isStretched
            canonicalOrigin = rubberBand.scrollPosition
            releaseVelocity = rubberBand.filteredVelocity
        } else if consumed.velocityY == 0 {
            releaseVelocity = consumed.velocityY
        }
        monitor.shouldUseUnacceleratedDelta = isStretched
        return Tick(
            consumed: consumed,
            filteredDeltaY: rubberBand.filteredDelta,
            filteredVelocityY: rubberBand.filteredVelocity,
            canonicalOrigin: canonicalOrigin,
            releaseVelocity: releaseVelocity,
            isStretched: isStretched,
            appliedDelta: applied
        )
    }

    package mutating func lift() -> (origin: Double, velocity: Double) {
        synchronize()
        return (canonicalOrigin, releaseVelocity)
    }
}
