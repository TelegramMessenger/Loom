public struct LoomDropContents: Equatable {
    public let kinds: UInt8
    public let files: [String]
    public let text: String
    public let board: String

    public init(kinds: UInt8, files: [String] = [], text: String = "", board: String = "") {
        self.kinds = kinds
        self.files = files
        self.text = text
        self.board = board
    }

    public func hoverArguments(revealed: Bool) -> [Value] {
        [DropKinds.list(kinds), .list(revealed ? files.map { .string($0) } : []), .string(revealed ? text : "")]
    }

    public var dropArguments: [Value] { hoverArguments(revealed: true) + [.string(board)] }
}

public struct LoomDropTargets {
    private struct Target {
        weak var element: Element?
    }

    private var targets: [Target] = []

    public init() {}

    public var isEmpty: Bool { targets.isEmpty }
    public var elements: [Element] { targets.compactMap(\.element) }

    public static func accepts(_ element: Element, kinds: UInt8) -> Bool {
        (element.style.onDrop != nil || element.style.onDropHover != nil) && !element.style.disabled && element.style.dropKinds & kinds != 0
    }

    public static func chain(from element: Element?, kinds: UInt8) -> [Element] {
        var chain: [Element] = []
        var next = element
        while let element = next {
            if accepts(element, kinds: kinds) { chain.append(element) }
            next = element.parent
        }
        return chain.reversed()
    }

    public mutating func move(to chain: [Element]) -> (left: [Element], entered: [Element]) {
        let old = elements
        targets = chain.map { Target(element: $0) }
        return (old.filter { element in !chain.contains { $0 === element } }.reversed(),
                chain.filter { element in !old.contains { $0 === element } })
    }
}
