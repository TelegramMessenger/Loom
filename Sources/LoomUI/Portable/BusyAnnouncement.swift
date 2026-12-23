struct LoomBusyAnnouncement {
    enum Action: Equatable {
        case none
        case schedule(Int)
        case done
    }

    private var active = false
    private var spoken = false
    private var token = 0
    private(set) var seenGeneration = 0

    mutating func update(busy: Bool, generation: Int) -> Action {
        seenGeneration = generation
        guard busy != active else { return .none }
        active = busy
        token &+= 1
        if busy { return .schedule(token) }
        defer { spoken = false }
        return spoken ? .done : .none
    }

    mutating func beginSpeaking(_ scheduled: Int) -> Bool {
        guard token == scheduled, active else { return false }
        spoken = true
        return true
    }
}
