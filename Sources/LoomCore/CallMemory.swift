final class CallMemory {
    private struct Call {
        var function: Int32 = -1
        var depth: Int32 = 0
        var steps = 0
        var values: [Value] = []
        var result = Value.null
    }

    private struct Function {
        let index: Int32
        let reads: [Int]
        var tries = CallMemory.firstTries
        var pause = 0
        var nextPause = CallMemory.shortestPause
    }

    private static let places = 128
    private static let mostFunctions = 64
    private static let firstTries = 16
    private static let triesAfterPause = 4
    private static let triesForHit = 4
    private static let mostTries = 64
    private static let shortestPause = 16
    private static let longestPause = 1024
    private static let shortCall = 16
    private static let shallowCount = 8

    private unowned let runtime: LoomRuntime
    private var calls: [Call] = []
    private var used: [Int] = []
    private var functions: [Function] = []
    private var remembers = false
    private(set) var stepsInCalls = 0

    init(_ runtime: LoomRuntime) { self.runtime = runtime }

    func open(remembers: Bool) {
        self.remembers = remembers
        stepsInCalls = 0
    }

    func seeks(_ index: Int32) -> Bool {
        guard remembers else { return false }
        guard let function = functions.firstIndex(where: { $0.index == index }), functions[function].pause > 0 else { return true }
        functions[function].pause -= 1
        return false
    }

    func value(_ index: Int32, depth actual: Int, height: Int, _ given: ContiguousArray<Value>, _ slots: [Value], _ program: [Expr], _ steps: inout Int, compile: Bool, seeks: Bool, _ evaluate: (inout Int) -> Value) -> Value {
        let nearLimit = VM.reachesDepthLimit(actual, height)
        let depth = nearLimit ? actual : 0
        let function = seeks ? place(of: index, slots, program) : nil
        if let function, let known = find(function, depth, given, slots) {
            steps += known.steps
            stepsInCalls += known.steps
            return known.result
        }
        let before = steps, outer = stepsInCalls
        stepsInCalls = 0
        let result: Value
        if !nearLimit, let compiled = runtime.callKernel(Int(index), ValueBuffer(given), &steps, compile: compile) {
            result = compiled
        } else {
            result = evaluate(&steps)
            runtime.noteCall(Int(index), steps - before - stepsInCalls)
        }
        stepsInCalls = outer + steps - before
        if let function, steps <= VM.stepLimit, steps - before > CallMemory.shortCall { keep(function, depth, given, slots, result, steps - before) }
        return result
    }

    func clear() {
        guard !used.isEmpty else { return }
        for place in used { calls[place] = Call() }
        used.removeAll(keepingCapacity: true)
    }

    private func place(of index: Int32, _ slots: [Value], _ program: [Expr]) -> Int? {
        if let place = functions.firstIndex(where: { $0.index == index }) { return place }
        guard functions.count < CallMemory.mostFunctions else { return nil }
        functions.append(Function(index: index, reads: program[Int(index)].deps.slots.filter(slots.indices.contains)))
        return functions.count - 1
    }

    private func find(_ function: Int, _ depth: Int, _ given: ContiguousArray<Value>, _ slots: [Value]) -> (result: Value, steps: Int)? {
        let place = CallMemory.place(functions[function].index, given)
        guard place < calls.count, matches(calls[place], function, depth, given, slots) else {
            miss(function)
            return nil
        }
        functions[function].tries = Swift.min(functions[function].tries + CallMemory.triesForHit, CallMemory.mostTries)
        functions[function].nextPause = CallMemory.shortestPause
        return (calls[place].result, calls[place].steps)
    }

    private func miss(_ function: Int) {
        functions[function].tries -= 1
        guard functions[function].tries == 0 else { return }
        functions[function].tries = CallMemory.triesAfterPause
        functions[function].pause = functions[function].nextPause
        functions[function].nextPause = Swift.min(2 * functions[function].nextPause, CallMemory.longestPause)
    }

    private func matches(_ call: Call, _ function: Int, _ depth: Int, _ given: ContiguousArray<Value>, _ slots: [Value]) -> Bool {
        let reads = functions[function].reads
        guard call.function == functions[function].index, call.depth == Int32(depth), call.values.count == given.count + reads.count else { return false }
        for i in given.indices where !CallMemory.same(call.values[i], given[i]) { return false }
        for i in reads.indices where !CallMemory.identical(call.values[given.count + i], slots[reads[i]]) { return false }
        return true
    }

    private func keep(_ function: Int, _ depth: Int, _ given: ContiguousArray<Value>, _ slots: [Value], _ result: Value, _ steps: Int) {
        if calls.isEmpty { calls = [Call](repeating: Call(), count: CallMemory.places) }
        let index = functions[function].index, reads = functions[function].reads
        let place = CallMemory.place(index, given)
        var values: [Value] = []
        values.reserveCapacity(given.count + reads.count)
        values.append(contentsOf: given)
        for slot in reads { values.append(slots[slot]) }
        if calls[place].function < 0 { used.append(place) }
        calls[place] = Call(function: index, depth: Int32(depth), steps: steps, values: values, result: result)
    }

    private static func place(_ index: Int32, _ given: ContiguousArray<Value>) -> Int {
        var hash = Int(index)
        for value in given {
            hash = hash &* 31
            switch value {
            case let .record(record): hash = hash &+ record.values.count &+ mark(record.values.first) &+ mark(record.values.last)
            case let .list(items): hash = hash &+ items.count &+ mark(items.first)
            default: hash = hash &+ mark(value)
            }
        }
        return (hash ^ hash >> 7 ^ hash >> 21) & (places - 1)
    }

    private static func mark(_ value: Value?) -> Int {
        switch value {
        case let .int(number)?: return number &* 13
        case let .double(number)?: return Int(truncatingIfNeeded: number.bitPattern >> 40)
        case let .bool(flag)?: return flag ? 5 : 7
        case let .string(text)?: return text.utf8.count &+ Int(text.utf8.last ?? 0) &* 3
        case let .record(record)?: return record.values.count
        case let .list(items)?: return items.count
        default: return 1
        }
    }

    private static func identical(_ a: Value, _ b: Value) -> Bool {
        if case let .string(x) = a, case let .string(y) = b { return LoomText.identical(x, y) }
        return LazyEdit.identical(a, b)
    }

    private static func same(_ a: Value, _ b: Value) -> Bool {
        if identical(a, b) { return true }
        switch (a, b) {
        case let (.record(x), .record(y)):
            return x.shape === y.shape && x.values.count <= shallowCount && zip(x.values, y.values).allSatisfy(identical)
        case let (.list(x), .list(y)):
            return x.count == y.count && x.count <= shallowCount && zip(x, y).allSatisfy(identical)
        default:
            return false
        }
    }
}
