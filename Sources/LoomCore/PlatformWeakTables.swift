#if canImport(ObjectiveC)
import Foundation

public typealias PlatformHashTable<ObjectType: AnyObject> = NSHashTable<ObjectType>
public typealias PlatformMapTable<KeyType: AnyObject, ObjectType: AnyObject> = NSMapTable<KeyType, ObjectType>
#else
public typealias PlatformHashTable<ObjectType: AnyObject> = LoomHashTable<ObjectType>
public typealias PlatformMapTable<KeyType: AnyObject, ObjectType: AnyObject> = LoomMapTable<KeyType, ObjectType>
#endif

public struct LoomTableEnumerator {
    public let allObjects: [Any]
}

public final class LoomHashTable<ObjectType: AnyObject> {
    private struct Entry {
        weak var object: ObjectType?
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var pruneAt = 16

    public init() {}

    public static func weakObjects() -> LoomHashTable<ObjectType> { LoomHashTable() }

    public var count: Int {
        prune()
        return entries.count
    }

    public var allObjects: [ObjectType] {
        var objects: [ObjectType] = []
        objects.reserveCapacity(entries.count)
        for entry in entries.values {
            if let object = entry.object { objects.append(object) }
        }
        return objects
    }

    public var anyObject: ObjectType? {
        for entry in entries.values {
            if let object = entry.object { return object }
        }
        return nil
    }

    public func contains(_ anObject: ObjectType?) -> Bool {
        guard let anObject else { return false }
        return entries[ObjectIdentifier(anObject)]?.object === anObject
    }

    public func add(_ object: ObjectType?) {
        guard let object else { return }
        entries[ObjectIdentifier(object)] = Entry(object: object)
        if entries.count >= pruneAt {
            prune()
            pruneAt = max(16, entries.count * 2)
        }
    }

    public func remove(_ object: ObjectType?) {
        guard let object else { return }
        entries[ObjectIdentifier(object)] = nil
    }

    public func removeAllObjects() {
        entries.removeAll()
    }

    private func prune() {
        guard entries.contains(where: { $0.value.object == nil }) else { return }
        entries = entries.filter { $0.value.object != nil }
    }
}

public final class LoomMapTable<KeyType: AnyObject, ObjectType: AnyObject> {
    private struct Entry {
        weak var key: KeyType?
        var strongObject: ObjectType?
        weak var weakObject: ObjectType?

        var object: ObjectType? { strongObject ?? weakObject }
    }

    private let holdsObjectsWeakly: Bool
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var pruneAt = 16

    private init(holdsObjectsWeakly: Bool) {
        self.holdsObjectsWeakly = holdsObjectsWeakly
    }

    public static func weakToWeakObjects() -> LoomMapTable<KeyType, ObjectType> { LoomMapTable(holdsObjectsWeakly: true) }

    public static func weakToStrongObjects() -> LoomMapTable<KeyType, ObjectType> { LoomMapTable(holdsObjectsWeakly: false) }

    public var count: Int {
        prune()
        return entries.count
    }

    public func object(forKey aKey: KeyType?) -> ObjectType? {
        guard let aKey, let entry = entries[ObjectIdentifier(aKey)], entry.key === aKey else { return nil }
        return entry.object
    }

    public func setObject(_ anObject: ObjectType?, forKey aKey: KeyType?) {
        guard let aKey else { return }
        guard let anObject else {
            removeObject(forKey: aKey)
            return
        }
        entries[ObjectIdentifier(aKey)] = holdsObjectsWeakly
            ? Entry(key: aKey, strongObject: nil, weakObject: anObject)
            : Entry(key: aKey, strongObject: anObject, weakObject: nil)
        if entries.count >= pruneAt {
            prune()
            pruneAt = max(16, entries.count * 2)
        }
    }

    public func removeObject(forKey aKey: KeyType?) {
        guard let aKey else { return }
        entries[ObjectIdentifier(aKey)] = nil
    }

    public func removeAllObjects() {
        entries.removeAll()
    }

    public func keyEnumerator() -> LoomTableEnumerator {
        var keys: [Any] = []
        keys.reserveCapacity(entries.count)
        for entry in entries.values {
            if let key = entry.key, entry.object != nil { keys.append(key) }
        }
        return LoomTableEnumerator(allObjects: keys)
    }

    private func prune() {
        guard entries.contains(where: { $0.value.key == nil || $0.value.object == nil }) else { return }
        entries = entries.filter { $0.value.key != nil && $0.value.object != nil }
    }
}
