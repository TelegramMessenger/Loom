import LoomCore

extension Codegen {
    func closure(_ expression: ExprAST, in scope: Scope) -> (expression: ExprAST, scope: Scope)? {
        if case .lambda = expression { return (expression, scope) }
        guard case let .ident(name, _) = expression else { return nil }
        return closure(named: name, in: scope)
    }

    func closure(named name: String, in scope: Scope) -> (expression: ExprAST, scope: Scope)? {
        guard let (body, caller) = scope.lookupParam(name) else { return nil }
        return closure(body, in: caller)
    }

    mutating func emitHigherOrder(_ name: String, _ args: [ExprAST], _ scope: Scope, _ code: inout [Instr], loc: Location) throws {
        let symbol = modules?.symbol(name, module: scope.module) ?? name
        guard let function = pureDeclaration(symbol), let types = file.functionTypes[symbol],
              function.params.count == args.count else { throw error("wrong number of arguments for \(name)", loc) }
        let generics = try genericBindings(types, parameters: function.params, arguments: args, scope: scope, loc: loc)
        var boundClosures: [String: (ExprAST, Scope)] = [:]
        var values: [ExprAST] = []
        var names: [String] = []
        var declaredTypes: [String: LoomType] = [:]
        for (parameter, argument) in zip(function.params, args) {
            if let annotation = types.parameters[parameter] {
                if annotation == .named("fn") {
                    guard let closure = closure(argument, in: scope) else { throw error("\(parameter) expects a closure", loc) }
                    boundClosures[parameter] = (closure.expression, closure.scope)
                    continue
                }
                let declared = substitute(annotation, generics: types.generics, bindings: generics)
                try requireType(argument, declared, scope: scope, loc: loc)
                declaredTypes[parameter] = declared
            }
            values.append(argument)
            names.append(parameter)
        }
        let declaration = Scope(parent: nil, module: modules?.origins[symbol] ?? 0)
        let unbound = types.generics.subtracting(generics.keys)
        let lets = (file.funcBindings[symbol] ?? []).map { binding -> PureBinding in
            let type = binding.type.flatMap { substitute($0, generics: unbound, bindings: [:]) == $0 ? substitute($0, generics: types.generics, bindings: generics) : nil }
            return PureBinding(name: binding.name, type: type, value: binding.value, loc: binding.loc)
        }
        let result = types.result.map { (substitute($0, generics: types.generics, bindings: generics), function.loc) }
        try emitScopedCall(values, parameters: names, declaredTypes: declaredTypes, body: function.body, lets: lets, result: result, caller: scope, closureScope: declaration, bindings: boundClosures, code: &code, loc: loc)
    }

    mutating func emitScopedCall(_ args: [ExprAST], parameters: [String], declaredTypes: [String: LoomType] = [:], body: ExprAST, lets: [PureBinding] = [], result: (type: LoomType, loc: Location)? = nil, caller: Scope, closureScope: Scope, bindings: [String: (ExprAST, Scope)], code: inout [Instr], loc: Location) throws {
        guard expansionDepth < 32, caller.localCount + Int32(EachOp.map.frame) <= Self.maxLocals else { throw error("closure expands too deeply", loc) }
        expansionDepth += 1
        defer { expansionDepth -= 1 }
        let frame = Scope(parent: closureScope)
        frame.localCount = caller.localCount
        frame.bindLocal("$arguments")
        frame.localCount = caller.localCount + Int32(EachOp.map.frame)
        let bodyScope = Scope(parent: frame)
        bodyScope.params = bindings
        for (index, name) in parameters.enumerated() {
            bodyScope.params[name] = (.index(.ident("$arguments", loc), .literal(.int(index))), frame)
            let inferred = typeOf(args[index], caller)
            if let declared = declaredTypes[name], !compatible(inferred, with: declared.unwrapped) {
                bodyScope.localTypes[name] = declared
            } else {
                bodyScope.localTypes[name] = inferred
            }
        }
        for arg in args { try emit(arg, caller, &code) }
        code.append(.makeList(UInt16(args.count)))
        code.append(.makeList(1))
        let ref = try scopedBodyRef(lets, body: body, result: result, scope: bodyScope, loc: loc)
        noteLambda(ref, "closure call", loc, module: caller.module)
        code.append(.each(.map, ref, UInt8(caller.localCount)))
        code.append(.push(.int(0)))
        code.append(.index)
    }

    private mutating func scopedBodyRef(_ lets: [PureBinding], body: ExprAST, result: (type: LoomType, loc: Location)?, scope: Scope, loc: Location) throws -> Int32 {
        let size = Int(scope.localCount) + lets.count
        guard lets.isEmpty || size <= 64 else { throw error("closure expands too deeply", loc) }
        do {
            if lets.isEmpty {
                if let result { try requireType(body, result.type, scope: scope, loc: result.loc) }
                return try exprRef(body, scope)
            }
            var code: [Instr] = [.frame(UInt8(size))]
            try emitPureBindings(lets[...], body: body, resultType: result?.type, generics: [], scope: scope, loc: result?.loc ?? loc, code: &code)
            return internExpr(code)
        } catch let error as CompileError {
            throw Self.located(error, in: scope.module, of: modules)
        }
    }
}
