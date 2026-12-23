import AppKit
import LoomCore
import LoomUI

final class DemoToolPane: NSView {
    private let headerBar = NSView()
    private let help = NSTextField(wrappingLabelWithString: "")
    private let controls = NSStackView()
    private let separator = NSView()
    private let output = NSTextView()
    private let scroll = NSScrollView()
    private var handlers: [ObjectIdentifier: () -> Void] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        headerBar.wantsLayer = true
        separator.wantsLayer = true

        help.font = .systemFont(ofSize: 11.5)
        help.textColor = .secondaryLabelColor
        controls.spacing = 6
        controls.alignment = .centerY
        output.isEditable = false
        output.isSelectable = true
        output.isVerticallyResizable = true
        output.autoresizingMask = [.width]
        output.textContainer?.widthTracksTextView = true
        output.textContainerInset = NSSize(width: 10, height: 8)
        scroll.documentView = output
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true

        let headerStack = NSStackView(views: [help, controls])
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 6
        headerStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerStack)

        for v in [headerBar, separator, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: headerBar.topAnchor),
            headerStack.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = isDark
        headerBar.layer?.backgroundColor = EditorDesign.chromeBackground(dark: dark).cgColor
        separator.layer?.backgroundColor = EditorDesign.separator(dark: dark).cgColor
        let bg = EditorDesign.editorBackground(dark: dark)
        output.backgroundColor = bg
        output.textColor = EditorDesign.text(dark: dark)
        scroll.backgroundColor = bg
    }

    func prepare(_ tool: LoomDemoTool) {
        for view in controls.arrangedSubviews { view.removeFromSuperview() }
        handlers.removeAll()
        help.stringValue = tool.help
        text = ""
    }

    var text: String {
        get { output.string }
        set {
            guard output.string != newValue else { return }
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 2.5
            output.textStorage?.setAttributedString(NSAttributedString(string: newValue, attributes: [
                .font: (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont),
                .foregroundColor: EditorDesign.text(dark: isDark),
                .paragraphStyle: para,
            ]))
        }
    }

    func addButton(_ title: String, checked: Bool? = nil, action: @escaping () -> Void) {
        let button = checked.map { _ in NSButton(checkboxWithTitle: title, target: self, action: #selector(act(_:))) }
            ?? NSButton(title: title, target: self, action: #selector(act(_:)))
        if let checked { button.state = checked ? .on : .off }
        else { button.bezelStyle = .rounded }
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11, weight: .medium)
        controls.addArrangedSubview(button)
        handlers[ObjectIdentifier(button)] = action
    }

    @discardableResult
    func addMenu(_ titles: [String], selected: Int = 0, description: String, action: ((Int) -> Void)? = nil) -> NSPopUpButton {
        let popup = NSPopUpButton()
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 11)
        popup.addItems(withTitles: titles)
        popup.selectItem(at: selected)
        popup.setAccessibilityLabel(description)
        popup.toolTip = description
        popup.target = self
        popup.action = #selector(act(_:))
        controls.addArrangedSubview(popup)
        if let action { handlers[ObjectIdentifier(popup)] = { [weak popup] in if let popup { action(popup.indexOfSelectedItem) } } }
        return popup
    }

    func addField(_ hint: String, value: String = "") -> NSTextField {
        let input = NSTextField(string: value)
        input.placeholderString = hint
        input.toolTip = hint
        input.setAccessibilityLabel(hint)
        input.font = LoomFont.loomMonospaced(ofSize: 11, weight: .regular) as NSFont
        input.controlSize = .small
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controls.addArrangedSubview(input)
        return input
    }

    @objc private func act(_ sender: NSControl) { handlers[ObjectIdentifier(sender)]?() }
}

final class SidebarHeaderDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        if let window {
            window.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }
}

final class SidebarTableView: NSTableView {
    var onHoverRow: ((Int?) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let r = row(at: local)
        onHoverRow?(r >= 0 ? r : nil)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverRow?(nil)
    }
}

final class SidebarRowView: NSTableRowView {
    var isDark = false
    var isRowSelected = false
    var isHovered = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        selectionHighlightStyle = .none
    }

    required init?(coder: NSCoder) { fatalError() }

    override func drawBackground(in dirtyRect: NSRect) {
        guard let pill = EditorToolViewsPolicy.rowSelectionPill(bounds: bounds, selected: isRowSelected, hovered: isHovered) else { return }
        let path = NSBezierPath(
            roundedRect: pill,
            xRadius: EditorToolViewsPolicy.rowPillCornerRadius,
            yRadius: EditorToolViewsPolicy.rowPillCornerRadius
        )
        if isRowSelected {
            EditorDesign.listSelection(dark: isDark).setFill()
        } else {
            EditorDesign.listHover(dark: isDark).setFill()
        }
        path.fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {}
}

final class SidebarItemCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let inlineDetailLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let topRow = NSStackView()

    private var rawSubtitle = ""
    private var isItemSelected = false

    var isShowingSecondaryText: Bool {
        !subtitleLabel.isHidden || !inlineDetailLabel.isHidden
    }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        inlineDetailLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        inlineDetailLabel.lineBreakMode = .byTruncatingTail
        inlineDetailLabel.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        inlineDetailLabel.isHidden = true

        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6
        topRow.addArrangedSubview(titleLabel)
        topRow.addArrangedSubview(inlineDetailLabel)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.addArrangedSubview(topRow)
        textStack.addArrangedSubview(subtitleLabel)

        for v in [iconView, textStack] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 17),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),
            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, subtitle: String, icon: String, selected: Bool, hovered: Bool, dark: Bool) {
        rawSubtitle = subtitle
        titleLabel.stringValue = title
        inlineDetailLabel.stringValue = subtitle
        subtitleLabel.stringValue = subtitle
        iconView.image = EditorDesign.symbolImage(icon, pointSize: 13.5, weight: .medium)
        toolTip = subtitle.isEmpty ? nil : subtitle
        setState(selected: selected, hovered: hovered, dark: dark)
    }

    func setState(selected: Bool, hovered: Bool, dark: Bool) {
        isItemSelected = selected
        let visibility = EditorToolViewsPolicy.itemSecondaryVisibility(
            subtitle: rawSubtitle,
            selected: selected,
            hovered: hovered
        )
        subtitleLabel.isHidden = visibility.isSubtitleHidden
        inlineDetailLabel.isHidden = visibility.isInlineDetailHidden
        applyAppearance(dark: dark)
    }

    func applyAppearance(dark: Bool) {
        if isItemSelected {
            let fg = EditorDesign.listSelectionText(dark: dark)
            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = fg
            subtitleLabel.textColor = fg.withAlphaComponent(0.84)
            inlineDetailLabel.textColor = fg.withAlphaComponent(0.84)
            if #available(macOS 10.14, *) { iconView.contentTintColor = fg }
        } else {
            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            titleLabel.textColor = EditorDesign.text(dark: dark)
            subtitleLabel.textColor = EditorDesign.secondary(dark: dark)
            inlineDetailLabel.textColor = EditorDesign.muted(dark: dark)
            if #available(macOS 10.14, *) { iconView.contentTintColor = EditorDesign.accent(dark: dark) }
        }
    }
}

final class SidebarSectionHeaderCell: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private var topOffset: NSLayoutConstraint?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        titleLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        for v in [titleLabel, countLabel, chevron] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let titleY = titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2)
        topOffset = titleY
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleY,
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: countLabel.trailingAnchor, constant: 4),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 8),
            chevron.heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, count: Int, collapsed: Bool, isFirst: Bool, dark: Bool) {
        let header = EditorToolViewsPolicy.sectionHeader(
            title: title,
            count: count,
            collapsed: collapsed,
            isFirst: isFirst
        )
        topOffset?.constant = header.topOffset
        titleLabel.stringValue = header.title
        countLabel.stringValue = header.countText
        chevron.image = EditorDesign.symbolImage(header.chevronSymbol, pointSize: 8, weight: .semibold)
        applyAppearance(dark: dark)
    }

    func applyAppearance(dark: Bool) {
        let color = EditorDesign.sectionHeader(dark: dark)
        let current = titleLabel.stringValue
        if !current.isEmpty {
            LoomCoreTextBackend.Label(current, font: .systemFont(ofSize: 11, weight: .medium),
                                      color: color.cgColor, kern: 0.4).apply(to: titleLabel)
        }
        countLabel.textColor = EditorDesign.muted(dark: dark)
        if #available(macOS 10.14, *) { chevron.contentTintColor = EditorDesign.muted(dark: dark) }
    }
}
