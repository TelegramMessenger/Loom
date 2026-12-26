import LoomCore

extension Codegen {
    static let menuPointNames = ["x", "y", "rootX", "rootY"]
    static let menuOnlyNames = ["segment"]

    static func pointNames(_ key: PropKey) -> [String] {
        menuPointNames + (key == .onMenu ? menuOnlyNames : ["modifiers"])
    }

    mutating func actionProp(_ key: PropKey, _ stmts: [StmtAST], scope: Scope, exclusive: Bool, props: inout [Prop]) throws {
        if key == .onHover { return try hoverActionProp(stmts, scope: scope, exclusive: exclusive, props: &props) }
        let free = key == .onMenu || key == .onTap ? try freeMenuPointNames(stmts, scope, names: Codegen.pointNames(key)) : []
        guard !free.isEmpty else {
            props.append(Prop(key, .action(try action(stmts, actionScope(key, scope), exclusive: exclusive))))
            return
        }
        let inner = Scope(parent: scope)
        let names = Codegen.pointNames(key)
        for (i, name) in names.enumerated() where free.contains(name) { inner.locals[name] = scope.localCount + Int32(i) }
        inner.localCount = scope.localCount + Int32(names.count)
        props.append(Prop(key, .action(try action(stmts, inner, exclusive: exclusive))))
        props.append(Prop(key == .onMenu ? .menuPoint : .tapPoint, .constant(true)))
    }

    mutating func hoverActionProp(_ stmts: [StmtAST], scope: Scope, exclusive: Bool, props: inout [Prop]) throws {
        let free = try freeMenuPointNames(stmts, scope, names: ["x", "y"])
        let inner = actionScope(.onHover, scope)
        guard !free.isEmpty else {
            props.append(Prop(.onHover, .action(try action(stmts, inner, exclusive: exclusive))))
            return
        }
        for (i, name) in ["x", "y"].enumerated() where free.contains(name) { inner.locals[name] = scope.localCount + 1 + Int32(i) }
        inner.localCount = scope.localCount + 3
        props.append(Prop(.onHover, .action(try action(stmts, inner, exclusive: exclusive))))
        props.append(Prop(.hoverPoint, .constant(true)))
    }

    static let pointlessTapKinds: Set<NodeKind> = [.textField, .searchField, .codeField, .tokenField, .segments]

    static func checkedProps(_ props: [Prop], for kind: NodeKind, at loc: Location) throws -> [Prop] {
        func has(_ key: PropKey) -> Bool {
            props.indices.contains { props[$0].key == key }
        }
        func error(_ message: String) -> CompileError {
            CompileError(message: message, line: loc.line, column: loc.column)
        }
        if has(.tapPoint), pointlessTapKinds.contains(kind) {
            throw error("the .onTap of a \(kind) gets no pointer position (x, y, rootX, rootY); read the position on a view around it")
        }
        if has(.secretField) {
            guard kind == .textField || kind == .codeField else {
                throw error(".secretField belongs on a TextField or a CodeField, not on a \(kind)")
            }
            if has(.binding) {
                throw error(".secretField keeps the text out of state: leave out text: / code: on this \(kind)")
            }
        }
        if has(.secretFormat), !has(.secretText) {
            throw error("format: belongs to .secretText")
        }
        if has(.secretText) {
            guard kind == .text else {
                throw error(".secretText belongs on a Text, not on a \(kind)")
            }
            for key in [PropKey.selectable, .markdown, .spans] where has(key) {
                throw error(".secretText draws the host's plain text: leave out .\(key) on this Text")
            }
        }
        if kind != .scroll {
            for key in [PropKey.contentInsets, .scrollerInsets] where has(key) {
                throw error(".\(key) belongs on a vertical ScrollView, not on a \(kind)")
            }
        }
        return dedupe(props)
    }

    mutating func freeMenuPointNames(_ stmts: [StmtAST], _ scope: Scope, names: [String]) throws -> Set<String> {
        var found = Set<String>()
        Codegen.collectFree(Set(names), stmts, bound: [], into: &found)
        var free = Set<String>()
        for name in found {
            if scope.lookupReference(name) != nil { continue }
            if scope.module == 0, slots[name] != nil { continue }
            var scratch: [Instr] = []
            if (try? emitModuleConstant(name, scope: scope, code: &scratch)) == true { continue }
            free.insert(name)
        }
        return free
    }

    static func collectFree(_ names: Set<String>, _ stmts: [StmtAST], bound: Set<String>, into found: inout Set<String>) {
        var bound = bound
        for s in stmts {
            for e in s.expressions { collectFree(names, e, bound: bound, into: &found) }
            var inner = bound
            switch s {
            case let .local(name, _, _, _, _): bound.insert(name)
            case let .forEach(item, index, _, _, _): inner.formUnion([item, index].compactMap { $0 })
            case let .tryCatch(_, error?, _, _): inner.insert(error)
            default: break
            }
            for (index, body) in s.bodies.enumerated() {
                if case .tryCatch = s, index == 0 {
                    collectFree(names, body, bound: bound, into: &found)
                } else {
                    collectFree(names, body, bound: inner, into: &found)
                }
            }
        }
    }

    static func collectFree(_ names: Set<String>, _ e: ExprAST, bound: Set<String>, into found: inout Set<String>) {
        var bound = bound
        if case let .ident(name, _) = e, names.contains(name), !bound.contains(name) { found.insert(name) }
        if case let .lambda(params, _, _) = e { bound.formUnion(params) }
        for part in e.parts { collectFree(names, part, bound: bound, into: &found) }
    }
}
