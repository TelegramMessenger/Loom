import Foundation
import LoomCoreAnimation

public enum LoomPieChartSimulation {
    public static let hoverRate: Double = 120
    public static let hoverStep: Double = 0.016 * 8 * 60 / hoverRate
    public static let maxFrames = 512

    public static func easeInOut(_ x: Double) -> Double {
        LoomAnimationTiming.snappingBezier(0.42, 0, 0.58, 1, x)
    }

    public static func simulate(_ sel0: [Double], _ rad0: [Double], selected: Int?, step: Double = hoverStep) -> (selection: [Double], radius: [Double], count: Int) {
        let n = sel0.count
        var sel = sel0, rad = rad0
        var outSel = sel0, outRad = rad0
        var count = 1
        var nextSel = sel, nextRad = rad
        while count < maxFrames {
            var any = false
            for i in 0..<n {
                if i == selected {
                    nextSel[i] = min(sel[i] + step, 1)
                } else {
                    nextSel[i] = sel[i] > 0 ? max(0, sel[i] - step) : 0
                }
                if nextSel[i] > 0 { any = true }
            }
            for i in 0..<n {
                nextRad[i] = any && nextSel[i] == 0 ? min(rad[i] + step, 1) : max(rad[i] - step, 0)
            }
            if nextSel == sel && nextRad == rad { break }
            outSel.append(contentsOf: nextSel)
            outRad.append(contentsOf: nextRad)
            sel = nextSel
            rad = nextRad
            count += 1
        }
        return (outSel, outRad, count)
    }
}
