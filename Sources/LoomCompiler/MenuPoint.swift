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
            switch s {
            case let .assign(_, e, _), let .compound(_, _, e, _), let .append(_, e, _), let .remove(_, e, _):
                collectFree(names, e, bound: bound, into: &found)
            case let .setIndex(_, a, b, _):
                collectFree(names, a, bound: bound, into: &found)
                collectFree(names, b, bound: bound, into: &found)
            case let .setField(_, index, _, value, _):
                if let index { collectFree(names, index, bound: bound, into: &found) }
                collectFree(names, value, bound: bound, into: &found)
            case let .emit(_, args), let .host(_, args, _), let .callAction(_, args, _):
                for a in args { collectFree(names, a, bound: bound, into: &found) }
            case let .awaitStmt(_, args, timeout, _):
                for a in args { collectFree(names, a, bound: bound, into: &found) }
                if let timeout { collectFree(names, timeout, bound: bound, into: &found) }
            case let .animate(_, body):
                collectFree(names, body, bound: bound, into: &found)
            case let .timer(_, key, delay, _, body, _):
                if let key { collectFree(names, key, bound: bound, into: &found) }
                collectFree(names, delay, bound: bound, into: &found)
                collectFree(names, body, bound: bound, into: &found)
            case let .ifElse(c, a, b):
                collectFree(names, c, bound: bound, into: &found)
                collectFree(names, a, bound: bound, into: &found)
                collectFree(names, b, bound: bound, into: &found)
            case let .local(name, e, _, _, _):
                collectFree(names, e, bound: bound, into: &found)
                bound.insert(name)
            case let .forEach(item, index, items, body, _):
                collectFree(names, items, bound: bound, into: &found)
                var inner = bound
                inner.insert(item)
                if let index { inner.insert(index) }
                collectFree(names, body, bound: inner, into: &found)
            case let .tryCatch(body, error, catchBody, _):
                collectFree(names, body, bound: bound, into: &found)
                var inner = bound
                if let error { inner.insert(error) }
                collectFree(names, catchBody, bound: inner, into: &found)
            case let .returnStmt(e, _):
                if let e { collectFree(names, e, bound: bound, into: &found) }
            case .toggle, .cancelTimer:
                break
            }
        }
    }

    static func collectFree(_ names: Set<String>, _ e: ExprAST, bound: Set<String>, into found: inout Set<String>) {
        switch e {
        case let .ident(name, _):
            if names.contains(name), !bound.contains(name) { found.insert(name) }
        case .literal, .binding, .enumCase:
            break
        case let .interpolation(items), let .list(items):
            for i in items { collectFree(names, i, bound: bound, into: &found) }
        case let .record(fields):
            for (_, v) in fields { collectFree(names, v, bound: bound, into: &found) }
        case let .unary(_, a), let .field(a, _, _):
            collectFree(names, a, bound: bound, into: &found)
        case let .binary(_, a, b), let .index(a, b):
            collectFree(names, a, bound: bound, into: &found)
            collectFree(names, b, bound: bound, into: &found)
        case let .ternary(a, b, c):
            collectFree(names, a, bound: bound, into: &found)
            collectFree(names, b, bound: bound, into: &found)
            collectFree(names, c, bound: bound, into: &found)
        case let .call(_, args, _):
            for a in args { collectFree(names, a, bound: bound, into: &found) }
        case let .lambda(params, body, _):
            collectFree(names, body, bound: bound.union(params), into: &found)
        case let .awaitCall(_, args, timeout, _):
            for a in args { collectFree(names, a, bound: bound, into: &found) }
            if let timeout { collectFree(names, timeout, bound: bound, into: &found) }
        }
    }
}
