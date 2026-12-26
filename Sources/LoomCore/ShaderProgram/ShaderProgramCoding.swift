public struct LoomShaderProgramError: Error, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

extension LoomShaderType {
    var code: Int { scalar.rawValue | size << 2 | columns << 5 | count << 8 }

    init(code: Int) throws {
        guard code >= 0, let scalar = Scalar(rawValue: code & 3) else { throw LoomShaderProgramError("bad shader type") }
        self.init(scalar, code >> 2 & 7, columns: code >> 5 & 7, count: code >> 8)
        guard isValid else { throw LoomShaderProgramError("bad shader type") }
    }
}

extension LoomShaderProgram {
    public static let version = 1

    public var value: Value {
        .record([
            "v": .int(Self.version),
            "kind": .string(kind.rawValue),
            "g": .list(globals.map { .int($0.code) }),
            "gv": .list(globalValues.map { .list($0.map(Self.encode)) }),
            "f": .list(functions.map { f in
                .record(["p": .int(f.parameters), "l": .list(f.locals.map { .int($0.code) }), "r": .int(f.returns.code), "b": .list(f.body.map(Self.encode))])
            }),
        ])
    }

    static func encode(_ e: LoomShaderExpr) -> Value {
        switch e {
        case let .float(v): .list([.int(0), .double(Double(v))])
        case let .int(v): .list([.int(1), .int(Int(v))])
        case let .uint(v): .list([.int(2), .int(Int(v))])
        case let .bool(v): .list([.int(3), .bool(v)])
        case let .local(i): .list([.int(4), .int(i)])
        case let .global(i): .list([.int(5), .int(i)])
        case let .input(i): .list([.int(6), .int(i.rawValue)])
        case let .argument(i): .list([.int(7), encode(i)])
        case let .unary(op, a): .list([.int(8), .int(op.rawValue), encode(a)])
        case let .binary(op, a, b): .list([.int(9), .int(op.rawValue), encode(a), encode(b)])
        case let .select(c, a, b): .list([.int(10), encode(c), encode(a), encode(b)])
        case let .call(f, args): .list([.int(11), .int(f)] + args.map(encode))
        case let .intrinsic(k, args): .list([.int(12), .int(k.rawValue)] + args.map(encode))
        case let .construct(t, args): .list([.int(13), .int(t.code)] + args.map(encode))
        case let .convert(s, a): .list([.int(14), .int(s.rawValue), encode(a)])
        case let .swizzle(a, c): .list([.int(15), encode(a), .list(c.map { .int($0) })])
        case let .index(a, i): .list([.int(16), encode(a), encode(i)])
        case let .sample(t, uv, lod): .list([.int(17), .int(t.rawValue), encode(uv)] + (lod.map { [encode($0)] } ?? []))
        }
    }

    static func encode(_ s: LoomShaderStmt) -> Value {
        switch s {
        case let .assign(slot, path, e):
            .list([.int(0), .int(slot), .list(path.map { step in
                switch step {
                case let .swizzle(c): .list([.int(0), .list(c.map { .int($0) })])
                case let .index(i): .list([.int(1), encode(i)])
                }
            }), encode(e)])
        case let .branch(c, a, b): .list([.int(1), encode(c), .list(a.map(encode)), .list(b.map(encode))])
        case let .loop(slot, start, count, step, body): .list([.int(2), .int(slot), .int(Int(start)), .int(count), .int(Int(step)), .list(body.map(encode))])
        case let .result(e): .list([.int(3)] + (e.map { [encode($0)] } ?? []))
        case .exit: .list([.int(4)])
        case .skip: .list([.int(5)])
        }
    }
}
