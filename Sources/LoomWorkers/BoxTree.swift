@usableFromInline package protocol BoundingBox {
    associatedtype Point: SIMD where Point.Scalar == Float
    var lower: Point { get }
    var upper: Point { get }
    var cost: Float { get }
    init(lower: Point, upper: Point)
    func overlaps(_ box: Self) -> Bool
    func contains(_ box: Self) -> Bool
    func union(_ box: Self) -> Self
}

@usableFromInline package struct BoxTreeNode<Box: BoundingBox> {
    @usableFromInline package var box: Box
    @usableFromInline package var parent: Int32
    @usableFromInline package var child1: Int32
    @usableFromInline package var child2: Int32
    @usableFromInline package var height: Int32
    @usableFromInline package var data: Int32
    @usableFromInline package var enlarged = false

    @inlinable init(_ box: Box, parent: Int32 = -1, child1: Int32 = -1, child2: Int32 = -1, height: Int32 = 0, data: Int32 = -1) {
        self.box = box
        self.parent = parent
        self.child1 = child1
        self.child2 = child2
        self.height = height
        self.data = data
    }

    @inlinable @inline(__always) var isLeaf: Bool { child1 == -1 }
}

@usableFromInline package struct BoxTree<Box: BoundingBox> {
    @usableFromInline package var nodes = WorldBuffer<BoxTreeNode<Box>>(capacity: 64)
    @usableFromInline package var root: Int32 = -1
    @usableFromInline var freeList: Int32 = -1
    @usableFromInline var stack = WorldBuffer<Int32>(capacity: 64)
    @usableFromInline var units = WorldBuffer<Int32>(capacity: 16)
    @usableFromInline package var leafCount = 0

    @inlinable package init() {}

    @inlinable package func free() { nodes.free(); stack.free(); units.free() }

    @inlinable package var bytes: Int { nodes.bytes + stack.bytes + units.bytes }

    @inlinable mutating func allocate() -> Int32 {
        if freeList != -1 {
            let i = freeList
            freeList = nodes[i].parent
            return i
        }
        nodes.append(BoxTreeNode(Box(lower: .zero, upper: .zero)))
        return Int32(nodes.count - 1)
    }

    @inlinable mutating func release(_ i: Int32) {
        nodes[i].parent = freeList
        nodes[i].height = -1
        nodes[i].child1 = -1
        freeList = i
    }

    @inlinable package mutating func insert(_ box: Box, data: Int32) -> Int32 {
        let leaf = allocate()
        nodes[leaf] = BoxTreeNode(box, data: data)
        insertLeaf(leaf)
        leafCount += 1
        return leaf
    }

    @inlinable package mutating func remove(_ leaf: Int32) {
        removeLeaf(leaf)
        release(leaf)
        leafCount -= 1
    }

    @inlinable package mutating func move(_ leaf: Int32, _ box: Box) {
        removeLeaf(leaf)
        nodes[leaf].box = box
        insertLeaf(leaf)
    }

    @inlinable package mutating func enlarge(_ leaf: Int32, _ box: Box) {
        nodes[leaf].box = box
        var p = nodes[leaf].parent
        while p != -1 {
            let grown = !nodes[p].box.contains(box)
            if grown { nodes[p].box = nodes[p].box.union(box) } else if nodes[p].enlarged { break }
            nodes[p].enlarged = true
            p = nodes[p].parent
        }
    }

    @inlinable package mutating func rebuild() {
        guard root != -1, nodes[root].enlarged else { return }
        units.removeAll()
        stack.removeAll()
        stack.append(root)
        while stack.count > 0 {
            let i = stack[stack.count - 1]
            stack.removeLast()
            if nodes[i].isLeaf || !nodes[i].enlarged {
                units.append(i)
                continue
            }
            stack.append(nodes[i].child1)
            stack.append(nodes[i].child2)
            release(i)
        }
        root = build(0, units.count, -1)
    }

    @inlinable mutating func build(_ lo: Int, _ hi: Int, _ parent: Int32) -> Int32 {
        let u = units
        if hi - lo == 1 {
            nodes[u[lo]].parent = parent
            return u[lo]
        }
        let first = nodes[u[lo]].box.lower + nodes[u[lo]].box.upper
        var centers = Box(lower: first, upper: first)
        for k in (lo + 1)..<hi {
            let c = nodes[u[k]].box.lower + nodes[u[k]].box.upper
            centers = centers.union(Box(lower: c, upper: c))
        }
        let d = centers.upper - centers.lower
        var axis = 0
        for other in 1..<Box.Point.scalarCount where !(d[axis] >= d[other]) { axis = other }
        let split = (centers.lower[axis] + centers.upper[axis]) * 0.5
        var i = lo, j = hi - 1
        while i <= j {
            let b = nodes[u[i]].box
            if (b.lower + b.upper)[axis] < split {
                i += 1
            } else {
                let t = u[i]
                u[i] = u[j]
                u[j] = t
                j -= 1
            }
        }
        let n = hi - lo
        let least = max(1, n / 8)
        let mid = (i - lo < least || hi - i < least) ? lo + n / 2 : i
        let node = allocate()
        let c1 = build(lo, mid, node)
        let c2 = build(mid, hi, node)
        nodes[node] = BoxTreeNode(nodes[c1].box.union(nodes[c2].box), parent: parent, child1: c1, child2: c2, height: 1 + max(nodes[c1].height, nodes[c2].height))
        return node
    }

    @inlinable mutating func insertLeaf(_ leaf: Int32) {
        if root == -1 {
            root = leaf
            nodes[leaf].parent = -1
            return
        }
        let leafBox = nodes[leaf].box
        var index = root
        while !nodes[index].isLeaf {
            let c1 = nodes[index].child1, c2 = nodes[index].child2
            let area = nodes[index].box.cost
            let combined = nodes[index].box.union(leafBox).cost
            let cost = 2 * combined
            let inheritance = 2 * (combined - area)
            let u1 = leafBox.union(nodes[c1].box).cost
            let cost1 = (nodes[c1].isLeaf ? u1 : u1 - nodes[c1].box.cost) + inheritance
            let u2 = leafBox.union(nodes[c2].box).cost
            let cost2 = (nodes[c2].isLeaf ? u2 : u2 - nodes[c2].box.cost) + inheritance
            if cost < cost1 && cost < cost2 { break }
            index = cost1 < cost2 ? c1 : c2
        }
        let sibling = index
        let oldParent = nodes[sibling].parent
        let newParent = allocate()
        nodes[newParent] = BoxTreeNode(leafBox.union(nodes[sibling].box), parent: oldParent, child1: sibling, child2: leaf, height: nodes[sibling].height + 1)
        if oldParent != -1 {
            if nodes[oldParent].child1 == sibling { nodes[oldParent].child1 = newParent } else { nodes[oldParent].child2 = newParent }
        } else {
            root = newParent
        }
        nodes[sibling].parent = newParent
        nodes[leaf].parent = newParent
        index = nodes[leaf].parent
        while index != -1 {
            index = balance(index)
            let c1 = nodes[index].child1, c2 = nodes[index].child2
            nodes[index].height = 1 + max(nodes[c1].height, nodes[c2].height)
            nodes[index].box = nodes[c1].box.union(nodes[c2].box)
            index = nodes[index].parent
        }
    }

    @inlinable mutating func removeLeaf(_ leaf: Int32) {
        if leaf == root {
            root = -1
            return
        }
        let parent = nodes[leaf].parent
        let grand = nodes[parent].parent
        let sibling = nodes[parent].child1 == leaf ? nodes[parent].child2 : nodes[parent].child1
        if grand != -1 {
            if nodes[grand].child1 == parent { nodes[grand].child1 = sibling } else { nodes[grand].child2 = sibling }
            nodes[sibling].parent = grand
            release(parent)
            var index = grand
            while index != -1 {
                index = balance(index)
                let c1 = nodes[index].child1, c2 = nodes[index].child2
                nodes[index].box = nodes[c1].box.union(nodes[c2].box)
                nodes[index].height = 1 + max(nodes[c1].height, nodes[c2].height)
                index = nodes[index].parent
            }
        } else {
            root = sibling
            nodes[sibling].parent = -1
            release(parent)
        }
    }

    @inlinable mutating func replaceChild(_ parent: Int32, _ old: Int32, _ new: Int32) {
        if parent != -1 {
            if nodes[parent].child1 == old { nodes[parent].child1 = new } else { nodes[parent].child2 = new }
        } else {
            root = new
        }
    }

    @inlinable mutating func balance(_ iA: Int32) -> Int32 {
        if nodes[iA].isLeaf || nodes[iA].height < 2 { return iA }
        let iB = nodes[iA].child1, iC = nodes[iA].child2
        let bal = nodes[iC].height - nodes[iB].height
        if bal > 1 {
            let iF = nodes[iC].child1, iG = nodes[iC].child2
            nodes[iC].child1 = iA
            nodes[iC].parent = nodes[iA].parent
            nodes[iA].parent = iC
            replaceChild(nodes[iC].parent, iA, iC)
            if nodes[iF].height > nodes[iG].height {
                nodes[iC].child2 = iF
                nodes[iA].child2 = iG
                nodes[iG].parent = iA
                nodes[iA].box = nodes[iB].box.union(nodes[iG].box)
                nodes[iC].box = nodes[iA].box.union(nodes[iF].box)
                nodes[iA].height = 1 + max(nodes[iB].height, nodes[iG].height)
                nodes[iC].height = 1 + max(nodes[iA].height, nodes[iF].height)
            } else {
                nodes[iC].child2 = iG
                nodes[iA].child2 = iF
                nodes[iF].parent = iA
                nodes[iA].box = nodes[iB].box.union(nodes[iF].box)
                nodes[iC].box = nodes[iA].box.union(nodes[iG].box)
                nodes[iA].height = 1 + max(nodes[iB].height, nodes[iF].height)
                nodes[iC].height = 1 + max(nodes[iA].height, nodes[iG].height)
            }
            return iC
        }
        if bal < -1 {
            let iD = nodes[iB].child1, iE = nodes[iB].child2
            nodes[iB].child1 = iA
            nodes[iB].parent = nodes[iA].parent
            nodes[iA].parent = iB
            replaceChild(nodes[iB].parent, iA, iB)
            if nodes[iD].height > nodes[iE].height {
                nodes[iB].child2 = iD
                nodes[iA].child1 = iE
                nodes[iE].parent = iA
                nodes[iA].box = nodes[iC].box.union(nodes[iE].box)
                nodes[iB].box = nodes[iA].box.union(nodes[iD].box)
                nodes[iA].height = 1 + max(nodes[iC].height, nodes[iE].height)
                nodes[iB].height = 1 + max(nodes[iA].height, nodes[iD].height)
            } else {
                nodes[iB].child2 = iE
                nodes[iA].child1 = iD
                nodes[iD].parent = iA
                nodes[iA].box = nodes[iC].box.union(nodes[iD].box)
                nodes[iB].box = nodes[iA].box.union(nodes[iE].box)
                nodes[iA].height = 1 + max(nodes[iC].height, nodes[iD].height)
                nodes[iB].height = 1 + max(nodes[iA].height, nodes[iE].height)
            }
            return iB
        }
        return iA
    }

    @inlinable @inline(__always) func following(_ node: Int32, _ nodes: WorldBuffer<BoxTreeNode<Box>>) -> Int32 {
        var i = node, parent = nodes[node].parent
        while parent != -1 {
            let above = nodes[parent]
            if above.child2 == i { return above.child1 }
            i = parent
            parent = above.parent
        }
        return -1
    }

    @inlinable @inline(__always) package func next(_ i: inout Int32, where crosses: (Box) -> Bool) -> Int32? {
        let nodes = self.nodes
        while i != -1 {
            let node = i
            if crosses(nodes[node].box) {
                if !nodes[node].isLeaf {
                    i = nodes[node].child2
                    continue
                }
                i = following(node, nodes)
                return nodes[node].data
            }
            i = following(node, nodes)
        }
        return nil
    }

    @inlinable @inline(__always) package func visit(_ box: Box, _ body: (Int32) -> Void) {
        var i = root
        while let item = next(&i, where: { $0.overlaps(box) }) { body(item) }
    }
}
