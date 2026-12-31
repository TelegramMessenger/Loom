#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices

public protocol HostWebPane: PlatformHost {
    var page: HostWebPage? { get set }
    var isDark: Bool { get }
    func pageTookFocus()
    func pageGaveFocus(back: Bool)
    func pageWasPressed(_ button: UInt32, at point: CGPoint)
    func pageOffersKey(_ name: String, modifiers: UInt32) -> Bool
}

public final class HostWebViews: PlatformWebViews {
    public static var makePane: () -> HostWebPane? = { nil }
    fileprivate static var pages: [UInt32: HostWebPage] = [:]
    private static var lastID: UInt32 = 0
    private static let observes: Void = loom_web_observe({ id, navigation, kind, flags, url in
        HostWebViews.pages[id]?.decide(navigation, kind: kind, flags: flags, String(cString: url)) ?? false
    }, { id, key, modifiers in
        HostWebViews.pages[id]?.pane?.pageOffersKey(String(cString: key), modifiers: modifiers) ?? false
    }, { id, kind, number, value, first, second in
        HostWebViews.pages[id]?.receive(kind, number, value, String(cString: first), String(cString: second))
    })
    private let folder: URL

    public init(folder: URL) { self.folder = folder }

    public func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
        _ = Self.observes
        guard !setup.isLockedDown else { return HostWebPage(0, handler: handler, loaders: setup.loaders, pane: nil) }
        Self.lastID &+= 1
        let id = Self.lastID
        let page = HostWebPage(id, handler: handler, loaders: setup.loaders, pane: Self.makePane())
        Self.pages[id] = page
        let profile: String?
        if case let .profile(id) = setup.store { profile = id.uuidString.lowercased() } else { profile = nil }
        let isPrivate = setup.store == .ephemeral
        let schemes = setup.loaders.keys.map { $0.lowercased() }.sorted()
        guard loom_web_open(id, path(schemes), profile ?? "", schemes.joined(separator: " "), isPrivate, setup.isInspectable, setup.isTransparent) else {
            Self.pages[id] = nil
            return page
        }
        for script in setup.scripts { loom_web_add_script(id, script.source) }
        return page
    }

    public func canLoad(scheme: String) -> Bool { DesktopWebView.canLoad(scheme: scheme) }

    static var lastPage: HostWebPage? { pages[lastID] }
    public static var isAvailable: Bool { loom_web_available() }

    private func path(_ schemes: [String]) -> String {
        folder.appendingPathComponent((["pages"] + schemes).joined(separator: "-")).path.replacingOccurrences(of: "/", with: "\\")
    }

    public func clearCache() {
        if FileManager.default.fileExists(atPath: path([])) { loom_web_clear_cache(path([])) }
    }
}

private final class HostWebLoad: PlatformWebLoad {}

public final class HostWebPage: PlatformWebView {
    private enum Event: UInt32 {
        case committed, completed, download, address, title, history, message, window, dialog, permission, resource, answer, closed, crashed, focused, left, pressed, decide
    }

    private struct Place: Equatable {
        let window: UInt32
        let area: CGRect
        let clip: CGRect
        let width: CGFloat
        let covers: [CGRect]
        let isReachable: Bool
        let isDark: Bool
        var scale: CGFloat { width > 0 ? area.width / width : 1 }
    }

    let id: UInt32
    fileprivate private(set) var pane: HostWebPane?
    private var handler: ((PlatformWebEvent) -> Void)?
    private let loaders: [String: PlatformWebViewSetup.Loader]
    private var resourceObservations: [UInt64: PlatformObservation] = [:]
    private final class HistoryItem: PlatformWebHistoryItem {
        let url: URL
        init(_ url: URL) { self.url = url }
    }
    private var historyItems: [HistoryItem] = []
    private var historyIndex: Int = -1
    private var calls: [UInt64: (String?) -> Void] = [:]
    private var lastCall: UInt64 = 0
    private var place: Place? {
        didSet {
            guard place != oldValue else { return }
            WindowsPlatform.onMain { [weak self] in
                guard let self, HostWebViews.pages[id] === self, shown != place else { return }
                settle(in: place.map { loom_window_handle($0.window) } ?? 0)
            }
        }
    }
    private var shown: Place?
    private(set) var hasFocus = false
    private var focusStep: Int32?
    private var isMovingFocus = false
    public private(set) var url: URL?

    fileprivate init(_ id: UInt32, handler: @escaping (PlatformWebEvent) -> Void, loaders: [String: PlatformWebViewSetup.Loader], pane: HostWebPane?) {
        (self.id, self.handler, self.loaders, self.pane) = (id, handler, loaders, pane)
        pane?.page = self
    }

    public func show(in window: UInt32, area: CGRect, clip: CGRect, under covers: [CGRect] = [], isReachable: Bool = true) {
        place = Place(window: window, area: area, clip: clip, width: pane?.bounds.width ?? 0, covers: covers, isReachable: isReachable, isDark: pane?.isDark ?? false)
    }
    public func hide() { place = nil }

    public func focus(step: Int32 = 0) { moveFocus(step) }
    public func unfocus() { moveFocus(nil) }

    private func moveFocus(_ step: Int32?) {
        focusStep = step
        guard !isMovingFocus else { return }
        isMovingFocus = true
        WindowsPlatform.onMain { [weak self] in
            guard let self else { return }
            isMovingFocus = false
            guard HostWebViews.pages[id] === self else { return }
            if let focusStep { loom_web_focus(id, focusStep) } else { loom_web_unfocus(id) }
        }
    }

    public func sizeChanged() { handler?(.resized) }
    public func windowChanged() { handler?(.window(pane?.hostWindow)) }

    private func press(_ button: UInt32, at point: CGPoint) {
        guard let shown else { return }
        let place = CGPoint(x: (shown.clip.minX - shown.area.minX + point.x) / shown.scale, y: (shown.clip.minY - shown.area.minY + point.y) / shown.scale)
        WindowsPlatform.onMain { [weak self] in self?.pane?.pageWasPressed(button, at: place) }
    }

    func settle(in window: UInt64) {
        shown = place
        guard let place, window != 0 else { return loom_web_hide(id) }
        loom_web_place_under(id, window, LoomWebArea(place.area), LoomWebArea(place.clip), Double(place.scale), place.covers.map(LoomWebArea.init), place.covers.count, place.isReachable, place.isDark)
    }

    fileprivate func decide(_ navigation: UInt64, kind: Int32, flags: UInt32, _ url: String) -> Bool {
        let kinds: [WindowsWebNavigation.Kind] = [.newDocument, .reload, .history]
        let request = WindowsWebNavigation(id: navigation, url: url, kind: kinds.indices.contains(Int(kind)) ? kinds[Int(kind)] : .newDocument,
                                           isUserInitiated: flags & 1 != 0, isRedirect: flags & 2 != 0, hasBody: flags & 4 != 0, isFrame: flags & 8 != 0)
        handler?(.decide(request) { [weak self] allowed in
            guard let self, HostWebViews.pages[id] === self else { return }
            loom_web_answer(id, navigation, allowed ? 1 : 0)
        })
        return false
    }

    fileprivate func receive(_ kind: UInt32, _ number: UInt64, _ value: Int32, _ first: String, _ second: String) {
        guard let event = Event(rawValue: kind) else { return }
        let id = id
        switch event {
        case .decide:
            let kinds: [WindowsWebNavigation.Kind] = [.newDocument, .reload, .history]
            let kind = Int(second).flatMap { kinds.indices.contains($0) ? kinds[$0] : nil } ?? .newDocument
            let navigation = WindowsWebNavigation(id: number, url: first, kind: kind, isUserInitiated: value & 1 != 0, isRedirect: value & 2 != 0, hasBody: value & 4 != 0, isFrame: value & 8 != 0)
            handler?(.decide(navigation) { [weak self] allowed in
                guard let self, HostWebViews.pages[id] === self else { return }
                loom_web_answer(id, number, allowed ? 1 : 0)
            })
        case .committed: handler?(.committed(number))
        case .completed: handler?(.completed(number, status: value < 0 ? nil : value))
        case .download: handler?(.download(nil))
        case .address:
            if let url = URL(string: first) {
                if historyIndex < 0 || historyItems[historyIndex].url != url {
                    historyItems = Array(historyItems.prefix(historyIndex + 1))
                    historyItems.append(HistoryItem(url))
                    historyIndex = historyItems.count - 1
                }
                self.url = url
            }
            handler?(.address(first))
        case .title: handler?(.title(first))
        case .history: handler?(.history(canGoBack: value != 0))
        case .message: handler?(.message(first, source: second, isMainFrame: value != 0))
        case .window: handler?(.newWindow(first, isUserInitiated: value != 0))
        case .answer: calls.removeValue(forKey: number)?(value != 0 ? first : nil)
        case .closed: handler?(.closed)
        case .crashed:
            failPendingCalls()
            WindowsPlatform.onMain { [weak self] in self?.handler?(.crashed) }
        case .focused:
            hasFocus = value != 0
            if hasFocus { pane?.pageTookFocus() }
        case .left: pane?.pageGaveFocus(back: value != 0)
        case .pressed: press(UInt32(value), at: CGPoint(x: Int(Int32(truncatingIfNeeded: number >> 32)), y: Int(Int32(truncatingIfNeeded: number))))
        case .dialog:
            let kinds: [WindowsWebDialog] = [.alert, .confirm, .prompt, .leave]
            guard kinds.indices.contains(Int(value)) else { return loom_web_answer(id, number, 0) }
            handler?(.confirm(first, PlatformReply(fallback: false) { loom_web_answer(id, number, $0) }))
        case .permission:
            handler?(.capture(value == 1 ? .microphone : value == 2 ? .camera : .other, PlatformReply(fallback: .ask) { loom_web_answer(id, number, $0 == .allow ? 1 : $0 == .deny ? 0 : -1) }))
        case .resource:
            guard let url = URL(string: first), let scheme = url.scheme?.lowercased(), let loader = loaders[scheme] else {
                return loom_web_answer(id, number, 0)
            }
            let observation = loader(url, PlatformReply(fallback: .failure(PlatformWebLoadError.hostNotFound)) { [weak self] result in
                guard let self, HostWebViews.pages[id] === self else { return }
                self.resourceObservations.removeValue(forKey: number)
                guard case let .success(response) = result else { return loom_web_answer(id, number, 0) }
                let headers = response.headers.map { "\(HostWebPage.line($0)):\(HostWebPage.line($1))" }.joined(separator: "\n")
                let body = [UInt8](response.body)
                loom_web_respond_bytes(id, number, Int32(clamping: response.status), headers, body.isEmpty ? [0] : body, body.count)
            })
            if let observation { resourceObservations[number] = observation }
        }
    }

    private static func line(_ text: String) -> String { String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 32 })) }

    public var host: PlatformHost? { pane }
    public var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) {
        guard historyItems.indices.contains(historyIndex) else { return ([], []) }
        return (Array(historyItems[..<historyIndex]), Array(historyItems.dropFirst(historyIndex + 1)))
    }
    public var canFind: Bool { id != 0 && handler != nil }

    @discardableResult
    public func load(_ request: PlatformWebRequest) -> PlatformWebLoad? {
        guard id != 0, handler != nil else { return nil }
        let load = HostWebLoad()
        url = request.url
        loom_web_navigate(id, request.url.absoluteString)
        return load
    }

    public func loadFile(_ url: URL) { _ = load(PlatformWebRequest(url)) }
    public func reload() { loom_web_reload(id) }
    public func stopLoading() { loom_web_stop(id) }
    public func goBack() { history.back.last.map(go) }
    public func goForward() { history.forward.first.map(go) }
    public func go(to item: PlatformWebHistoryItem) {
        guard let item = item as? HistoryItem else { return }
        loom_web_navigate(id, item.url.absoluteString)
    }
    public func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard id != 0, handler != nil, !text.isEmpty,
              let encoded = try? JSONSerialization.data(withJSONObject: ["text": text, "backwards": backwards]),
              let values = String(data: encoded, encoding: .utf8) else { return completion(false) }
        let script = "window.find(\(values).text, false, \(values).backwards, true)"
        guard let expression = try? JSONSerialization.data(withJSONObject: ["expression": script]),
              let parameters = String(data: expression, encoding: .utf8) else { return completion(false) }
        call("Runtime.evaluate", parameters) { value in
            completion(value == "true" || value?.contains("\"value\":true") == true)
        }
    }
    public func run(_ script: String, completion: ((Any?) -> Void)?) { call("Runtime.evaluate", "{\"expression\":\(String(reflecting: script))}") { completion?($0.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) } }
    public func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
        guard let parameters = try? JSONSerialization.data(withJSONObject: arguments), let string = String(data: parameters, encoding: .utf8) else { return completion(.failure(PlatformWebScriptError("Invalid arguments"))) }
        call(function, string) { value in completion(.success(value)) }
    }
    public func setBackground(_ color: PlatformColor) {
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        let parts = color.components.count < 4 ? Array(repeating: color.components.first ?? 0, count: 3) : color.components
        loom_web_set_background(id, byte(parts[0]), byte(parts[1]), byte(parts[2]))
    }

    fileprivate func navigate(to url: String) { loom_web_navigate(id, url) }

    private func failPendingCalls() {
        let pending = calls.values
        calls = [:]
        for completion in pending { completion(nil) }
    }

    fileprivate func call(_ method: String, _ parameters: String, _ completion: @escaping (String?) -> Void) {
        guard HostWebViews.pages[id] === self else { return completion(nil) }
        lastCall += 1
        calls[lastCall] = completion
        loom_web_call(id, lastCall, method, parameters)
    }

    public func close() {
        guard HostWebViews.pages[id] === self else { return }
        HostWebViews.pages[id] = nil
        loom_web_close(id)
        resourceObservations.values.forEach { $0.cancel() }
        resourceObservations.removeAll()
        handler = nil
        url = nil
        pane?.page = nil
        pane?.removeFromSuperview()
        failPendingCalls()
    }
}

private extension LoomWebArea {
    init(_ rect: CGRect) {
        let left = Int32(rect.minX.rounded()), top = Int32(rect.minY.rounded())
        self.init(x: left, y: top, width: Int32(rect.maxX.rounded()) - left, height: Int32(rect.maxY.rounded()) - top)
    }
}
#endif
