#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation
import LoomRenderer
import LoomUI

final class DocumentPage: OpenedDocument {
    final class Host: LoomScreenHost {
        fileprivate(set) var shown: DocumentPage?
        private var isRemoved = false
        private var isDisplayed = false

        override var enableBack: Bool { shown?.goesBack == true }
        override var containerCornerRadius: CGFloat { 0 }
        override var backdorColor: LoomColor { shown.map { .ink($0.screen.background) } ?? .clear }
        override var defaultBarTitle: String { shown.map { $0.screen.localized($0.screen.document.title) } ?? "" }
        override var supportSwipes: Bool { shown?.goesBack == true }
        override func defaultInitializer() -> LoomPlatformView {
            let view = shown?.room ?? LoomHostView(frame: _frameRect)
            view.frame = _frameRect
            return view
        }
        override func escapeKeyAction() -> KeyHandlerResult { contentTakesEscape() || shown?.screen.endsOwnStep() == true || navigationController?.isLocked == true || close() ? .invoked : .rejected }
        private func contentTakesEscape() -> Bool {
            guard let shown, let documents = Desktop.window(of: shown.screen).documents, documents.layers.first !== shown else { return false }
            return documents.contentTakesEscape()
        }
        override func invokeNavigationBack() -> Bool {
            _ = close()
            return false
        }
        private func close() -> Bool { shown.map { Desktop.window(of: $0.screen).documents?.close($0) == true } == true }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            isDisplayed = true
        }
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            isDisplayed = false
            if isRemoved { shown = nil }
        }
        override func didRemovedFromStack() {
            shown.map { Desktop.window(of: $0.screen).documents?.removed($0) }
            isRemoved = true
            if !isDisplayed { shown = nil }
        }
        override var navigationBackTitle: String? { shown.map { $0.screen.environment.strings["VoiceOver.Common.Back"] ?? "Back" } }
    }

    let host = Host()
    let goesBack: Bool
    init(_ screen: Screen, goesBack: Bool) {
        self.goesBack = goesBack
        super.init(screen)
        host.shown = self
        host.didSetReady = true
        host.barHeight = 0
    }

    override var hasKeys: Bool { screen.meta("acceptsFocus")?.isTruthy ?? true }

    override func arrange(in size: CGSize, scale: Double, time: Double) {
        guard room.superview != nil else { return }
        document.frame = CGRect(origin: .zero, size: room.bounds.size)
        guard screen.themeIdentity != dressed else { return }
        dressed = screen.themeIdentity
        host.page?.backdrop.background = host.backdorColor
    }

    private var dressed: Int?

    override func leave(animated: Bool) { room.userInteractionEnabled = false }

    func end() { host.shown = nil }
}
#endif
