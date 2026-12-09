import Foundation

package struct ScrollRubberBandModel {
    package struct Geometry: Equatable {
        package var documentOriginY: Double
        package var documentHeight: Double
        package var clipHeight: Double
        package var constrainedClipOriginY: Double

        package init(documentOriginY: Double = 0, documentHeight: Double, clipHeight: Double, constrainedClipOriginY: Double = 0) {
            self.documentOriginY = documentOriginY
            self.documentHeight = documentHeight
            self.clipHeight = clipHeight
            self.constrainedClipOriginY = constrainedClipOriginY
        }

        package init(minimumOffset: Double, maximumOffset: Double, clipHeight: Double) {
            self.documentOriginY = minimumOffset
            self.documentHeight = max(maximumOffset - minimumOffset, 0) + clipHeight
            self.clipHeight = clipHeight
            self.constrainedClipOriginY = minimumOffset
        }

        package static let documentHeightTolerance = 0.0001

        package var hasScrollableDocument: Bool {
            return documentHeight > clipHeight + Geometry.documentHeightTolerance
        }

        package var expandedTop: Double {
            return hasScrollableDocument ? documentOriginY : constrainedClipOriginY
        }

        package var expandedHeight: Double {
            return hasScrollableDocument ? documentHeight : clipHeight
        }

        package func stretch(atScrollPosition position: Double) -> Double {
            let top = expandedTop
            let height = expandedHeight
            let intersectionTop = max(position, top)
            let intersectionBottom = min(position + clipHeight, top + height)
            let intersectionIsEmpty = !(intersectionBottom > intersectionTop)
            var resultTop = 0.0
            var resultHeight = 0.0
            if !intersectionIsEmpty {
                resultTop = intersectionTop
                resultHeight = intersectionBottom - intersectionTop
                if resultTop == position && resultHeight == clipHeight {
                    return 0
                }
            }
            let edgeTop = resultHeight == 0 ? top : resultTop
            let edgeHeight = resultHeight == 0 ? height : resultHeight
            let distance: Double
            if position < edgeTop {
                distance = edgeTop - position
            } else {
                distance = (edgeHeight + edgeTop) - (position + clipHeight)
            }
            return -distance
        }
    }

    package static let trackpadHyperbolicCoefficient = 0.075
    package static let touchHyperbolicCoefficient = 0.55
    package static let defaultPointsPerPixel = 0.5
    package static let unboundedStretchGrowth = 998.9999999999991
    package static let linearStretchFactor = 20.0

    package var geometry: Geometry
    package var hyperbolicCoefficient: Double
    package var pointsPerPixel: Double
    package private(set) var scrollPosition: Double
    package private(set) var overflow: Double
    package private(set) var filteredDelta: Double
    package private(set) var filteredVelocity: Double
    package private(set) var isStretched: Bool

    package init(
        geometry: Geometry,
        scrollPosition: Double = 0,
        hyperbolicCoefficient: Double = ScrollRubberBandModel.trackpadHyperbolicCoefficient,
        pointsPerPixel: Double = ScrollRubberBandModel.defaultPointsPerPixel
    ) {
        self.geometry = geometry
        self.scrollPosition = scrollPosition
        self.hyperbolicCoefficient = hyperbolicCoefficient
        self.pointsPerPixel = pointsPerPixel
        self.overflow = 0
        self.filteredDelta = 0
        self.filteredVelocity = 0
        self.isStretched = false
    }

    package var stretch: Double {
        return geometry.stretch(atScrollPosition: scrollPosition)
    }

    package func touchOffset(_ rawOffset: Double, inverse: Bool = false) -> Double {
        let length = geometry.clipHeight
        guard length > 0 else { return rawOffset }
        let top = geometry.expandedTop
        let bottom = top + geometry.expandedHeight - length
        let edge = min(max(rawOffset, top), bottom)
        let stretch = rawOffset - edge
        guard stretch != 0 else { return rawOffset }
        if inverse {
            let magnitude = min(abs(stretch), length * (1 - 1e-6))
            return edge + Self.rawStretch(forDisplayedStretch: stretch, magnitude: magnitude, length: length, coefficient: hyperbolicCoefficient)
        }
        return edge + Self.displayedStretch(forRawStretch: stretch, length: length, coefficient: hyperbolicCoefficient)
    }

    package mutating func setScrollPosition(_ position: Double) {
        scrollPosition = position
        filteredDelta = 0
        filteredVelocity = 0
    }

    package mutating func reset() {
        filteredDelta = 0
        filteredVelocity = 0
        overflow = 0
    }

    @discardableResult
    package mutating func synchronize(canonicalOrigin: Double, geometry newGeometry: Geometry, consumedDeltaX: Double, consumedDeltaY: Double, velocityY: Double) -> Bool {
        setScrollPosition(canonicalOrigin)
        geometry = newGeometry
        if consumedDeltaX == 0 && consumedDeltaY == 0 {
            return false
        }
        addDelta(consumedDeltaY, velocity: velocityY)
        return true
    }

    package mutating func addDelta(_ delta: Double, velocity: Double) {
        var transformedDelta = ScrollRubberBandModel.normalizingNegativeZero(delta) + overflow
        overflow = 0

        let clipHeight = geometry.clipHeight
        let coefficient = hyperbolicCoefficient
        let threshold = pointsPerPixel
        let position = scrollPosition

        let currentStretch = geometry.stretch(atScrollPosition: position)
        let currentStretchMagnitude = abs(currentStretch)
        let wasStretched = currentStretchMagnitude >= threshold
        let proposedStretch = geometry.stretch(atScrollPosition: position - transformedDelta)
        let reachesEdge = proposedStretch != 0

        var entersStretchBody = false
        if wasStretched {
            entersStretchBody = true
        } else if reachesEdge {
            let inBoundsPart = proposedStretch + transformedDelta
            if abs(inBoundsPart) >= threshold {
                overflow = transformedDelta - inBoundsPart
                transformedDelta = inBoundsPart
            } else {
                entersStretchBody = transformedDelta > 0
            }
        }

        var stretchedAfter = false
        if entersStretchBody {
            let linear = min(clipHeight, coefficient) <= 0
            let rawStretch: Double
            if linear {
                rawStretch = currentStretch * ScrollRubberBandModel.linearStretchFactor
            } else {
                rawStretch = ScrollRubberBandModel.rawStretch(forDisplayedStretch: currentStretch, magnitude: currentStretchMagnitude, length: clipHeight, coefficient: coefficient)
            }
            let proposedRawStretch = rawStretch - transformedDelta
            let unroundedStretch: Double
            if clipHeight > 0 {
                unroundedStretch = ScrollRubberBandModel.displayedStretch(forRawStretch: proposedRawStretch, length: clipHeight, coefficient: coefficient)
            } else {
                unroundedStretch = proposedRawStretch / ScrollRubberBandModel.linearStretchFactor
            }
            let newStretch = transformedDelta > 0 ? unroundedStretch.rounded(.up) : unroundedStretch.rounded(.down)
            let appliedDelta = currentStretch - newStretch
            let newRawStretch: Double
            if linear {
                newRawStretch = newStretch * ScrollRubberBandModel.linearStretchFactor
            } else {
                newRawStretch = ScrollRubberBandModel.rawStretch(forDisplayedStretch: newStretch, magnitude: abs(newStretch), length: clipHeight, coefficient: coefficient)
            }
            overflow = newRawStretch - proposedRawStretch
            transformedDelta = appliedDelta
            stretchedAfter = wasStretched ? true : abs(appliedDelta) > threshold
        }

        isStretched = stretchedAfter

        var transformedVelocity = ScrollRubberBandModel.normalizingNegativeZero(velocity)
        if transformedDelta == 0 && delta != 0 {
            transformedVelocity = 0
        }
        scrollPosition += -transformedDelta
        filteredDelta += -transformedDelta
        filteredVelocity = -transformedVelocity
    }

    private static func normalizingNegativeZero(_ value: Double) -> Double {
        return value + 0
    }

    private static func stretchGrowth(forRatio ratio: Double) -> Double {
        if ratio < 1 {
            return 1 / (1 - ratio) + -1
        }
        return unboundedStretchGrowth
    }

    private static func rawStretch(forDisplayedStretch stretch: Double, magnitude: Double, length: Double, coefficient: Double) -> Double {
        let growth = stretchGrowth(forRatio: magnitude / length)
        let signedGrowth = stretch < 0 ? -growth : growth
        return length * signedGrowth / coefficient
    }

    private static func displayedStretch(forRawStretch rawStretch: Double, length: Double, coefficient: Double) -> Double {
        let scaled = coefficient * abs(rawStretch) / length
        let magnitude = 1 - 1 / (scaled + 1)
        let signedMagnitude = rawStretch < 0 ? -magnitude : magnitude
        return length * signedMagnitude
    }
}
