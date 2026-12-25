import Foundation

public enum ChartHeaderZoomPolicy {
    public enum HeaderRenderAction: Equatable {
        case hideAndClearDeferred
        case renderImmediate
        case scheduleDeferred
    }

    public enum TextRole: Equatable {
        case text
        case accent
    }

    public struct ZoomOutPolicy: Equatable {
        public let visible: Bool
        public let resetFrame: Bool
        public let glass: Bool
        public let textRole: TextRole
        public let cornerRadius: CGFloat
    }

    public static func headerRenderAction(header: Bool, titleLaidOut: Bool) -> HeaderRenderAction {
        guard header else { return .hideAndClearDeferred }
        return titleLaidOut ? .renderImmediate : .scheduleDeferred
    }

    public static func canRunDeferredTitle(error: String, loading: Bool) -> Bool {
        error.isEmpty && !loading
    }

    public static func zoomOutCornerRadius(buttonHeight: CGFloat) -> CGFloat {
        buttonHeight / 2
    }

    public static func zoomOut(isEffectivelyZoomed: Bool, glass: Bool, buttonHeight: CGFloat) -> ZoomOutPolicy {
        ZoomOutPolicy(visible: isEffectivelyZoomed, resetFrame: !isEffectivelyZoomed, glass: glass,
                      textRole: glass ? .text : .accent,
                      cornerRadius: zoomOutCornerRadius(buttonHeight: buttonHeight))
    }
}
