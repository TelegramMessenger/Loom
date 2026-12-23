#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import PlatformWindows

enum HostKeyboard {
    private static let languages = WindowsKeyboardLanguages()
    private static var installed: [WindowsKeyboardLanguages.Layout] = []
    private static var active: WindowsKeyboardLanguages.Layout?

    static func connect() -> WindowsKeyboardLanguages {
        loom_keyboard_observe { WindowsPlatform.onMain(HostKeyboard.refresh) }
        refresh()
        return languages
    }

    private static func refresh() {
        installed = []
        loom_keyboard_layouts { handle, language, isActive in
            let layout = WindowsKeyboardLanguages.Layout(handle: handle, languageTag: String(cString: language))
            if isActive { HostKeyboard.active = layout } else { HostKeyboard.installed.append(layout) }
        }
        languages.refresh(installed: installed, active: active)
    }
}
#endif
