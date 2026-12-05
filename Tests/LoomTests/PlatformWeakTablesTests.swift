import Foundation
import LoomCore
import XCTest

final class PlatformWeakTablesTests: XCTestCase {
    private final class Item {
        let id: Int
        init(_ id: Int) { self.id = id }
    }

    func testHashTableForgetsAnObjectOnceItIsReleased() {
        let table = LoomHashTable<Item>.weakObjects()
        let kept = Item(1)
        do {
            let released = Item(2)
            table.add(kept)
            table.add(released)
            XCTAssertEqual(table.count, 2)
            XCTAssertTrue(table.contains(released))
        }
        XCTAssertEqual(table.count, 1)
        XCTAssertEqual(table.allObjects.map(\.id), [1])
        XCTAssertTrue(table.anyObject === kept)
    }

    func testHashTableAddsOnceAndRemoves() {
        let table = LoomHashTable<Item>.weakObjects()
        let a = Item(1), b = Item(2)
        table.add(a)
        table.add(a)
        table.add(b)
        table.add(nil)
        XCTAssertEqual(table.count, 2)
        table.remove(a)
        table.remove(nil)
        XCTAssertFalse(table.contains(a))
        XCTAssertFalse(table.contains(nil))
        XCTAssertEqual(table.allObjects.map(\.id), [2])
        table.removeAllObjects()
        XCTAssertEqual(table.count, 0)
        XCTAssertNil(table.anyObject)
    }

    func testHashTableDoesNotMistakeANewObjectForAReleasedOne() {
        let table = LoomHashTable<Item>.weakObjects()
        for i in 0..<1_000 {
            let item = Item(i)
            table.add(item)
            XCTAssertTrue(table.contains(item))
        }
        XCTAssertEqual(table.count, 0)
        for i in 0..<100 {
            XCTAssertFalse(table.contains(Item(i)))
        }
    }

    func testHashTableDropsReleasedEntriesWhileAdding() {
        let table = LoomHashTable<Item>.weakObjects()
        let kept = (0..<10).map(Item.init)
        for item in kept { table.add(item) }
        for i in 0..<10_000 { table.add(Item(100 + i)) }
        XCTAssertEqual(Set(table.allObjects.map(\.id)), Set(0..<10))
    }

    func testWeakToStrongMapKeepsTheValueAsLongAsTheKey() {
        let table = LoomMapTable<Item, Item>.weakToStrongObjects()
        weak var value: Item?
        do {
            let key = Item(1)
            do {
                let v = Item(10)
                value = v
                table.setObject(v, forKey: key)
            }
            XCTAssertNotNil(value)
            XCTAssertEqual(table.object(forKey: key)?.id, 10)
            XCTAssertEqual(table.count, 1)
        }
        XCTAssertEqual(table.count, 0)
        XCTAssertNil(value)
    }

    func testWeakToWeakMapForgetsAnEntryWhenEitherSideIsReleased() {
        let table = LoomMapTable<Item, Item>.weakToWeakObjects()
        let key = Item(1), otherValue = Item(20)
        do {
            let value = Item(10)
            table.setObject(value, forKey: key)
            XCTAssertEqual(table.object(forKey: key)?.id, 10)
        }
        XCTAssertNil(table.object(forKey: key))
        XCTAssertEqual(table.count, 0)
        do {
            let otherKey = Item(2)
            table.setObject(otherValue, forKey: otherKey)
            XCTAssertEqual(table.count, 1)
        }
        XCTAssertEqual(table.count, 0)
    }

    func testMapSetsReplacesAndRemoves() {
        let table = LoomMapTable<Item, Item>.weakToStrongObjects()
        let a = Item(1), b = Item(2)
        table.setObject(Item(10), forKey: a)
        table.setObject(Item(11), forKey: a)
        table.setObject(Item(20), forKey: b)
        XCTAssertEqual(table.object(forKey: a)?.id, 11)
        XCTAssertEqual(Set(table.keyEnumerator().allObjects.compactMap { ($0 as? Item)?.id }), [1, 2])
        table.setObject(nil, forKey: a)
        XCTAssertNil(table.object(forKey: a))
        table.removeObject(forKey: b)
        XCTAssertNil(table.object(forKey: b))
        XCTAssertNil(table.object(forKey: nil))
        table.setObject(Item(30), forKey: b)
        table.removeAllObjects()
        XCTAssertEqual(table.count, 0)
        XCTAssertTrue(table.keyEnumerator().allObjects.isEmpty)
    }

    func testPlatformTablesAreWeak() {
        let set = PlatformHashTable<Item>.weakObjects()
        let map = PlatformMapTable<Item, Item>.weakToStrongObjects()
        let key = Item(1)
        autoreleasepool {
            let item = Item(2)
            set.add(item)
            map.setObject(Item(2), forKey: key)
            XCTAssertTrue(set.contains(item))
        }
        XCTAssertTrue(set.allObjects.isEmpty)
        XCTAssertEqual(map.object(forKey: key)?.id, 2)
    }
}
