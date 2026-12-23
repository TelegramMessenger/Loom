import LoomCore

struct LoomImageHandoff<Contents> {
    private enum Place: Hashable {
        case name(String, LoomImageOptions?, LoomColorSpace?, UInt64?)
        case identity(String, UInt64?)

        init(_ key: LoomSourceImageKey, identity: String) {
            self = identity == key.name ? .name(key.name, key.options, key.space, key.tint) : .identity(identity, key.tint)
        }
    }

    private var latest: [Place: (key: LoomSourceImageKey, contents: Contents)] = [:]
    private var variants: [LoomSourceImageKey: Contents] = [:]

    var isEmpty: Bool { latest.isEmpty }

    mutating func leave(_ contents: Contents, key: LoomSourceImageKey, identity: String) {
        if let previous = latest.updateValue((key, contents), forKey: Place(key, identity: identity)), previous.key != key {
            variants[previous.key] = previous.contents
        }
    }

    func contents(for key: LoomSourceImageKey, identity: String) -> Contents? {
        guard let previous = latest[Place(key, identity: identity)] else { return nil }
        if previous.key != key, let exact = variants[key] { return exact }
        return key.hasBakedBlur && !previous.key.hasBakedBlur ? nil : previous.contents
    }

    func otherSize(of key: LoomSourceImageKey, identity: String) -> (key: LoomSourceImageKey, contents: Contents)? {
        guard variants[key] == nil, let previous = latest[Place(key, identity: identity)], key.differsOnlyInSize(from: previous.key) else { return nil }
        return previous
    }

    mutating func removeAll() {
        if !latest.isEmpty { latest.removeAll() }
        if !variants.isEmpty { variants.removeAll() }
    }
}
