import Foundation
import LoomCore

struct LoomTabGroupState {
    struct Settings: Equatable {
        let selected: Int
        let reorder: Bool
        let hidden: Bool

        init(_ value: Value) {
            var fields = LoomRecord()
            if case let .record(record) = value { fields = record }
            selected = fields["selected"]?.asInt ?? 0
            reorder = fields["reorder"]?.isTruthy ?? false
            hidden = fields["hidden"]?.isTruthy ?? false
        }
    }

    struct Contents: Equatable {
        var size: CGSize = .zero
        var keys: [ObjectIdentifier] = []
        var ids: [String] = []
    }

    struct Change: Equatable {
        let selects: Bool
        let rebuilds: Bool
        let cancels: Bool
    }

    enum Drag: Equatable {
        case none
        case still
        case selects(moved: Bool)
        case reorders(started: Bool)
    }

    enum Choice: Equatable {
        case selected(Int)
        case repeated(Int)
    }

    static let previewScale: CGFloat = 1.15

    let elastic: Bool
    private(set) var contents = Contents()
    private(set) var selectedIndex = 0
    private(set) var allowsReordering = false
    private(set) var gesture: LoomTabGroupGesture?
    private(set) var previewIndex: Int?

    init(elastic: Bool) {
        self.elastic = elastic
    }

    var count: Int { contents.keys.count }
    var stretches: Bool { elastic && !allowsReordering }

    var reorderGesture: LoomTabGroupGesture? {
        gesture.flatMap { $0.reordersTabs && $0.isDragging ? $0 : nil }
    }

    var selectionGesture: LoomTabGroupGesture? {
        gesture.flatMap { $0.reordersTabs ? nil : $0 }
    }

    var shownPosition: CGFloat { selectionGesture?.position ?? CGFloat(selectedIndex) }

    func change(to settings: Settings, _ next: Contents, groupChanged: Bool) -> Change {
        let selects = Self.clamped(settings.selected, to: next.keys.count) != selectedIndex
        let rebuilds = next.size != contents.size || Set(next.keys) != Set(contents.keys)
        let interrupts = stretches && (selects || next.keys != contents.keys || next.ids != contents.ids)
        return Change(selects: selects, rebuilds: rebuilds, cancels: settings.hidden || rebuilds || groupChanged || interrupts || settings.reorder != allowsReordering)
    }

    mutating func apply(_ settings: Settings, _ next: Contents) {
        allowsReordering = settings.reorder
        contents = next
        selectedIndex = Self.clamped(settings.selected, to: count)
    }

    mutating func removeItems() {
        contents.keys = []
        contents.ids = []
    }

    mutating func press(_ index: Int, at point: CGPoint, center: CGFloat, resting: CGFloat, timestamp: TimeInterval, in layout: LoomTabGroupLayout) {
        gesture = LoomTabGroupGesture(start: point, center: center, sourceIndex: index, pressedAt: timestamp, heldPosition: center == resting ? nil : layout.position(at: center))
    }

    mutating func drag(to point: CGPoint, timestamp: TimeInterval, in layout: LoomTabGroupLayout) -> Drag {
        guard var gesture else { return .none }
        guard let drag = gesture.drag(to: point, timestamp: timestamp, layout: layout, canReorder: allowsReordering && count > 1) else { return .still }
        self.gesture = gesture
        return gesture.reordersTabs ? .reorders(started: drag.started) : .selects(moved: drag.changed)
    }

    mutating func endGesture() -> LoomTabGroupGesture? {
        defer { gesture = nil }
        return gesture
    }

    mutating func choose(_ gesture: LoomTabGroupGesture) -> Choice {
        let index = gesture.nearestIndex(count: count)
        guard index != selectedIndex else { return .repeated(index) }
        selectedIndex = index
        return .selected(index)
    }

    mutating func reorder(_ gesture: LoomTabGroupGesture) {
        selectedIndex = gesture.indexAfterReorder(of: selectedIndex, count: count)
    }

    mutating func updatePreview() -> Int? {
        let preview = selectionGesture.map { $0.nearestIndex(count: count) }
        guard preview != previewIndex else { return nil }
        previewIndex = preview
        return preview ?? -1
    }

    func itemScale(_ index: Int, nativeLens: Bool, reduceMotion: Bool) -> CGFloat {
        guard !nativeLens, !reduceMotion, let selectionGesture else { return 1 }
        return index == selectionGesture.nearestIndex(count: count) ? Self.previewScale : 1
    }

    func itemCenter(_ index: Int, width: CGFloat, in layout: LoomTabGroupLayout) -> CGFloat {
        if let position = gesture?.followedPosition(of: index) { return layout.selectionFrame(at: position, lifted: false, nativeLens: false).midX }
        return layout.restingCenter(of: gesture?.slot(of: index) ?? index, width: width)
    }

    private static func clamped(_ index: Int, to count: Int) -> Int { max(0, min(count - 1, index)) }
}
