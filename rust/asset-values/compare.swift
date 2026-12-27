import Foundation

typealias Payload = LoomAssetValuePayload
let allLimits: [Payload.Limits] = [.json, .pluginMetadata, .storeRegistry, .storeBlob, .widgetState, .widgetCallback, .widgetRenderMessage,
                                    .localWidgetStorage]

func hasOneOrder(_ value: LoomAssetValue) -> Bool {
    switch value {
    case let .list(values): return values.allSatisfy(hasOneOrder)
    case let .record(values):
        let keys = values.keys.sorted()
        let isPlain = keys.allSatisfy { $0.utf8.allSatisfy { $0 < 128 } }
        return (isPlain || keys.indices.allSatisfy { i in keys[(i + 1)...].allSatisfy { keys[i] < $0 } }) && values.values.allSatisfy(hasOneOrder)
    default: return true
    }
}

func read(_ operation: UInt8, _ input: Data) throws -> LoomAssetValue {
    let limits = allLimits[Int(operation & 7)], kind = operation >> 3
    switch kind {
    case 0..<4: return try LoomAssetJSONParser.parse(input, limits: limits, requiresRecord: kind & 1 != 0, uniqueKeys: kind & 2 != 0)
    case 4..<6: return try LoomAssetLegacyStoreParser.parse(input, blob: kind == 5, limits: limits)
    default: return try Payload.decode(input, limits: limits)
    }
}

func little(_ count: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) } }

if CommandLine.arguments.count == 4 {
    let operation = UInt8(CommandLine.arguments[1])!
    let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
    for _ in 0..<Int(CommandLine.arguments[3])! {
        let start = DispatchTime.now().uptimeNanoseconds
        let isAccepted = autoreleasepool {
            guard let value = try? read(operation, input) else { return false }
            return operation >> 3 == 6 || (try? Payload.encode(value, limits: allLimits[Int(operation & 7)])) != nil
        }
        print(DispatchTime.now().uptimeNanoseconds - start, isAccepted ? 1 : 0)
    }
} else {
    let cases = FileHandle.standardInput.readDataToEndOfFile()
    var output = Data(), cursor = 0
    while cursor < cases.count {
        let operation = cases[cursor]
        let size = cases[(cursor + 1)..<(cursor + 5)].reversed().reduce(0) { $0 << 8 | Int($1) }
        let input = cases[(cursor + 5)..<(cursor + 5 + size)]
        cursor += 5 + size
        if operation >> 3 == 7 {
            let half = input.startIndex + size / 2, limits = allLimits[Int(operation & 7)]
            let isSame = try Payload.decode(input[..<half], limits: limits) == Payload.decode(input[half...], limits: limits)
            output.append(contentsOf: little(isSame ? 1 : 0))
            continue
        }
        if let value = try? read(operation, input) {
            let reply = try Payload.encode(value, limits: allLimits[Int(operation & 7)])
            output.append(contentsOf: little(UInt32(reply.count)))
            output.append(hasOneOrder(value) ? 1 : 0)
            output.append(reply)
        } else {
            output.append(contentsOf: little(.max))
        }
    }
    FileHandle.standardOutput.write(output)
}

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
