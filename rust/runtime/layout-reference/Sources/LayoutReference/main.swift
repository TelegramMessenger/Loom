import Foundation
@testable import LoomCore
import LoomGeometry

struct Random {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
    mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
}

struct Content {
    var letters = 0
    var advance: CGFloat = 0
    var line: CGFloat = 0
}

final class Measurer: TextMeasurer {
    var content: [Content] = []

    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let c = content[Int(element.node)]
        let ideal = CGFloat(c.letters) * c.advance
        broke[ObjectIdentifier(element)] = maxWidth < ideal
        if maxWidth >= ideal { return CGSize(width: ideal, height: c.line) }
        let perLine = max(1, Int((maxWidth / c.advance).rounded(.down)))
        let lines = (c.letters + perLine - 1) / perLine
        return CGSize(width: min(CGFloat(perLine) * c.advance, maxWidth), height: CGFloat(lines) * c.line)
    }
    func textBrokeLines(_ element: Element) -> Bool? {
        broke[ObjectIdentifier(element)]
    }
    var broke: [ObjectIdentifier: Bool] = [:]
    func imageSize(_ element: Element) -> CGSize {
        let c = content[Int(element.node)]
        return CGSize(width: c.advance * 3, height: c.line)
    }
    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        switch element.kind {
        case .textField: return CGSize(width: maxWidth.isFinite ? maxWidth : 180, height: content[Int(element.node)].line + 8)
        case .media: return maxWidth.isFinite ? CGSize(width: maxWidth, height: maxWidth * 0.5) : nil
        default: return nil
        }
    }
    func firstBaseline(_ element: Element) -> CGFloat? { content[Int(element.node)].line * 0.75 }
    func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat? { height / 2 + 4 }
}

var output = ""
func emit(_ line: String) {
    output += line
    output += "\n"
    if output.utf8.count > 1 << 20 { flushOutput() }
}
func flushOutput() {
    FileHandle.standardOutput.write(Data(output.utf8))
    output = ""
}
func hex(_ v: CGFloat) -> String { String(Double(v).bitPattern, radix: 16) }
func hex(_ s: CGSize) -> String { hex(s.width) + " " + hex(s.height) }

let containers: [NodeKind] = [.vstack, .vstack, .vstack, .hstack, .hstack, .hstack, .zstack, .zstack, .button, .scroll, .hscroll, .list, .hlist, .grid, .wrap, .fits, .group, .conditional]
let leaves: [NodeKind] = [.text, .text, .text, .text, .text, .image, .spacer, .divider, .toggle, .rect, .rect, .circle, .spinner, .media, .slider, .textField, .progress, .searchField, .segments, .codeField, .stepSlider, .colorPicker]

final class Scenario {
    var random: Random
    let measurer = Measurer()
    let engine: LayoutEngine
    var elements: [Element] = []
    var root: Element
    let rich: Bool
    var viewport: CGSize

    init(seed: UInt64) {
        var r = Random(state: seed)
        rich = r.chance(60)
        engine = LayoutEngine(measurer: measurer)
        engine.scale = r.chance(50) ? 2 : 1
        engine.fractionalFrames = r.chance(30)
        engine.interfaceScale = r.chance(10) ? 1.25 : 1
        engine.rightToLeft = r.chance(20)
        engine.visibleReflowOnly = r.chance(25)
        engine.holdsHiddenPages = r.chance(30)
        viewport = CGSize(width: CGFloat(80 + r.below(900)), height: CGFloat(80 + r.below(900)))
        random = r
        root = Element(node: 0, kind: .vstack, scope: LocalScope.make(capacity: 0))
        emit("scenario \(seed) \(hex(engine.scale)) \(engine.fractionalFrames ? 1 : 0) \(hex(engine.interfaceScale)) \(engine.rightToLeft ? 1 : 0) \(engine.visibleReflowOnly ? 1 : 0) \(engine.holdsHiddenPages ? 1 : 0)")
        root = tree(depth: 1 + random.below(5), allowsLazy: true, top: true)
        emit("root \(root.node)")
    }

    func make(_ kind: NodeKind, row: Int? = nil) -> Element {
        let e = Element(node: Int32(elements.count), kind: kind, scope: LocalScope.make(row.map { [Value.int($0)] } ?? []))
        elements.append(e)
        measurer.content.append(Content())
        emit("new \(kind.rawValue) \(row ?? -1)")
        return e
    }

    func setContent(_ e: Element) {
        let c = Content(letters: random.chance(5) ? 0 : 1 + random.below(random.chance(20) ? 200 : 18),
                        advance: random.pick([7, 6.5, 7.3125, 8.1, 5.77]), line: random.pick([16, 17, 14.5, 20, 22.4]))
        measurer.content[Int(e.node)] = c
        emit("content \(e.node) \(c.letters) \(hex(c.advance)) \(hex(c.line))")
    }

    func apply(_ e: Element, _ key: PropKey, _ value: Value) {
        e.updateStyle { $0.apply(key, value) }
        e.styleStamp &+= 1
        let text: String
        switch value {
        case .null: text = "n"
        case let .bool(b): text = "b \(b ? 1 : 0)"
        case let .int(i): text = "i \(i)"
        case let .double(d): text = "d \(String(d.bitPattern, radix: 16))"
        case let .string(s): text = "s \(s)"
        default: fatalError()
        }
        emit("prop \(e.node) \(key.rawValue) \(text)")
    }

    func setChildren(_ e: Element, _ children: [Element]) {
        e.children = children
        for c in children { c.parent = e }
        e.forgetLayoutChildren()
        emit("kids \(e.node)" + children.map { " \($0.node)" }.joined())
    }

    func number() -> Value {
        switch random.below(6) {
        case 0: return .double(Double(random.below(300)) / 2)
        case 1: return .double(Double(random.below(3000)) / 7)
        default: return .int(random.below(40) * 5)
        }
    }

    func length() -> Value {
        switch random.below(8) {
        case 0...2: return .string("infinity")
        case 3: return .string("\(random.pick([25, 33, 50, 70, 100, 120]))%")
        default: return number()
        }
    }

    func align() -> Value {
        .string(random.pick(["leading", "center", "trailing", "top", "bottom", "stretch", "topLeading", "bottomTrailing", "firstBaseline", "topTrailing", "bottomLeading", ""]))
    }

    func decorate(_ e: Element, _ times: Int) {
        for _ in 0..<times { change(e) }
    }

    func change(_ e: Element) {
        let common: [PropKey] = [.width, .height, .maxWidth, .maxWidth, .maxHeight, .minWidth, .minHeight, .padding, .paddingH, .paddingV, .grow, .priority]
        let rare: [PropKey] = [.margin, .marginH, .marginTop, .alignSelf, .aspect, .hidden, .pixelSnap, .maskContent, .marginLeading, .paddingTop, .paddingTrailing, .counter, .firstLineIndent, .truncation, .layoutDirection]
        let box: [PropKey] = [.spacing, .spacing, .align, .align, .align, .justify, .justify, .pixelCenter, .ceilShares, .alignsOverflow, .rowSpacing]
        let isBox = containers.contains(e.kind)
        let key = isBox && random.chance(50) ? random.pick(box) : rich && random.chance(35) ? random.pick(rare) : random.pick(common)
        switch key {
        case .width, .height, .maxWidth, .maxHeight: apply(e, key, random.chance(15) ? .null : length())
        case .align, .alignSelf: apply(e, key, random.chance(15) ? .null : align())
        case .justify: apply(e, key, .string(random.pick(["start", "center", "end", "spaceBetween", "other"])))
        case .hidden, .maskContent: apply(e, key, .bool(random.chance(40)))
        case .ceilShares, .alignsOverflow, .counter: apply(e, key, .bool(random.chance(60)))
        case .pixelSnap: apply(e, key, .bool(random.chance(30)))
        case .pixelCenter: apply(e, key, random.pick([.bool(true), .bool(false), .string("round"), .string("roundX"), .string("shares")]))
        case .grow: apply(e, key, random.pick([.int(1), .int(0), .int(2), .double(0.5), .int(3)]))
        case .priority: apply(e, key, .int(random.below(3)))
        case .aspect: apply(e, key, random.pick([.null, .int(1), .double(1.5), .double(0.75), .double(1.7778)]))
        case .truncation: apply(e, key, .string(random.pick(["balance", "tail"])))
        case .layoutDirection: apply(e, key, .string(random.pick(["rtl", "ltr", ""])))
        case .padding, .paddingH, .paddingV, .paddingTop, .paddingTrailing, .margin, .marginH, .marginTop, .marginLeading:
            apply(e, key, random.pick([.int(0), .int(4), .int(8), .int(12), .double(3.5), .double(6.25)]))
        case .spacing, .rowSpacing: apply(e, key, random.pick([.int(0), .int(2), .int(6), .int(10), .double(4.5), .null]))
        default: apply(e, key, random.chance(10) ? .null : number())
        }
    }

    func tree(depth: Int, allowsLazy: Bool, top: Bool = false) -> Element {
        guard depth > 0 else {
            let e = make(random.pick(leaves))
            setContent(e)
            if random.chance(45) { decorate(e, 1 + random.below(3)) }
            return e
        }
        let e = make(top && random.chance(60) ? random.pick([.vstack, .zstack, .scroll]) : random.pick(containers))
        setContent(e)
        if random.chance(60) { decorate(e, 1 + random.below(4)) }
        if e.kind == .list, random.chance(40) || e.kind == .grid { grid(e) }
        if e.kind == .grid { grid(e) }
        if e.kind == .hscroll, random.chance(40) {
            apply(e, .pager, .bool(true))
            apply(e, .value, .int(random.below(3)))
        }
        if e.kind == .scroll, random.chance(20) { apply(e, .anchor, .string("bottom")) }
        var children: [Element] = []
        if e.kind == .list || e.kind == .hlist, allowsLazy, random.chance(65) {
            if random.chance(30) { children.append(tree(depth: 0, allowsLazy: false)) }
            children.append(lazy(depth: min(2, depth - 1)))
            if random.chance(25) { children.append(tree(depth: 0, allowsLazy: false)) }
            if random.chance(15) { children.append(lazy(depth: 0)) }
        } else {
            for _ in 0..<random.below(random.chance(10) ? 12 : 5) {
                children.append(tree(depth: random.below(depth), allowsLazy: allowsLazy))
            }
        }
        setChildren(e, children)
        return e
    }

    func grid(_ e: Element) {
        if random.chance(60) { apply(e, .columns, .int(1 + random.below(5))) } else { apply(e, .minCellWidth, .int(30 + random.below(90))) }
        if random.chance(50) { apply(e, .cellHeight, .double(Double(20 + random.below(60)) + (random.chance(20) ? 0.3 : 0))) }
    }

    func lazy(depth: Int) -> Element {
        let e = make(.forEach)
        let count = random.below(60)
        e.lazyRows = [Element?](repeating: nil, count: count)
        e.rowHeights = [CGFloat](repeating: 0, count: count)
        emit("lazy \(e.node) \(count)")
        if random.chance(30), count > 0 {
            var headers: [Int] = []
            var at = random.below(4)
            while at < count {
                headers.append(at)
                at += 1 + random.below(12)
            }
            e.sectionRows = headers
            emit("headers \(e.node)" + headers.map { " \($0)" }.joined())
        }
        let first = random.below(max(1, count / 2))
        for i in first..<min(count, first + random.below(14)) { realize(e, i, depth: depth) }
        return e
    }

    func realize(_ e: Element, _ i: Int, depth: Int) {
        guard e.lazyRows?[i] == nil else { return }
        let row = make(.group, row: i)
        setChildren(row, (0..<(random.chance(85) ? 1 : random.below(3))).map { _ in tree(depth: depth, allowsLazy: false) })
        e.setLazyRow(i, row)
        emit("realize \(e.node) \(i) \(row.node)")
        setChildren(e, e.children + [row])
    }

    func invalidate(_ e: Element) {
        e.invalidateLayout()
        emit("mark \(e.node)")
    }

    var reachable: [Element] {
        var found: [Element] = []
        func walk(_ e: Element) {
            found.append(e)
            e.children.forEach(walk)
        }
        walk(root)
        return found
    }

    func layout() {
        engine.layout(root, in: viewport)
        let all = reachable
        emit("layout \(hex(viewport)) \(all.count)")
        for e in all {
            var line = "\(e.node) \(hex(e.frame.minX)) \(hex(e.frame.minY)) \(hex(e.frame.width)) \(hex(e.frame.height))"
            if e.kind == .scroll || e.kind == .hscroll { line += " \(hex(e.scrollOffset.x)) \(hex(e.scrollOffset.y)) \(hex(e.contentSize))" }
            if e.isLazy { line += " \(hex(e.totalHeight)) \(e.rowOffsets.count)" + e.rowOffsets.map { " " + hex($0) }.joined() }
            emit(line)
        }
        emit("counts \(engine.measureCount) \(engine.placeCount) \(engine.arrangeCount)")
    }

    func step() {
        let all = reachable
        switch random.below(12) {
        case 0, 1:
            viewport = CGSize(width: CGFloat(60 + random.below(1000)), height: CGFloat(60 + random.below(1000)))
        case 2:
            viewport.width += random.pick([1, -1, 0.5, 20])
            viewport.width = max(10, viewport.width)
        case 3, 4, 5:
            let e = random.pick(all)
            let hidden = e.storedStyle.hidden
            change(e)
            if hidden != e.storedStyle.hidden { e.forgetLayoutChildren(); emit("forget \(e.node)") }
            invalidate(e)
        case 6:
            let e = random.pick(all)
            setContent(e)
            invalidate(e)
        case 7:
            for e in all where e.kind == .scroll || e.kind == .hscroll {
                var offset = e.scrollOffset
                if e.kind == .scroll { offset.y = CGFloat(random.below(Int(max(1, min(1e6, e.maxScrollOffset)))) ) } else { offset.x = CGFloat(random.below(200)) }
                e.scrollOffset = offset
                if e.kind == .scroll { e.sticksToBottom = false }
                emit("scroll \(e.node) \(hex(offset.x)) \(hex(offset.y))")
            }
        case 8:
            let lists = all.filter { $0.isLazy && $0.rowCount > 0 }
            guard !lists.isEmpty else { return }
            let e = random.pick(lists)
            let first = random.below(e.rowCount)
            for i in first..<min(e.rowCount, first + 1 + random.below(5)) { realize(e, i, depth: random.below(2)) }
            invalidate(e)
        case 9:
            let lists = all.filter { $0.isLazy && !$0.children.isEmpty }
            guard !lists.isEmpty else { return }
            let e = random.pick(lists)
            let row = random.pick(e.children)
            guard let i = row.locals.last?.asInt else { return }
            e.setLazyRow(i, nil)
            emit("unrealize \(e.node) \(i)")
            setChildren(e, e.children.filter { $0 !== row })
            invalidate(e)
        case 10:
            let lists = all.filter { $0.isLazy && $0.sectionRows == nil }
            guard !lists.isEmpty else { return }
            insert(random.pick(lists))
        default:
            let boxes = all.filter { !$0.isLazy && containers.contains($0.kind) && $0.parent?.isLazy != true }
            guard !boxes.isEmpty else { return }
            let e = random.pick(boxes)
            var children = e.children
            if random.chance(50) || children.isEmpty {
                children.insert(tree(depth: random.below(3), allowsLazy: false), at: random.below(children.count + 1))
            } else {
                children.remove(at: random.below(children.count))
            }
            setChildren(e, children)
            invalidate(e)
        }
    }

    func insert(_ e: Element) {
        let n = e.rowCount
        let at = random.below(n + 1)
        let removes = n > 0 && at < n && random.chance(40)
        if removes {
            let row = e.lazyRows?[at] ?? nil
            e.lazyRows?.remove(at: at)
            e.rowHeights.remove(at: at)
            if e.rowOffsets.count == n { e.rowOffsets.remove(at: at) }
            emit("cut \(e.node) \(at)")
            for x in e.children { if let i = x.locals.last?.asInt, i > at { x.scope.set(0, .int(i - 1)) } }
            if let row { setChildren(e, e.children.filter { $0 !== row }) }
            e.requestReflow(from: at, through: at - 1, countChanged: true)
        } else {
            e.lazyRows?.insert(nil, at: at)
            e.rowHeights.insert(0, at: at)
            if e.rowOffsets.count == n { e.rowOffsets.insert(0, at: at) }
            emit("open \(e.node) \(at)")
            for x in e.children { if let i = x.locals.last?.asInt, i >= at { x.scope.set(0, .int(i + 1)) } }
            e.requestReflow(from: at, through: at, countChanged: true)
        }
        invalidate(e)
    }

    func run(_ steps: Int) {
        layout()
        for _ in 0..<steps {
            step()
            layout()
        }
        if random.chance(40) {
            engine.visibleResizeOnly = true
            emit("live 1")
            for _ in 0..<3 {
                viewport.width = max(40, viewport.width + CGFloat(random.below(80) - 40))
                layout()
            }
            engine.visibleResizeOnly = false
            emit("live 0")
            _ = engine.takeDeferredResize()
            emit("settle")
            layout()
        }
    }
}

let arguments = CommandLine.arguments
let first = UInt64(arguments.count > 1 ? arguments[1] : "1") ?? 1
let count = UInt64(arguments.count > 2 ? arguments[2] : "100") ?? 100
let steps = Int(arguments.count > 3 ? arguments[3] : "8") ?? 8
for seed in first..<(first + count) {
    Scenario(seed: seed).run(steps)
}
flushOutput()
