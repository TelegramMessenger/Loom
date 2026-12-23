import Foundation

public protocol ChartLegendPressTarget {
    var series: [ChartSeries] { get }
    func hitChip(at point: CGPoint) -> Int?
    func toggle(index: Int) -> [String]?
    func solo(index: Int) -> [String]?
}

public final class ChartLegendPress {
    public typealias Place = (legend: ChartLegendPressTarget, point: CGPoint)

    public static let soloDelay = 0.4

    private let index: Int
    private let seriesID: String
    private let find: (CGPoint) -> Place?
    private let choose: ([String]) -> Void
    private var windowPoint: CGPoint
    private var soloed = false
    private var cancelWait: () -> Void = {}

    public init?(on legend: ChartLegendPressTarget, at point: CGPoint, windowPoint: CGPoint,
          find: @escaping (CGPoint) -> Place?, choose: @escaping ([String]) -> Void) {
        guard let index = legend.hitChip(at: point), legend.series.indices.contains(index) else { return nil }
        self.index = index
        seriesID = legend.series[index].id
        self.windowPoint = windowPoint
        self.find = find
        self.choose = choose
    }

    public func waitForSolo(schedule: (Double, @escaping () -> Void) -> () -> Void = ChartLegendPress.wait) {
        cancelWait = schedule(Self.soloDelay) { [weak self] in self?.solo() }
    }

    public static func wait(_ delay: Double, _ work: @escaping () -> Void) -> () -> Void {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    public func cancel() {
        cancelWait()
    }

    public func move(to windowPoint: CGPoint) {
        self.windowPoint = windowPoint
        if target() == nil { cancel() }
    }

    public func release(at windowPoint: CGPoint) {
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
