import LoomPlatform
import LoomCore
import CoreFoundation

enum LoomLazyViewportRows {
    static func includingNeighbors(in rows: Element, top: CGFloat, bottom: CGFloat) -> Range<Int> {
        let offsets = rows.rowOffsets
        guard let firstOffset = offsets.first, let lastOffset = offsets.last else { return 0..<0 }
        let heights = rows.rowHeightList
        func boundary(at y: CGFloat, after: Bool = false) -> Int {
            var lo = 0, hi = offsets.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if offsets[mid] < y || (after && offsets[mid] == y) { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }
        func rowEnd(start: Int, end: Int) -> CGFloat {
            let height = (start..<end).reduce(CGFloat(0)) { maximum, index in
                let h = heights.indices.contains(index) ? heights[index] : 0
                return max(maximum, LayoutEngine.measured(h) ? h : rows.rowHeightEstimate)
            }
            return offsets[start] + height
        }
        guard bottom > firstOffset else { return 0..<0 }
        guard top < lastOffset || top < rowEnd(start: boundary(at: lastOffset), end: offsets.count) else { return offsets.count..<offsets.count }
        var first = boundary(at: top)
        if first > 0 {
            let previous = boundary(at: offsets[first - 1])
            if rowEnd(start: previous, end: first) > top { first = previous }
        }
        let end = boundary(at: bottom)
        let startWithNeighbor = first > 0 ? boundary(at: offsets[first - 1]) : 0
        let endWithNeighbor = end < offsets.count ? boundary(at: offsets[end], after: true) : offsets.count
        return startWithNeighbor..<max(startWithNeighbor, endWithNeighbor)
    }
}

final class LoomLazyPrefetchTurn {
    static func afterWake(_ work: @escaping () -> Void) {
        let runLoop = CFRunLoopGetMain()
        guard let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, false, CFIndex.min, { _, _ in work() }) else { return }
        CFRunLoopAddObserver(runLoop, observer, .commonModes)
        if let mode = CFRunLoopCopyCurrentMode(runLoop) { CFRunLoopAddObserver(runLoop, observer, mode) }
    }

    private let clock: () -> CFTimeInterval
    private let deadline: CFTimeInterval
    private var remaining = 2

    init(clock: @escaping () -> CFTimeInterval) {
        self.clock = clock
        deadline = clock() + 0.004
    }

    func takeRow() -> Bool {
        guard remaining > 0, clock() < deadline else { return false }
        remaining -= 1
        return true
    }
}
