import Foundation
import LoomCore

protocol ChartLegendPressTarget: AnyObject {
    var series: [ChartSeries] { get }
    func hitChip(at point: CGPoint) -> Int?
    func toggle(index: Int) -> [String]?
    func solo(index: Int) -> [String]?
}

final class ChartLegendPress {
    typealias Place = (legend: ChartLegendPressTarget, point: CGPoint)

    static let soloDelay = 0.4

    private let index: Int
    private let seriesID: String
    private let find: (CGPoint) -> Place?
    private let choose: ([String]) -> Void
    private var windowPoint: CGPoint
    private var soloed = false
    private var work: DispatchWorkItem?

    init?(on legend: ChartLegendPressTarget, at point: CGPoint, windowPoint: CGPoint,
          find: @escaping (CGPoint) -> Place?, choose: @escaping ([String]) -> Void) {
        guard let index = legend.hitChip(at: point), legend.series.indices.contains(index) else { return nil }
        self.index = index
        seriesID = legend.series[index].id
        self.windowPoint = windowPoint
        self.find = find
        self.choose = choose
    }

    func waitForSolo(schedule: (Double, DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        let work = DispatchWorkItem { [weak self] in self?.solo() }
        self.work = work
        schedule(Self.soloDelay, work)
    }

    func cancel() {
        work?.cancel()
    }

    func move(to windowPoint: CGPoint) {
        self.windowPoint = windowPoint
        if target() == nil { cancel() }
    }

    func release(at windowPoint: CGPoint) {
        cancel()
        self.windowPoint = windowPoint
        if !soloed, let ids = target()?.toggle(index: index) { choose(ids) }
    }

    private func solo() {
        soloed = true
        if let ids = target()?.solo(index: index) { choose(ids) }
    }

    private func target() -> ChartLegendPressTarget? {
        guard let (legend, point) = find(windowPoint), legend.series.indices.contains(index), legend.series[index].id == seriesID else { return nil }
        return legend.hitChip(at: point) == index ? legend : nil
    }
}
