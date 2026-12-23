package enum LoomScrollPlane {
    case media
    case overlay
    case raised
    case above

    package enum Move: Equatable {
        case below(Int)
        case top
    }

    package static func ceiling(of plane: LoomScrollPlane, in planes: [LoomScrollPlane]) -> Int? {
        planes.firstIndex { $0 == .above || (plane == .raised && $0 == .overlay) }
    }

    package static func move(_ plane: LoomScrollPlane, in planes: [LoomScrollPlane]) -> Move? {
        guard let index = planes.firstIndex(of: plane) else { return nil }
        return move(from: index, below: ceiling(of: plane, in: planes), count: planes.count)
    }

    package static func move(from index: Int, below ceiling: Int?, count: Int) -> Move? {
        guard let ceiling else { return index == count - 1 ? nil : .top }
        return index == ceiling - 1 ? nil : .below(ceiling)
    }

    package static func restack(_ planes: [LoomScrollPlane]) -> [(from: Int, move: Move)] {
        var planes = planes
        var moves: [(from: Int, move: Move)] = []
        for plane in [LoomScrollPlane.overlay, .raised] {
            guard let index = planes.firstIndex(of: plane), let move = Self.move(plane, in: planes) else { continue }
            moves.append((index, move))
            planes.remove(at: index)
            switch move {
            case let .below(ceiling): planes.insert(plane, at: index < ceiling ? ceiling - 1 : ceiling)
            case .top: planes.append(plane)
            }
        }
        return moves
    }
}
