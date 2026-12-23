import Foundation

struct LoomKeyframeSteps: Equatable {
    let kept: [Int]
    let times: [Double]

    init(count: Int, times given: [Double]?, repeats: (Int) -> Bool) {
        kept = (0..<count).filter { $0 == 0 || !repeats($0) }
        times = kept.map { index in
            if let given, given.count == count { return given[index] }
            return Double(index) / Double(count)
        } + [1]
    }
}
