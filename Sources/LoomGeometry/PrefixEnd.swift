extension Range where Bound == Int {
    @inlinable public func prefixEnd(_ holds: (Int) -> Bool) -> Int {
        var low = lowerBound, high = upperBound
        while low < high {
            let middle = low + (high - low) / 2
            if holds(middle) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

extension Array {
    @inlinable public func prefixEnd(_ holds: (Element) -> Bool) -> Int { indices.prefixEnd { holds(self[$0]) } }
}
