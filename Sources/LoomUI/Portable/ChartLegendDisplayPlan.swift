import Foundation
import LoomCore
import LoomGeometry

enum ChartLegendResolvedInk: Equatable {
    case white(alpha: CGFloat)
    case seriesFull
    case seriesAlpha(CGFloat)
}

enum ChartLegendPoolPlan {
    static func resolvedInk(for ink: ChartLegendChip.Ink) -> ChartLegendResolvedInk {
        switch ink {
        case let .white(alpha):
            return .white(alpha: CGFloat(alpha))
        case let .series(alpha):
            return alpha == 1 ? .seriesFull : .seriesAlpha(CGFloat(alpha))
        }
    }
}
