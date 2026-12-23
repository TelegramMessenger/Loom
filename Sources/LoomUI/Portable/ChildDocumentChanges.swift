enum LoomChildDocumentChanges {
    enum Change { case added, removed, replaced }

    static func compare<T: AnyObject>(_ old: [String: T], _ new: [String: T]) -> [String: Change] {
        var changes: [String: Change] = [:]
        for (name, previous) in old {
            guard let current = new[name] else {
                changes[name] = .removed
                continue
            }
            if previous !== current { changes[name] = .replaced }
        }
        for name in new.keys where old[name] == nil { changes[name] = .added }
        return changes
    }
}
