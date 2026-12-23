import LoomCore

extension LoomKeyframes {
    var followsTimeline: Bool { repeatCount == 0 && !autoreverse }

    func canBeSampled(scrubbed: Bool) -> Bool {
        (since != nil || delay == 0) && !globalPhase && !scrubbed && settle == 0 && lists["matrix"] == nil
    }

    func limited(duration longest: Double, repeats most: Float) -> LoomKeyframes {
        var limited = self
        limited.duration = min(duration, longest)
        limited.delay = min(delay, longest)
        limited.repeatCount = min(repeatCount, most)
        return limited
    }

    func stepKeys(_ count: Int) -> [Double] {
        if let times, times.count == count { return times + [1] }
        return (0 ... count).map { Double($0) / Double(max(1, count)) }
    }
}

extension Element {
    var timelineAncestor: Element? {
        var candidate = parent
        while let element = candidate {
            if element.style.keyframes?.timeline != nil { return element }
            candidate = element.parent
        }
        return nil
    }
}
