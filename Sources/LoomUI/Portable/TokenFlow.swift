import Foundation

enum LoomTokenFlow {
    static let spacing = CGPoint(x: 5, y: 4)
    static let tokenHeight: CGFloat = 22
    static let tokenChrome: CGFloat = 34
    static let titleInset: CGFloat = 9
    static let clearInset: CGFloat = 8
    static let minimumInputWidth: CGFloat = 80
    static let minimumHeight: CGFloat = 30
    static let maximumHeight: CGFloat = 108

    static func layout<Widths: Collection>(widths: Widths, width: CGFloat, heightOnly: Bool = false)
        -> (origins: [CGPoint], end: CGPoint, contentHeight: CGFloat) where Widths.Element == CGFloat {
        var point = spacing
        var origins: [CGPoint] = []
        if !heightOnly { origins.reserveCapacity(widths.count) }
        var iterator = widths.makeIterator()
        var next = iterator.next()
        while let w = next {
            if !heightOnly { origins.append(point) }
            point.x += w + spacing.x
            next = iterator.next()
            let nextWidth = next ?? min(minimumInputWidth, width / 3)
            if width - (point.x + nextWidth + spacing.x) < spacing.x {
                point.x = spacing.x
                point.y += tokenHeight + spacing.y
                if heightOnly && point.y + tokenHeight + spacing.y >= maximumHeight { break }
            }
        }
        return (origins, point, max(point.y + tokenHeight + spacing.y, minimumHeight))
    }

    static func token(title: CGSize, clear: CGSize) -> (size: CGSize, title: CGRect, clear: CGRect) {
        let size = CGSize(width: title.width + tokenChrome, height: tokenHeight)
        return (size,
                CGRect(x: titleInset, y: ((tokenHeight - title.height) / 2).rounded() - 1, width: title.width, height: title.height),
                CGRect(x: size.width - clearInset - clear.width, y: ((tokenHeight - clear.height) / 2).rounded(), width: clear.width, height: clear.height))
    }

    static func input(at end: CGPoint, width: CGFloat) -> (editor: CGRect, placeholder: CGPoint) {
        (CGRect(x: end.x, y: end.y + 3, width: width - end.x - spacing.x, height: 16), CGPoint(x: end.x + 6, y: end.y + 3))
    }

    static func clip(of editor: CGRect, in size: CGSize) -> CGRect? {
        let visible = CGRect(origin: .zero, size: size)
        guard !visible.contains(editor), !editor.isEmpty else { return nil }
        return visible.offsetBy(dx: -editor.minX, dy: -editor.minY).intersection(CGRect(origin: .zero, size: editor.size))
    }

    static func knob(content: CGFloat, visible: CGSize, offset: CGFloat) -> CGRect? {
        guard content > visible.height else { return nil }
        let track = visible.height - 6
        let length = (track * visible.height / content).rounded()
        let progress = offset / (content - visible.height)
        return CGRect(x: visible.width - 9, y: offset + 3 + ((track - length) * progress).rounded(), width: 6, height: length)
    }
}
