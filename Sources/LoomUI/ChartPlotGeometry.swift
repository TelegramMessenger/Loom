import Foundation
import LoomCore

struct ChartPortablePath: Equatable {
    enum Kind: Equatable {
        case polyline
        case outline
        case underlay
        case rectangles
        case rectangle
    }

    var kind: Kind
    var points: [CGPoint]
    var rects: [CGRect]
    var closed: Bool
    var step: Bool

    static func polyline(_ points: [CGPoint], closed: Bool) -> ChartPortablePath {
        ChartPortablePath(kind: .polyline, points: points, rects: [], closed: closed, step: false)
    }

    static func outline(step: Bool) -> ChartPortablePath {
        ChartPortablePath(kind: .outline, points: [], rects: [], closed: false, step: step)
    }

    static func underlay(_ points: [CGPoint]) -> ChartPortablePath {
        ChartPortablePath(kind: .underlay, points: points, rects: [], closed: true, step: false)
    }

    static func rectangles(_ rects: [CGRect]) -> ChartPortablePath {
        ChartPortablePath(kind: .rectangles, points: [], rects: rects, closed: true, step: false)
    }

    static func rectangle(_ rect: CGRect) -> ChartPortablePath {
        ChartPortablePath(kind: .rectangle, points: [], rects: [rect], closed: true, step: false)
    }
}

enum ChartPortablePaths: ChartPathBuilder {
    static func polyline(_ points: [CGPoint], closed: Bool) -> ChartPortablePath {
        .polyline(points, closed: closed)
    }

    static func outline(_ line: ChartPortablePath, step: Bool) -> ChartPortablePath {
        var path = ChartPortablePath.outline(step: step)
        path.points = line.points
        path.closed = line.closed
        return path
    }

    static func underlay(_ line: ChartPortablePath, end: CGPoint, start: CGPoint) -> ChartPortablePath? {
        guard line.kind == .polyline, !line.closed else { return nil }
        return .underlay(line.points + [end, start])
    }

    static func rectangles(_ rects: [CGRect]) -> ChartPortablePath {
        .rectangles(rects)
    }

    static func rectangle(_ rect: CGRect) -> ChartPortablePath {
        .rectangle(rect)
    }
}

typealias ChartPlotGeometry = ChartPlotLayout<ChartPortablePaths>
typealias ChartPlotPath = ChartSeriesPath<ChartPortablePath>

protocol ChartPreviewRasterizing: AnyObject {
    func preview(_ input: ChartPlotInput, colors: [LoomColor], space: LoomColorSpace) -> LoomPixelImage?
}

enum ChartPreviewRasterizer {
    static var shared: ChartPreviewRasterizing = ChartPortablePreviewRasterizer()
}

final class ChartPortablePreviewRasterizer: ChartPreviewRasterizing {
    func preview(_ input: ChartPlotInput, colors: [LoomColor], space: LoomColorSpace) -> LoomPixelImage? {
        let width = input.size.width * input.scale
        let height = input.size.height * input.scale
        guard width > 0, height > 0, width <= 16_384, height <= 16_384 else { return nil }
        #if os(macOS)
        return nil
        #else
        let pixelWidth = Int(ceil(width))
        let pixelHeight = Int(ceil(height))
        let bytesPerRow = pixelWidth * 4
        return LoomPixelImage(
            width: pixelWidth,
            height: pixelHeight,
            bytesPerRow: bytesPerRow,
            pixels: [UInt8](repeating: 0, count: bytesPerRow * pixelHeight)
        )
        #endif
    }
}

extension ChartPlotLayout where Builder == ChartPortablePaths {
    func preview(_ input: ChartPlotInput, colors: [LoomColor], space: LoomColorSpace) -> LoomPixelImage? {
        ChartPreviewRasterizer.shared.preview(input, colors: colors, space: space)
    }
}
