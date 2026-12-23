import Foundation
import LoomGeometry

public struct ChartLegendChip: Equatable {
    public enum Ink: Equatable {
        case white(Double)
        case series(Double)
    }

    public struct Sheen: Equatable {
        public let frame: CGRect
        public let cornerRadius: CGFloat
    }

    public let title: String
    public let frame: CGRect
    public let cornerRadius: CGFloat
    public let isFilled: Bool
    public let borderWidth: CGFloat
    public let border: Ink
    public let text: Ink
    public let sheen: Sheen?

    public init(title: String, frame: CGRect, isOn: Bool, glass: Bool, dark: Bool) {
        self.title = isOn ? "✓ " + title : title
        self.frame = frame
        cornerRadius = glass ? frame.height * 0.5 : 6
        isFilled = isOn
        borderWidth = glass || !isOn ? 1 : 0
        if glass {
            border = isOn ? .white(dark ? 0.22 : 0.38) : .series(0.55)
        } else {
            border = .series(1)
        }
        text = isOn ? .white(1) : .series(1)
        sheen = glass && isOn ? Sheen(frame: CGRect(x: 1, y: 1, width: max(0, frame.width - 2), height: max(0, frame.height - 2)),
                                      cornerRadius: (frame.height - 2) / 2) : nil
    }

    public static func all(for series: [ChartSeries], visible: [Bool], width: CGFloat, glass: Bool, dark: Bool,
                           measureTextWidth: (String) -> CGFloat) -> [ChartLegendChip] {
        guard series.count > 1, width > 1 else { return [] }
        let frames = ChartLegendLayout.frames(width: width, titles: series.map(\.name), measureTextWidth: measureTextWidth).frames
        return series.indices.map { index in
            ChartLegendChip(title: ChartLegendLayout.fittedTitle(series[index].name, width: width, measureTextWidth: measureTextWidth),
                            frame: frames[index], isOn: index < visible.count ? visible[index] : true, glass: glass, dark: dark)
        }
    }
}
