import Foundation

struct PreviewStageLayout: Equatable {
    let stage: CGRect
    let header: CGRect
    let body: CGRect
    let bodyBounds: CGRect
    let preview: CGRect
    let corner: CGFloat
    let bodyCorner: CGFloat

    init(bounds: CGSize, preset: LoomPreviewDevicePreset, previewWidth: CGFloat?, zoom: CGFloat) {
        let style = preset.frameStyle
        let headerHeight: CGFloat = style == .floatingPanel || style == .sidePanel ? 28 : 0
        let padding: CGFloat = style == .none ? 0 : 18
        let availableWidth = max(120, bounds.width - padding * 2)
        let availableHeight = max(120, bounds.height - padding * 2)

        let width: CGFloat
        let height: CGFloat
        if let previewWidth, style == .sheet {
            width = min(previewWidth, availableWidth / zoom)
            height = max(120, availableHeight / zoom)
        } else if let size = preset.size {
            width = size.width
            height = size.height > 0 ? size.height : max(120, availableHeight / zoom)
        } else {
            width = max(120, bounds.width / zoom)
            height = max(120, bounds.height / zoom)
        }

        let scaledWidth = (width * zoom).rounded()
        let scaledHeight = ((height + headerHeight) * zoom).rounded()
        let scaledHeader = (headerHeight * zoom).rounded()
        let scaledBody = (height * zoom).rounded()
        let x = max(padding, ((bounds.width - scaledWidth) / 2).rounded(.down))
        let y = style == .none ? 0 : max(padding, ((bounds.height - scaledHeight) / 2).rounded(.down))
        stage = CGRect(x: x, y: y, width: scaledWidth, height: scaledHeight)
        header = CGRect(x: 0, y: 0, width: scaledWidth, height: scaledHeader)
        body = CGRect(x: 0, y: scaledHeader, width: scaledWidth, height: scaledBody)
        bodyBounds = CGRect(x: 0, y: 0, width: scaledWidth / zoom, height: scaledBody / zoom)
        preview = CGRect(x: 0, y: 0, width: width, height: height)
        corner = Self.corner(style)
        bodyCorner = headerHeight == 0 ? corner / zoom : 0
    }

    private static func corner(_ style: LoomPreviewFrameStyle) -> CGFloat {
        switch style {
        case .none: return 0
        case .sheet, .sidePanel: return 10
        case .floatingPanel: return 14
        case .widget: return 18
        }
    }

    static func zoom(_ value: CGFloat) -> CGFloat {
        min(2, max(0.5, value))
    }

    static func preset(forWidth width: CGFloat?, current: LoomPreviewDevicePreset) -> LoomPreviewDevicePreset? {
        guard let width else { return current.frameStyle == .sheet ? .fit : nil }
        let presets: [LoomPreviewDevicePreset] = [.compact320, .sheet380, .panel480, .wide640]
        return presets.first { abs(width - ($0.size?.width ?? 0)) < 1 } ?? .sheet380
    }

    static func inspectorLabel(size: CGSize, target: CGRect, in bounds: CGSize) -> CGRect {
        let width = min(bounds.width - 16, size.width)
        let height: CGFloat = 20
        let x = max(8, min(bounds.width - width - 8, target.minX))
        let above = target.minY - height - 6
        let y = above >= 8 ? above : min(bounds.height - height - 8, target.maxY + 6)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height)
    }

    static func performanceLabel(width: CGFloat, in bounds: CGSize) -> CGRect {
        let width = min(bounds.width - 16, width + 16)
        return CGRect(x: max(8, bounds.width - width - 10), y: 8, width: width, height: 22)
    }
}
