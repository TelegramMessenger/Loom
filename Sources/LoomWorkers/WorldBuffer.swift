@usableFromInline package struct WorldBuffer<T> {
    @usableFromInline var base: UnsafeMutablePointer<T>
    @usableFromInline var used = 0
    @usableFromInline var capacity: Int

    @inlinable package var count: Int { used }

    @inlinable package init(capacity: Int = 16) {
        self.capacity = max(capacity, 4)
        base = UnsafeMutablePointer<T>.allocate(capacity: self.capacity)
    }

    @inlinable package func free() { base.deallocate() }

    @usableFromInline package subscript(i: Int) -> T {
        @inlinable @inline(__always) get {
            precondition(UInt(bitPattern: i) < UInt(count))
            return base[i]
        }
        @inlinable @inline(__always) nonmutating _modify {
            precondition(UInt(bitPattern: i) < UInt(count))
            yield &base[i]
        }
    }

    @usableFromInline package subscript(i: Int32) -> T {
        @inlinable @inline(__always) get { self[Int(i)] }
        @inlinable @inline(__always) nonmutating _modify { yield &self[Int(i)] }
    }

    @inlinable @inline(__always) package mutating func append(_ x: T) {
        if count == capacity { grow(capacity * 2) }
        (base + count).initialize(to: x)
        used += 1
    }

    @inlinable package mutating func reserve(_ n: Int) { if n > capacity { grow(max(n, capacity * 2)) } }

    @inlinable package mutating func resize(_ n: Int, _ fill: T) {
        reserve(n)
        if n > count { (base + count).initialize(repeating: fill, count: n - count) }
        used = n
    }

    @inlinable @inline(__always) package mutating func removeAll() { used = 0 }

    @inlinable @inline(__always) package mutating func removeLast() { used -= 1 }

    @inlinable @inline(__always) package mutating func swapRemove(_ i: Int) {
        used -= 1
        if i != count { base[i] = base[count] }
    }

    @inlinable mutating func grow(_ n: Int) {
        let p = UnsafeMutablePointer<T>.allocate(capacity: n)
        p.moveInitialize(from: base, count: count)
        base.deallocate()
        base = p
        capacity = n
    }

    @inlinable package var bytes: Int { capacity * MemoryLayout<T>.stride }
}
