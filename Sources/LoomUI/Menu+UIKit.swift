#if os(iOS)
import LoomPlatform
import LoomCore

public final class LoomMenuPresenter {
    public static var cancelTitle = "Cancel"
    public static var emptySubmenuTitle = "No Items"

    public var name: String?
    public var onPick: (([Int]) -> Void)?
    public var onClose: (() -> Void)?
    public var onShow: (() -> Void)?
    public var shouldPick: (([Int], LoomMenuEntry) -> Bool)?
    public var rootSource: AnyObject?
    public weak var morphOwner: UIView?
    public private(set) var isClosed = false

    private var entries: [LoomMenuEntry]
    private(set) var presentation: LoomMenuPresentation?
    var makeDeferredElement: (@escaping (@escaping ([UIMenuElement]) -> Void) -> Void) -> UIMenuElement = { UIDeferredMenuElement($0) }

    public init(entries: [LoomMenuEntry]) {
        self.entries = LoomMenuEntry.purify(entries)
    }

    deinit {
        presentation?.dismiss()
    }

    public func show(event: LoomInputEvent, from view: UIView) {
        guard !entries.isEmpty, presentation == nil, view.window != nil else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        if #available(iOS 16.0, *) {
            let menu = LoomEditMenu(presenter: self)
            present(menu) { menu.show(from: view, at: point) }
        } else {
            showSheet(from: view, at: point)
        }
    }

    func showSheet(from view: UIView, at point: CGPoint) {
        let sheet = LoomMenuSheet(presenter: self)
        present(sheet) { sheet.show(entries, path: [], from: view, at: point) }
    }

    private func present(_ presentation: LoomMenuPresentation, show: () -> Void) {
        if let morphOwner { LoomModalMorphContext.registerOwner(morphOwner) }
        self.presentation = presentation
        show()
        guard self.presentation === presentation else { return }
        registerShown()
        onShow?()
    }

    public func update(source: AnyObject, entries: [LoomMenuEntry]) {
        guard !isClosed else { return }
        let entries = LoomMenuEntry.purify(entries)
        if rootSource === source {
            self.entries = entries
        } else if !LoomMenuEntry.replaceSubmenu(&self.entries, source: source, with: entries) {
            return
        }
        reloadVisibleMenu()
    }

    @discardableResult
    public func updateSubmenu(source: AnyObject, entries: [LoomMenuEntry]) -> Bool {
        guard !isClosed else { return false }
        let entries = LoomMenuEntry.purify(entries)
        guard !entries.isEmpty, LoomMenuEntry.replaceSubmenu(&self.entries, source: source, with: entries) else { return false }
        reloadVisibleMenu()
        return true
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        let presentation = self.presentation
        self.presentation = nil
        presentation?.dismiss()
        onClose?()
        releaseMorphOwner()
    }

    fileprivate func pick(_ entry: LoomMenuEntry, path: [Int]) {
        guard entry.selectable, entry.enabled else { return }
        if let shouldPick, !shouldPick(path, entry) { return }
        onPick?(path)
        closeAll()
    }

    fileprivate func menu() -> UIMenu {
        UIMenu(children: elements(entries, path: []))
    }

    private func reloadVisibleMenu() {
        if #available(iOS 16.0, *) {
            (presentation as? LoomEditMenu)?.reload()
        }
    }

    private func elements(_ entries: [LoomMenuEntry], path: [Int]) -> [UIMenuElement] {
        var sections: [[UIMenuElement]] = [[]]
        for (index, entry) in entries.enumerated() {
            if entry.separator {
                sections.append([])
            } else {
                sections[sections.count - 1].append(element(entry, path: path + [index]))
            }
        }
        guard sections.count > 1 else { return sections[0] }
        return sections.filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) }
    }

    private func element(_ entry: LoomMenuEntry, path: [Int]) -> UIMenuElement {
        if entry.selectable, entry.enabled, !entry.submenu.isEmpty {
            return UIMenu(title: entry.title, children: picking(entry, path: path) + elements(entry.submenu, path: path))
        }
        if entry.selectable, entry.enabled, let load = entry.loadSubmenu {
            let deferred = makeDeferredElement { [weak self] completion in
                load { entries in
                    completion(self?.loadedElements(entries, of: entry, path: path) ?? [])
                }
            }
            return UIMenu(title: entry.title, children: picking(entry, path: path) + [deferred])
        }
        let action = action(entry, path: path)
        if !entry.selectable || !entry.enabled { action.attributes = .disabled }
        return action
    }

    private func loadedElements(_ entries: [LoomMenuEntry], of entry: LoomMenuEntry, path: [Int]) -> [UIMenuElement] {
        let entries = LoomMenuEntry.purify(entries)
        if entries.isEmpty, !entry.picksWithSubmenu {
            return elements([LoomMenuEntry(title: Self.emptySubmenuTitle, enabled: false)], path: path)
        }
        return elements(entries, path: path)
    }

    private func picking(_ entry: LoomMenuEntry, path: [Int]) -> [UIMenuElement] {
        entry.picksWithSubmenu ? [action(entry, path: path)] : []
    }

    private func action(_ entry: LoomMenuEntry, path: [Int]) -> UIAction {
        UIAction(title: entry.title) { [weak self] _ in
            self?.pick(entry, path: path)
        }
    }
}

protocol LoomMenuPresentation: AnyObject {
    func dismiss()
}

@available(iOS 16.0, *)
private final class LoomEditMenu: NSObject, UIEditMenuInteractionDelegate, LoomMenuPresentation {
    private weak var presenter: LoomMenuPresenter?
    private var interaction: UIEditMenuInteraction?

    init(presenter: LoomMenuPresenter) {
        self.presenter = presenter
    }

    func show(from view: UIView, at point: CGPoint) {
        let interaction = UIEditMenuInteraction(delegate: self)
        view.addInteraction(interaction)
        self.interaction = interaction
        interaction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func reload() {
        interaction?.reloadVisibleMenu()
    }

    func dismiss() {
        guard let interaction else { return }
        self.interaction = nil
        interaction.dismissMenu()
        interaction.view?.removeInteraction(interaction)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        presenter?.menu()
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration, animator: UIEditMenuInteractionAnimating) {
        animator.addCompletion { [weak self] in
            self?.presenter?.close()
        }
    }
}

final class LoomMenuSheet: LoomMenuPresentation {
    private weak var presenter: LoomMenuPresenter?
    private weak var controller: UIAlertController?

    init(presenter: LoomMenuPresenter) {
        self.presenter = presenter
    }

    func show(_ entries: [LoomMenuEntry], path: [Int], picking parent: LoomMenuEntry? = nil, from view: UIView?, at point: CGPoint) {
        guard let view, let host = LoomMenuSheet.host(for: view) else {
            presenter?.close()
            return
        }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        if let parent, parent.picksWithSubmenu {
            sheet.addAction(UIAlertAction(title: parent.title, style: .default) { [weak self] _ in
                self?.pick(parent, path: path)
            })
        }
        for (index, entry) in entries.enumerated() where entry.selectable {
            let action = UIAlertAction(title: entry.title, style: .default) { [weak self, weak view] _ in
                self?.choose(entry, path: path + [index], from: view, at: point)
            }
            action.isEnabled = entry.enabled
            sheet.addAction(action)
        }
        sheet.addAction(UIAlertAction(title: LoomMenuPresenter.cancelTitle, style: .cancel) { [weak self] _ in
            self?.presenter?.close()
        })
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(origin: point, size: .zero)
        controller = sheet
        host.present(sheet, animated: true)
    }

    func dismiss() {
        controller?.dismiss(animated: true)
    }

    func choose(_ entry: LoomMenuEntry, path: [Int], from view: UIView?, at point: CGPoint) {
        if !entry.submenu.isEmpty {
            show(entry.submenu, path: path, picking: entry, from: view, at: point)
        } else if let load = entry.loadSubmenu {
            load { [weak self, weak view] entries in
                guard let self else { return }
                let entries = LoomMenuEntry.purify(entries)
                if entries.isEmpty, entry.picksWithSubmenu {
                    self.pick(entry, path: path)
                } else if entries.isEmpty {
                    self.presenter?.close()
                } else {
                    self.show(entries, path: path, picking: entry, from: view, at: point)
                }
            }
        } else {
            pick(entry, path: path)
        }
    }

    func pick(_ entry: LoomMenuEntry, path: [Int]) {
        presenter?.pick(entry, path: path)
        presenter?.close()
    }

    private static func host(for view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let current = responder, !(current is UIViewController) {
            responder = current.next
        }
        var host = (responder as? UIViewController) ?? view.window?.rootViewController
        while let presented = host?.presentedViewController {
            host = presented
        }
        return host
    }
}
#endif
