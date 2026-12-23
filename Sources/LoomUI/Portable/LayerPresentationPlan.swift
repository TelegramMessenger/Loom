import Foundation

public enum LayerPresentationPlan {
    public struct Geometry: Equatable {
        public var position: CGPoint
        public var bounds: CGRect

        public init(position: CGPoint, bounds: CGRect) {
            self.position = position
            self.bounds = bounds
        }
    }

    public struct Timing: Equatable {
        public let speed: Double
        public let beginTime: Double
        public let timeOffset: Double
        public let duration: Double
        public let autoreverses: Bool
        public let repeatDuration: Double
        public let repeatCount: Double
        public let fillsBackwards: Bool
        public let fillsForwards: Bool
        public let removedOnCompletion: Bool

        public init(speed: Double, beginTime: Double, timeOffset: Double, duration: Double, autoreverses: Bool, repeatDuration: Double, repeatCount: Double, fillsBackwards: Bool, fillsForwards: Bool, removedOnCompletion: Bool) {
            self.speed = speed
            self.beginTime = beginTime
            self.timeOffset = timeOffset
            self.duration = duration
            self.autoreverses = autoreverses
            self.repeatDuration = repeatDuration
            self.repeatCount = repeatCount
            self.fillsBackwards = fillsBackwards
            self.fillsForwards = fillsForwards
            self.removedOnCompletion = removedOnCompletion
        }
    }

    public struct ActiveTime: Equatable {
        public let time: Double
        public let duration: Double
    }

    public struct KeyframeSegment: Equatable {
        public let index: Int
        public let nextIndex: Int
        public let progress: Double
    }

    public enum Value: Equatable {
        case scalar(Double)
        case point(CGPoint)
        case rect(CGRect)
    }

    public static func activeTime(_ timing: Timing, parentTime: Double, inGroup: Bool, inherited: Double) -> ActiveTime? {
        let elapsed = timing.beginTime == 0 && !inGroup ? 0 : parentTime - timing.beginTime
        var t = elapsed * timing.speed + timing.timeOffset
        let duration = timing.duration > 0 ? timing.duration : inherited
        guard duration > 0 else { return nil }
        let cycle = duration * (timing.autoreverses ? 2 : 1)
        let repeats = timing.repeatDuration > 0 ? timing.repeatDuration / cycle : max(1, timing.repeatCount)
        let total = cycle * repeats
        if t < 0 {
            guard timing.fillsBackwards else { return nil }
            t = 0
        }
        if t >= total {
            guard inGroup || !timing.removedOnCompletion, timing.fillsForwards || (inGroup && t <= total) else { return nil }
            return ActiveTime(time: timing.autoreverses ? 0 : duration, duration: duration)
        }
        var within = t.truncatingRemainder(dividingBy: cycle)
        if timing.autoreverses, within > duration { within = cycle - within }
        return ActiveTime(time: min(within, duration), duration: duration)
    }

    public static func clampedFraction(time: Double, duration: Double) -> Double {
        min(1, max(0, time / duration))
    }

    public static func uniformKeyTimes(count: Int) -> [Double] {
        (0..<count).map { count > 1 ? Double($0) / Double(count - 1) : 0 }
    }

    public static func keyframeSegment(valueCount: Int, keyTimes: [Double]?, progress: Double, discrete: Bool) -> KeyframeSegment? {
        guard valueCount > 0 else { return nil }
        let times = keyTimes ?? uniformKeyTimes(count: valueCount)
        guard times.count == valueCount else { return nil }
        if valueCount == 1 || progress <= times[0] {
            return KeyframeSegment(index: 0, nextIndex: 0, progress: 0)
        }
        if progress >= times[valueCount - 1] {
            return KeyframeSegment(index: valueCount - 1, nextIndex: valueCount - 1, progress: 0)
        }
        var segment = 0
        while segment + 1 < times.count - 1, progress >= times[segment + 1] { segment += 1 }
        let span = times[segment + 1] - times[segment]
        let local = discrete ? 0 : (span > 0 ? (progress - times[segment]) / span : 1)
        return KeyframeSegment(index: segment, nextIndex: segment + 1, progress: local)
    }

    public static func mix(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat {
        a + (b - a) * CGFloat(p)
    }

    public static func blend(from: Value?, to: Value?, progress p: Double, path: String, additive: Bool, model: Geometry, into geometry: inout Geometry) {
        func scalar(_ current: CGFloat, _ base: CGFloat) -> CGFloat {
            let start: CGFloat
            if case let .scalar(v) = from { start = CGFloat(v) } else { start = additive ? 0 : base }
            let end: CGFloat
            if case let .scalar(v) = to { end = CGFloat(v) } else { end = additive ? 0 : base }
            let value = mix(start, end, p)
            return additive ? current + value : value
        }
        switch path {
        case "position":
            let start: CGPoint
            if case let .point(v) = from { start = v } else { start = additive ? .zero : model.position }
            let end: CGPoint
            if case let .point(v) = to { end = v } else { end = additive ? .zero : model.position }
            let value = CGPoint(x: mix(start.x, end.x, p), y: mix(start.y, end.y, p))
            geometry.position = additive ? CGPoint(x: geometry.position.x + value.x, y: geometry.position.y + value.y) : value
        case "position.x":
            geometry.position.x = scalar(geometry.position.x, model.position.x)
        case "position.y":
            geometry.position.y = scalar(geometry.position.y, model.position.y)
        case "bounds":
            let start: CGRect
            if case let .rect(v) = from { start = v } else { start = additive ? .zero : model.bounds }
            let end: CGRect
            if case let .rect(v) = to { end = v } else { end = additive ? .zero : model.bounds }
            let value = CGRect(x: mix(start.minX, end.minX, p), y: mix(start.minY, end.minY, p), width: mix(start.width, end.width, p), height: mix(start.height, end.height, p))
            geometry.bounds = additive ? CGRect(x: geometry.bounds.minX + value.minX, y: geometry.bounds.minY + value.minY, width: geometry.bounds.width + value.width, height: geometry.bounds.height + value.height) : value
        case "bounds.origin":
            let start: CGPoint
            if case let .point(v) = from { start = v } else { start = additive ? .zero : model.bounds.origin }
            let end: CGPoint
            if case let .point(v) = to { end = v } else { end = additive ? .zero : model.bounds.origin }
            let value = CGPoint(x: mix(start.x, end.x, p), y: mix(start.y, end.y, p))
            geometry.bounds.origin = additive ? CGPoint(x: geometry.bounds.minX + value.x, y: geometry.bounds.minY + value.y) : value
        case "bounds.origin.x":
            geometry.bounds.origin.x = scalar(geometry.bounds.origin.x, model.bounds.origin.x)
        case "bounds.origin.y":
            geometry.bounds.origin.y = scalar(geometry.bounds.origin.y, model.bounds.origin.y)
        case "bounds.size.width":
            geometry.bounds.size.width = scalar(geometry.bounds.width, model.bounds.width)
        case "bounds.size.height":
            geometry.bounds.size.height = scalar(geometry.bounds.height, model.bounds.height)
        default:
            break
        }
    }

    public static func localPresentedFrame(frame: CGRect, modelPosition: CGPoint, modelBounds: CGRect, anchorPoint: CGPoint, presented: Geometry) -> CGRect {
        let dw = presented.bounds.width - modelBounds.width
        let dh = presented.bounds.height - modelBounds.height
        return CGRect(
            x: frame.minX + presented.position.x - modelPosition.x - anchorPoint.x * dw,
            y: frame.minY + presented.position.y - modelPosition.y - anchorPoint.y * dh,
            width: frame.width + dw,
            height: frame.height + dh
        )
    }

    public static func ancestorDeltas(modelPosition: CGPoint, modelBounds: CGRect, presented: Geometry) -> (moved: CGPoint, scrolled: CGPoint) {
        (
            moved: CGPoint(x: presented.position.x - modelPosition.x, y: presented.position.y - modelPosition.y),
            scrolled: CGPoint(x: modelBounds.minX - presented.bounds.minX, y: modelBounds.minY - presented.bounds.minY)
        )
    }
}
