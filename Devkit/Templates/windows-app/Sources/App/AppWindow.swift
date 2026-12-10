import Foundation
import LoomCompiler
import LoomUI
import LoomUICore
import LoomUIWindows

final class AppWindow: LoomHostWindow {
    private let view: LoomView

    init(thread: LoomCompositionThread) throws {
        guard let file = Bundle.module.url(forResource: "app", withExtension: "loom") else { throw CocoaError(.fileNoSuchFile) }
        let document = try LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), trust: .app)
        let size = CGSize(width: 560, height: 640)
        view = LoomView(document: document, frame: CGRect(origin: .zero, size: size), trust: .app)
        try super.init(title: "App", size: size, thread: thread)
        contentMinSize = CGSize(width: 360, height: 320)
        setFrameAutosaveName("main")
        if try setBackdrop(.mica) { view.backgroundToken = "clear" }
        contentView = view
        try followSystemTheme()
        NotificationCenter.default.addObserver(forName: Self.systemThemeDidChangeNotification, object: self, queue: nil) { [weak self] _ in
            try? self?.followSystemTheme()
        }
        view.updateNow()
    }

    private func followSystemTheme() throws {
        let theme: LoomTheme = Self.isSystemDark ? .dark : .light
        view.theme = theme
        try setBackground(theme.color(nil, default: "background"), dark: theme.isDark)
    }
}
