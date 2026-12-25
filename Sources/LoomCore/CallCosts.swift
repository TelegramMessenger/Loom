struct CallCosts {
    private struct Cost {
        var least = 0
        var most = 0
        var height = 0
        var asksHost = false

        mutating func add(_ steps: Int, _ isCertain: Bool) {
            most = Swift.min(most + steps, limit)
            if isCertain { least = Swift.min(least + steps, limit) }
        }

        mutating func add(_ callee: Cost, times: Int, _ isCertain: Bool) {
            most = Swift.min(most + times * (1 + callee.most) - 1, limit)
            if isCertain { least = Swift.min(least + times * (1 + callee.least) - 1, limit) }
            height = Swift.max(height, Swift.min(1 + callee.height, VM.callDepthLimit + 1))
            asksHost = asksHost || callee.asksHost
        }
    }

    private static let limit = 1 << 20
    private static let long = 256
    private static let alwaysLong = 2048
    private static let assumedRows = 16
    private static let hostSteps = 32
    private static let builtinSteps = 8
    private static let longestText = 64

    private let exprs: [Expr]
    private var known: [Cost?]
    private var budget = 1 << 16

    static func findCostly(in exprs: [Expr], _ callers: [(index: Int, end: Int, lowest: Int)], _ edges: [(index: Int32, base: UInt8?)], shown: [Int32]) -> (costly: [(index: Int, height: Int, asksHost: Bool)], reaching: [Int]) {
        var costs = CallCosts(exprs: exprs, known: [Cost?](repeating: nil, count: exprs.count))
        guard var needed = costs.placesNeeded(edges) else { return ([], []) }
        var calls = [Range<Int>](repeating: 0..<0, count: exprs.count), start = 0
        for (caller, end, _) in callers {
            calls[caller] = start..<end
            start = end
        }
        let isShown = reached(from: shown, calls, edges)
        var costly: [(index: Int, height: Int, asksHost: Bool)] = []
        var reaches = [Bool](repeating: false, count: exprs.count)
        var equal: [Int: Int] = [:]
        for (caller, _, _) in callers where isShown[caller] && calls[caller].contains(where: { needed[Int(edges[$0].index)] > 0 }) {
            let code = exprs[caller].code
            for pc in code.indices {
                guard case let .apply(callee, _) = code[pc], needed[Int(callee)] > 0, Int(callee) != caller, let call = costs.hash(code, pc) else { continue }
                equal[call, default: 0] += 1
                guard equal[call] == needed[Int(callee)] else { continue }
                needed[Int(callee)] = 0
                let cost = costs.cost(of: callee, depth: 0)
                costly.append((Int(callee), cost.height, cost.asksHost))
                reaches[Int(callee)] = true
            }
        }
        var grows = !costly.isEmpty
        for _ in 0...VM.callDepthLimit where grows {
            grows = false
            for (caller, _, _) in callers where isShown[caller] && !reaches[caller] && calls[caller].contains(where: { reaches[Int(edges[$0].index)] }) {
                reaches[caller] = true
                grows = true
            }
        }
        return (costly, costly.isEmpty ? [] : reaches.indices.filter { reaches[$0] })
    }

    private mutating func placesNeeded(_ edges: [(index: Int32, base: UInt8?)]) -> [Int]? {
        var places = [Int](repeating: 0, count: exprs.count), isFound = false
        for edge in edges {
            guard places.indices.contains(Int(edge.index)) else { return nil }
            if edge.base == nil { places[Int(edge.index)] += 1 }
        }
        for index in places.indices where places[index] > 0 {
            var needed = 0
            if places[index] > 1 {
                let cost = cost(of: Int32(index), depth: 0), enough = cost.least >= CallCosts.alwaysLong ? 2 : 8
                if cost.most >= CallCosts.long, places[index] >= enough { needed = enough }
            }
            places[index] = needed
            if needed > 0 { isFound = true }
        }
        return isFound ? places : nil
    }

    private static func reached(from shown: [Int32], _ calls: [Range<Int>], _ edges: [(index: Int32, base: UInt8?)]) -> [Bool] {
        var isReached = [Bool](repeating: false, count: calls.count)
        var open: [Int] = []
        func reach(_ index: Int) {
            guard calls.indices.contains(index), !calls[index].isEmpty, !isReached[index] else { return }
            isReached[index] = true
            open.append(index)
        }
        for index in shown { reach(Int(index)) }
        while let caller = open.popLast() {
            for call in calls[caller] { reach(Int(edges[call].index)) }
        }
        return isReached
    }

    private mutating func hash(_ code: [Instr], _ end: Int) -> Int? {
        var hasher = Hasher()
        var start = end + 1, values = 1
        repeat {
            start -= 1
            guard start >= 0, budget > 0 else { return nil }
            budget -= 1
            switch code[start] {
            case .jump, .jumpIfFalse, .store: values += 1
            case let .shortCircuit(op, _):
                hasher.combine(op)
                values += 1
            case .frame: break
            default:
                if CallCosts.isShort(code[start]) { hasher.combine(code[start]) }
                values += code[start].popCount - 1
            }
        } while values > 0 || start > 0 && CallCosts.jumps(code[start - 1], upTo: end)
        return hasher.finalize()
    }

    private static func isShort(_ instruction: Instr) -> Bool {
        switch instruction {
        case let .push(.string(text)): return text.utf8.count <= longestText
        case .push(.list), .push(.record), .push(.spans): return false
        case let .field(site), let .localField(_, site): return site.name.utf8.count <= longestText
        default: return true
        }
    }

    private static func jumps(_ instruction: Instr, upTo end: Int) -> Bool {
        switch instruction {
        case let .jump(target), let .jumpIfFalse(target), let .shortCircuit(_, target): return Int(target) <= end
        default: return false
        }
    }

    private mutating func cost(of index: Int32, depth: Int) -> Cost {
        let i = Int(index)
        guard exprs.indices.contains(i) else { return Cost() }
        if let cost = known[i] { return cost }
        let endless = Cost(least: CallCosts.limit, most: CallCosts.limit, height: VM.callDepthLimit + 1, asksHost: true)
        guard depth <= VM.callDepthLimit else { return endless }
        known[i] = endless
        let code = exprs[i].code
        var cost = Cost(least: code.count, most: code.count), certain = 0
        for pc in code.indices {
            switch code[pc] {
            case let .apply(callee, _): cost.add(self.cost(of: callee, depth: depth + 1), times: 1, pc >= certain)
            case let .each(_, body, _): cost.add(self.cost(of: body, depth: depth + 1), times: CallCosts.assumedRows, pc >= certain)
            case .host:
                cost.add(CallCosts.hostSteps - 1, pc >= certain)
                cost.asksHost = true
            case .call: cost.add(CallCosts.builtinSteps - 1, pc >= certain)
            case let .jump(target), let .jumpIfFalse(target), let .shortCircuit(_, target):
                guard pc + 1 >= certain, Int(target) > pc + 1 else { continue }
                cost.least -= Int(target) - pc - 1
                certain = Int(target)
            default: continue
            }
        }
        known[i] = cost
        return cost
    }
}
