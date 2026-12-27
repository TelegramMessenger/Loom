#if LOOM_PORTABLE
import CLoomBridge
import Foundation
import LoomGeometry

struct LoomLayerCoverage {
    struct Run {
        let columns: Range<Int>
        let value: Float
    }

    let top: Int
    private(set) var runs: [Run] = []
    private var ends: [Int] = []

    init(top: Int) { self.top = top }

    var rows: Range<Int> { top ..< top + ends.count }

    func runs(in row: Int) -> Range<Int> {
        let index = row - top
        guard ends.indices.contains(index) else { return 0 ..< 0 }
        return (index > 0 ? ends[index - 1] : 0) ..< ends[index]
    }

    mutating func add(_ columns: Range<Int>, _ value: Float) {
        guard value > 0, !columns.isEmpty else { return }
        if runs.count > ends.last ?? 0, let last = runs.last, last.value == value, last.columns.upperBound == columns.lowerBound {
            runs[runs.count - 1] = Run(columns: last.columns.lowerBound ..< columns.upperBound, value: value)
        } else {
            runs.append(Run(columns: columns, value: value))
        }
    }

    mutating func endRow() { ends.append(runs.count) }

    mutating func repeatRow() {
        guard let last = rows.last else { return }
        for index in runs(in: last) { runs.append(runs[index]) }
        endRow()
    }

    func masked(by other: LoomLayerCoverage?) -> LoomLayerCoverage {
        guard let other else { return self }
        var result = LoomLayerCoverage(top: top)
        for row in rows {
            let theirs = other.runs(in: row)
            var first = theirs.lowerBound
            for index in runs(in: row) {
                let run = runs[index]
                while first < theirs.upperBound, other.runs[first].columns.upperBound <= run.columns.lowerBound { first += 1 }
                var next = first
                while next < theirs.upperBound, other.runs[next].columns.lowerBound < run.columns.upperBound {
                    result.add(run.columns.clamped(to: other.runs[next].columns), run.value * other.runs[next].value)
                    next += 1
                }
            }
            result.endRow()
        }
        return result
    }
}

extension LoomLayerRaster {
    static func coverage(of polygons: [[CGPoint]], evenOdd: Bool, in area: (columns: Range<Int>, rows: Range<Int>)) -> LoomLayerCoverage {
        let rect = CGRect(x: area.columns.lowerBound, y: area.rows.lowerBound, width: area.columns.count, height: area.rows.count)
        var coverage = LoomLayerCoverage(top: area.rows.lowerBound)
        guard LoomLayerCanvas.holds(rect) else { return coverage }
        var points: [Double] = []
        for polygon in polygons {
            points.append(Double(polygon.count))
            for point in polygon {
                points.append(Double(point.x))
                points.append(Double(point.y))
            }
        }
        var values = [Float](repeating: 0, count: area.columns.count * area.rows.count)
        guard loom_picture_layer_coverage(LoomPictureRect(rect), evenOdd, points, points.count, &values, values.count) == LOOM_BRIDGE_DONE else { return coverage }
        var index = 0
        for _ in area.rows {
            for x in area.columns {
                coverage.add(x ..< x + 1, values[index])
                index += 1
            }
            coverage.endRow()
        }
        return coverage
    }
}
#endif
