#if os(iOS)
import LoomPlatform

extension LoomModalMorph {
    public static func controlImage(_ view: UIView) -> CGImage? {
        guard view.window != nil, view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        if view.subviews.isEmpty, let contents = view.layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            return (contents as! CGImage)
        }
        return renderImage(view, rect: displayedBounds(view), afterScreenUpdates: false)
    }

    public static func controlImage(_ view: UIView, rect: CGRect) -> CGImage? {
        guard view.window != nil, rect.width >= 1, rect.height >= 1 else {
            return nil
        }
        return renderImage(view, rect: rect, afterScreenUpdates: false)
    }

    public static func snapshotImage(_ view: UIView) -> CGImage? {
        guard view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        view.layoutIfNeeded()
        if view.window != nil, let image = renderImage(view, rect: view.bounds, afterScreenUpdates: true) {
            return image
        }
        return layerImage(view)
    }

    private static func renderImage(_ view: UIView, rect: CGRect, afterScreenUpdates: Bool) -> CGImage? {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = view.window?.screen.scale ?? format.scale
        let renderer = UIGraphicsImageRenderer(bounds: rect, format: format)
        var drawn = false
        let image = renderer.image { _ in
            drawn = view.drawHierarchy(in: view.bounds, afterScreenUpdates: afterScreenUpdates)
        }
        return drawn ? image.cgImage : nil
    }

    private static func layerImage(_ view: UIView) -> CGImage? {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = view.backingScale
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            view.layer.render(in: context.cgContext)
        }.cgImage
    }
}
#endif
