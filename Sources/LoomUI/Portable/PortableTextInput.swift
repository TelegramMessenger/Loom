#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public protocol LoomNativeTextInput: LoomNativeControl {
    var onSubmit: ((String) -> Void)? { get set }
    func shake()
    func shake(silent: Bool)
}

public extension LoomNativeTextInput {
    func shake(silent: Bool) { shake() }
}

public protocol LoomSecretInput: LoomNativeTextInput, LoomSecretHolder {}

public extension LoomHost {
    func shake(beep: Bool = true) {
        hostView?.shakeSideways(turns: 8)
        if beep { LoomModalMorph.beep() }
    }
}

private extension LoomNavigation.LoomHostView {
    func shakeSideways(turns: Int) {
        guard turns > 0 else { return }
        slide(from: CGPoint(x: turns % 2 == 0 ? -3 : 3, y: 0), .named("easeInEaseOut", 0.04)) { [weak self] finished in
            if finished { self?.shakeSideways(turns: turns - 1) }
        }
    }
}

public func performSubviewRemoval(_ view: LoomHost, animated: Bool, duration: Double = 0.2, completed: ((Bool) -> Void)? = nil) {
    guard animated, let host = view.hostView else {
        if animated { completed?(true) }
        return view.removeFromSuperview()
    }
    host.fade(from: host.shownOpacity, to: 0, .named("easeOut", duration)) { [weak host] finished in
        completed?(finished)
        host?.removeFromSuperview()
    }
}

#if !(canImport(AppKit) && canImport(CoreText))
extension LoomTypesetter {
    public struct Text {
        private static let linePadding: CGFloat = 5
        private let label: LoomCoreTextBackend.Label

        public init(_ string: String, font: LoomFont? = nil, kern: CGFloat = 0) {
            label = .init(string, font: font ?? .systemFont(ofSize: 12), kern: kern == 0 ? nil : kern)
        }

        public func containerSize(width: CGFloat) -> CGSize {
            let padding = Self.linePadding * 2
            guard label.length > 0, width > padding else { return CGSize(width: padding, height: 0) }
            var options = TextSystem.AttributedParagraphOptions()
            options.rules = .textView
            let size = TextSystem.AttributedParagraph(label).shape(width: width - padding, options: options).size
            return CGSize(width: size.width + padding, height: size.height)
        }
    }
}

extension NSAttributedString {
    public func doubleClick(at index: Int) -> NSRange {
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        return LoomCoreTextBackend.wordRange(string, at: min(max(index, 0), length - 1))
    }
}
#endif
#endif
