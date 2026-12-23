import AppKit
import LoomUI
import LoomCompiler
import LoomCore

enum DocBadgePalette {
    static func color(for kind: LoomCompletionItem.Kind) -> NSColor {
        switch kind {
        case .view: return .systemTeal
        case .component: return .systemPurple
        case .modifier: return .systemBlue
        case .token: return .systemOrange
        case .state: return .systemGreen
        case .keyword: return .systemPink
        case .function: return .loomIndigo
        case .string: return .systemRed
        case .value: return .systemBrown
        case .pure: return .loomIndigo
        case .action: return .systemOrange
        case .source: return .systemTeal
        case .async: return .systemPurple
        case .library: return NSColor(srgbRed: 0.22, green: 0.50, blue: 0.85, alpha: 1)
        case .timer: return .systemPink
        case .type: return NSColor(srgbRed: 0.14, green: 0.62, blue: 0.72, alpha: 1)
        case .field: return .systemGreen
        case .enumCase: return .systemBrown
        }
    }

    static func color(for kind: LoomDocEntry.Kind) -> NSColor {
        switch kind {
        case .pure: return .loomIndigo
        case .action: return .systemOrange
        case .source: return .systemTeal
        case .async: return .systemPurple
        case .view: return .systemTeal
        case .component: return .systemPurple
        case .modifier: return .systemBlue
        case .stdlib: return .loomIndigo
        case .timer: return .systemPink
        case .library: return NSColor(srgbRed: 0.22, green: 0.50, blue: 0.85, alpha: 1)
        case .state: return .systemGreen
        case .field: return .systemGreen
        case .enumCase: return .systemBrown
        case .type: return NSColor(srgbRed: 0.14, green: 0.62, blue: 0.72, alpha: 1)
        case .keyword: return .systemPink
        case .token: return .systemOrange
        case .string: return .systemRed
        case .value: return .systemBrown
        }
    }

    static func trustColor(access: LoomAccess?, permission: String?) -> NSColor {
        if let permission, !permission.isEmpty {
            return .systemBlue
        }
        switch access {
        case .app: return .systemRed
        case .user: return .systemOrange
        case .public: return .systemGreen
        case nil: return .secondaryLabelColor
        }
    }
}

final class PillBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        label.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byClipping
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String, color: NSColor, subtle: Bool = false, onSelection: Bool = false) {
        label.stringValue = text
        if onSelection {
            label.textColor = .white
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        } else if subtle {
            label.textColor = color
            layer?.backgroundColor = color.withAlphaComponent(0.18).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = color.withAlphaComponent(0.40).cgColor
        } else {
            label.textColor = .white
            layer?.backgroundColor = color.withAlphaComponent(0.92).cgColor
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
        invalidateIntrinsicContentSize()
    }
}

final class FlippedStackHost: NSView {
    override var isFlipped: Bool { true }
}

enum DocPreviewAttachment {
    case color(NSColor, title: String, detail: String)
    case image(NSImage, title: String)
}

final class DocDetailView: NSView {
    private let scroll = NSScrollView()
    private let documentHost = FlippedStackHost()
    private let stack = NSStackView()
    private let previewCard = NSView()
    private let previewSwatch = NSView()
    private let previewImageView = NSImageView()
    private let previewTitle = NSTextField(labelWithString: "")
    private let previewSubtitle = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let kindBadge = PillBadgeView()
    private let trustBadge = PillBadgeView()
    private let categoryLabel = NSTextField(labelWithString: "")
    private let signatureCard = NSView()
    private let signatureLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let paramsHeader = NSTextField(labelWithString: "Parameters")
    private let paramsLabel = NSTextField(wrappingLabelWithString: "")
    private let returnsHeader = NSTextField(labelWithString: "Returns")
    private let returnsLabel = NSTextField(wrappingLabelWithString: "")
    private let exampleHeader = NSTextField(labelWithString: "Example")
    private let exampleCard = NSView()
    private let exampleLabel = NSTextField(wrappingLabelWithString: "")
    private let snippetHeader = NSTextField(labelWithString: "Definition")
    private let snippetCard = NSView()
    private let snippetLabel = NSTextField(wrappingLabelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "Select an item to inspect its documentation.")
    private(set) var entry: LoomDocEntry?

    var footerHint: String? {
        didSet {
            footerLabel.stringValue = footerHint ?? ""
            footerLabel.isHidden = (footerHint ?? "").isEmpty || entry == nil
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func styleCard(_ view: NSView, label: NSTextField) {
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        view.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.6).cgColor
        label.font = (LoomFont.loomMonospaced(ofSize: 11, weight: .regular) as NSFont)
        label.textColor = .labelColor
        label.isSelectable = true
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])
    }

    private func styleSectionHeader(_ label: NSTextField) {
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
    }

    private func build() {
        titleLabel.font = (LoomFont.loomMonospaced(ofSize: 12.5, weight: .semibold) as NSFont)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle

        categoryLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        categoryLabel.textColor = .tertiaryLabelColor
        categoryLabel.lineBreakMode = .byTruncatingTail

        titleLabel.usesSingleLineMode = true
        titleLabel.maximumNumberOfLines = 1
        let badgeRow = NSStackView(views: [kindBadge, trustBadge, categoryLabel])
        badgeRow.orientation = .horizontal
        badgeRow.alignment = .centerY
        badgeRow.spacing = 6
        kindBadge.heightAnchor.constraint(equalToConstant: 16).isActive = true
        trustBadge.heightAnchor.constraint(equalToConstant: 16).isActive = true

        styleCard(signatureCard, label: signatureLabel)
        signatureLabel.font = (LoomFont.loomMonospaced(ofSize: 11, weight: .medium) as NSFont)

        bodyLabel.font = NSFont.systemFont(ofSize: 11.5)
        bodyLabel.textColor = .labelColor
        bodyLabel.isSelectable = true
        bodyLabel.maximumNumberOfLines = 0

        styleSectionHeader(paramsHeader)
        paramsLabel.font = NSFont.systemFont(ofSize: 11)
        paramsLabel.textColor = .labelColor
        paramsLabel.isSelectable = true
        paramsLabel.maximumNumberOfLines = 0

        styleSectionHeader(returnsHeader)
        returnsLabel.font = NSFont.systemFont(ofSize: 11)
        returnsLabel.textColor = .labelColor
        returnsLabel.isSelectable = true
        returnsLabel.maximumNumberOfLines = 0

        styleSectionHeader(exampleHeader)
        styleCard(exampleCard, label: exampleLabel)

        styleSectionHeader(snippetHeader)
        styleCard(snippetCard, label: snippetLabel)
        snippetLabel.font = (LoomFont.loomMonospaced(ofSize: 10.5, weight: .regular) as NSFont)

        footerLabel.font = NSFont.systemFont(ofSize: 10)
        footerLabel.textColor = .tertiaryLabelColor
        footerLabel.isHidden = true

        previewCard.wantsLayer = true
        previewCard.layer?.cornerRadius = 8
        previewCard.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        previewCard.layer?.borderWidth = 0.5
        previewCard.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.6).cgColor
        previewSwatch.wantsLayer = true
        previewSwatch.layer?.cornerRadius = 6
        previewSwatch.layer?.borderWidth = 0.75
        previewSwatch.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewTitle.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .semibold) as NSFont)
        previewTitle.textColor = .labelColor
        previewSubtitle.font = (LoomFont.loomMonospaced(ofSize: 10.5, weight: .regular) as NSFont)
        previewSubtitle.textColor = .secondaryLabelColor
        for v in [previewSwatch, previewImageView, previewTitle, previewSubtitle] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            previewCard.addSubview(v)
        }
        NSLayoutConstraint.activate([
            previewSwatch.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 8),
            previewSwatch.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
            previewSwatch.widthAnchor.constraint(equalToConstant: 28),
            previewSwatch.heightAnchor.constraint(equalToConstant: 28),
            previewImageView.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 8),
            previewImageView.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
            previewImageView.widthAnchor.constraint(equalToConstant: 28),
            previewImageView.heightAnchor.constraint(equalToConstant: 28),
            previewTitle.leadingAnchor.constraint(equalTo: previewSwatch.trailingAnchor, constant: 10),
            previewTitle.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -8),
            previewTitle.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 6),
            previewSubtitle.leadingAnchor.constraint(equalTo: previewTitle.leadingAnchor),
            previewSubtitle.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -8),
            previewSubtitle.topAnchor.constraint(equalTo: previewTitle.bottomAnchor, constant: 2),
            previewSubtitle.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -6),
            previewCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 42),
        ])
        previewCard.isHidden = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        for v in [titleLabel, badgeRow, previewCard, signatureCard, bodyLabel, paramsHeader, paramsLabel, returnsHeader, returnsLabel, exampleHeader, exampleCard, snippetHeader, snippetCard, footerLabel] as [NSView] {
            stack.addArrangedSubview(v)
        }
        for fullWidth in [titleLabel, previewCard, signatureCard, bodyLabel, paramsLabel, returnsLabel, exampleCard, snippetCard] as [NSView] {
            let c = fullWidth.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24)
            c.priority = .defaultHigh
            c.isActive = true
        }

        stack.translatesAutoresizingMaskIntoConstraints = false
        documentHost.addSubview(stack)
        documentHost.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: documentHost.topAnchor),
            stack.leadingAnchor.constraint(equalTo: documentHost.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentHost.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: documentHost.bottomAnchor),
        ])

        scroll.documentView = documentHost
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        emptyLabel.font = NSFont.systemFont(ofSize: 11.5)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            documentHost.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
        ])

        display(nil)
    }

    func display(_ doc: LoomDocEntry?, preview: DocPreviewAttachment? = nil) {
        entry = doc
        guard let doc else {
            scroll.isHidden = true
            emptyLabel.isHidden = false
            previewCard.isHidden = true
            return
        }
        scroll.isHidden = false
        emptyLabel.isHidden = true

        switch preview {
        case let .color(color, title, detail):
            previewCard.isHidden = false
            previewSwatch.isHidden = false
            previewImageView.isHidden = true
            previewSwatch.layer?.backgroundColor = color.cgColor
            previewTitle.stringValue = title
            previewSubtitle.stringValue = detail
        case let .image(image, title):
            previewCard.isHidden = false
            previewSwatch.isHidden = true
            previewImageView.isHidden = false
            previewImageView.image = image
            previewTitle.stringValue = title
            previewSubtitle.stringValue = String(format: "%.0f × %.0f pt", image.size.width, image.size.height)
        case nil:
            previewCard.isHidden = true
        }

        titleLabel.stringValue = doc.qualifiedName
        kindBadge.configure(text: doc.kind.badgeText, color: DocBadgePalette.color(for: doc.kind))
        if let trust = doc.trustDisplay {
            trustBadge.configure(text: trust, color: DocBadgePalette.trustColor(access: doc.access, permission: doc.permission), subtle: true)
            trustBadge.isHidden = false
        } else {
            trustBadge.isHidden = true
        }
        categoryLabel.stringValue = doc.category
        signatureLabel.stringValue = doc.signature
        bodyLabel.stringValue = doc.detail.isEmpty ? doc.summary : doc.detail
        bodyLabel.isHidden = bodyLabel.stringValue.isEmpty

        if doc.parameters.isEmpty {
            paramsHeader.isHidden = true
            paramsLabel.isHidden = true
        } else {
            paramsHeader.isHidden = false
            paramsLabel.isHidden = false
            let text = NSMutableAttributedString()
            let mono = (LoomFont.loomMonospaced(ofSize: 11, weight: .medium) as NSFont)
            let regular = NSFont.systemFont(ofSize: 11)
            for (idx, param) in doc.parameters.enumerated() {
                if idx > 0 { text.append(NSAttributedString(run: "\n", font: regular)) }
                text.append(NSAttributedString(run: "• ", font: regular, color: .tertiaryLabelColor))
                text.append(NSAttributedString(run: param.displayLabel, font: mono, color: .labelColor))
                if let ps = param.summary, !ps.isEmpty {
                    text.append(NSAttributedString(run: " — \(ps)", font: regular, color: .secondaryLabelColor))
                }
            }
            LoomCoreTextBackend.Label(input: text).apply(to: paramsLabel)
        }

        if doc.returnType != nil || doc.returnShape != nil {
            returnsHeader.isHidden = false
            returnsLabel.isHidden = false
            let text = NSMutableAttributedString()
            let mono = (LoomFont.loomMonospaced(ofSize: 11, weight: .medium) as NSFont)
            let regular = NSFont.systemFont(ofSize: 11)
            if let ret = doc.returnType, !ret.isEmpty {
                text.append(NSAttributedString(run: ret, font: mono, color: .labelColor))
            }
            if let shape = doc.returnShape, !shape.isEmpty {
                if text.length > 0 { text.append(NSAttributedString(run: "\n", font: regular)) }
                text.append(NSAttributedString(run: shape, font: regular, color: .secondaryLabelColor))
            }
            LoomCoreTextBackend.Label(input: text).apply(to: returnsLabel)
        } else {
            returnsHeader.isHidden = true
            returnsLabel.isHidden = true
        }

        if let example = doc.example, !example.isEmpty {
            exampleHeader.isHidden = false
            exampleCard.isHidden = false
            exampleLabel.stringValue = example
        } else {
            exampleHeader.isHidden = true
            exampleCard.isHidden = true
        }

        if case let .prelude(_, _, snippet)? = doc.sourceLocation, !snippet.isEmpty {
            snippetHeader.isHidden = false
            snippetCard.isHidden = false
            snippetLabel.stringValue = snippet
        } else {
            snippetHeader.isHidden = true
            snippetCard.isHidden = true
        }

        footerLabel.isHidden = (footerHint ?? "").isEmpty
        scroll.documentView?.scroll(.zero)
        needsLayout = true
    }

    func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        frame = NSRect(x: 0, y: 0, width: width, height: 800)
        layoutSubtreeIfNeeded()
        return max(96, stack.fittingSize.height + 4)
    }

    var renderedText: String {
        entry?.formattedDocumentation ?? ""
    }
}

final class DocPopover {
    static let width: CGFloat = 400
    static let maxHeight: CGFloat = 340

    private let panel: NSPanel
    private let detailView = DocDetailView()
    private(set) var currentDoc: LoomDocEntry?
    private(set) var anchorRange = NSRange(location: 0, length: 0)

    var isVisible: Bool { panel.isVisible }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: DocPopover.width, height: 220), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 9
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.loomSeparator.cgColor
        detailView.footerHint = "⌘-click or ⌥-click to jump to declaration / docs"
        detailView.autoresizingMask = [.width, .height]
        effect.addSubview(detailView)
        panel.contentView = effect
    }

    func show(_ doc: LoomDocEntry, range: NSRange, anchor: NSRect, parent: NSWindow, preview: DocPreviewAttachment? = nil) {
        currentDoc = doc
        anchorRange = range
        detailView.display(doc, preview: preview)
        let height = min(DocPopover.maxHeight, detailView.fittingHeight(forWidth: DocPopover.width))
        var origin = NSPoint(x: anchor.minX, y: anchor.maxY + 6)
        let boundsFrame = parent.screen?.visibleFrame ?? parent.frame.insetBy(dx: -12, dy: -12)
        if origin.y + height > boundsFrame.maxY {
            origin.y = anchor.minY - height - 6
        }
        origin.y = max(boundsFrame.minY, min(origin.y, boundsFrame.maxY - height))
        origin.x = min(max(boundsFrame.minX, origin.x), boundsFrame.maxX - DocPopover.width)
        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: DocPopover.width, height: height)), display: true)
        detailView.frame = panel.contentView!.bounds
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && parent.canBecomeKey && !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFront(nil)
        }
    }

    func hide() {
        currentDoc = nil
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func contains(screenPoint: NSPoint) -> Bool {
        panel.isVisible && panel.frame.insetBy(dx: -8, dy: -8).contains(screenPoint)
    }
}

final class SignatureHelpPopover {
    static let maxWidth: CGFloat = 560

    private let panel: NSPanel
    private let signatureField = NSTextField(wrappingLabelWithString: "")
    private let summaryField = NSTextField(wrappingLabelWithString: "")
    private let stack = NSStackView()
    private(set) var currentHelp: LoomSignatureHelp?

    var isVisible: Bool { panel.isVisible }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 48), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 7
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.loomSeparator.cgColor

        signatureField.maximumNumberOfLines = 2
        summaryField.font = NSFont.systemFont(ofSize: 10.5)
        summaryField.textColor = .secondaryLabelColor
        summaryField.maximumNumberOfLines = 2

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.addArrangedSubview(signatureField)
        stack.addArrangedSubview(summaryField)
        stack.autoresizingMask = [.width, .height]
        effect.addSubview(stack)
        panel.contentView = effect
    }

    static func signatureLabel(_ help: LoomSignatureHelp, fontSize: CGFloat = 11.5) -> LoomCoreTextBackend.Label {
        let regular = (LoomFont.loomMonospaced(ofSize: fontSize, weight: .regular) as NSFont)
        let bold = (LoomFont.loomMonospaced(ofSize: fontSize, weight: .bold) as NSFont)
        let text = NSMutableAttributedString()
        guard !help.parameters.isEmpty else {
            text.append(NSAttributedString(run: help.signature, font: regular, color: .labelColor))
            return LoomCoreTextBackend.Label(input: text)
        }
        text.append(NSAttributedString(run: help.name + "(", font: regular, color: .secondaryLabelColor))
        for (idx, param) in help.parameters.enumerated() {
            if idx > 0 {
                text.append(NSAttributedString(run: ", ", font: regular, color: .tertiaryLabelColor))
            }
            let active = idx == help.activeParameter
            text.append(NSAttributedString(run: param.displayLabel, font: active ? bold : regular,
                               color: active ? .loomAccent : .labelColor, underline: active))
        }
        text.append(NSAttributedString(run: ")", font: regular, color: .secondaryLabelColor))
        if let ret = help.doc?.returnType, !ret.isEmpty {
            text.append(NSAttributedString(run: " -> \(ret)", font: regular, color: .tertiaryLabelColor))
        }
        return LoomCoreTextBackend.Label(input: text)
    }

    func show(_ help: LoomSignatureHelp, anchor: NSRect, parent: NSWindow) {
        currentHelp = help
        Self.signatureLabel(help).apply(to: signatureField)
        let activeParamDoc: String? = (help.activeParameter >= 0 && help.activeParameter < help.parameters.count) ? help.parameters[help.activeParameter].summary : nil
        let sub = activeParamDoc ?? help.summary
        summaryField.stringValue = sub
        summaryField.isHidden = sub.isEmpty

        let sigWidth = min(SignatureHelpPopover.maxWidth - 20, max(220, signatureField.attributedStringValue.size().width + 16))
        let width = min(SignatureHelpPopover.maxWidth, max(sigWidth + 20, 280))
        signatureField.preferredMaxLayoutWidth = width - 20
        summaryField.preferredMaxLayoutWidth = width - 20
        stack.frame = NSRect(x: 0, y: 0, width: width, height: 120)
        stack.layoutSubtreeIfNeeded()
        let height = max(30, min(92, stack.fittingSize.height))

        var origin = NSPoint(x: anchor.minX, y: anchor.maxY + 4)
        let boundsFrame = parent.screen?.visibleFrame ?? parent.frame.insetBy(dx: -12, dy: -12)
        if origin.y + height > boundsFrame.maxY {
            origin.y = anchor.minY - height - 4
        }
        origin.y = max(boundsFrame.minY, min(origin.y, boundsFrame.maxY - height))
        origin.x = min(max(boundsFrame.minX, origin.x), boundsFrame.maxX - width)
        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        stack.frame = panel.contentView!.bounds
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        currentHelp = nil
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

extension NSAttributedString {
    convenience init(run text: String, font: NSFont, color: NSColor = .labelColor, underline: Bool = false) {
        var attributes: [Key: Any] = [.font: font, .foregroundColor: color]
        if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        self.init(string: text, attributes: attributes)
    }
}

final class LibraryBrowserView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private typealias Row = LibraryBrowserState.Row

    var onInsert: ((LoomDocEntry, String?) -> Void)?
    var onClose: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "Library Browser")
    private let countLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton(title: "×", target: nil, action: nil)
    private let searchField = NSSearchField()
    private let filterControl = NSSegmentedControl()
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let detailView = DocDetailView()
    private let insertButton = NSButton(title: "Insert", target: nil, action: nil)
    private let detailPane = NSView()
    private let split = NSSplitView()

    private var model = LibraryBrowserState()
    private var rows: [Row] { model.rows }
    private var didPlaceSplit = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = EditorDesign.sidebarBackground(dark: isDark).cgColor
    }

    private func build() {
        wantsLayer = true
        applyAppearance()

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        closeButton.target = self
        closeButton.action = #selector(closePressed)
        closeButton.toolTip = "Hide Library Browser"

        let headerBar = NSStackView(views: [titleLabel, countLabel, NSView(), closeButton])
        headerBar.orientation = .horizontal
        headerBar.alignment = .centerY
        headerBar.spacing = 6
        headerBar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 4, right: 8)

        searchField.placeholderString = "Search functions, prelude, stdlib, views, modifiers…"
        searchField.controlSize = .small
        searchField.delegate = self

        filterControl.segmentCount = LibraryBrowserState.filterTabs.count
        for (i, tab) in LibraryBrowserState.filterTabs.enumerated() {
            filterControl.setLabel(tab.0, forSegment: i)
        }
        filterControl.selectedSegment = 0
        filterControl.controlSize = .small
        filterControl.segmentDistribution = .fillProportionally
        filterControl.target = self
        filterControl.action = #selector(filterChanged)

        let col = NSTableColumn(identifier: .init("entry"))
        col.width = 330
        table.addTableColumn(col)
        table.headerView = nil
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        if #available(macOS 11.0, *) { table.style = .plain }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(insertPressed)

        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.drawsBackground = false
        tableScroll.borderType = .noBorder

        insertButton.bezelStyle = .rounded
        insertButton.controlSize = .small
        insertButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        insertButton.target = self
        insertButton.action = #selector(insertPressed)
        insertButton.isEnabled = false

        let detailFooter = NSStackView(views: [NSView(), insertButton])
        detailFooter.orientation = .horizontal
        detailFooter.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let detailSep = NSBox()
        detailSep.boxType = .separator

        for v in [detailView, detailSep, detailFooter] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            detailPane.addSubview(v)
        }
        NSLayoutConstraint.activate([
            detailView.topAnchor.constraint(equalTo: detailPane.topAnchor),
            detailView.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailView.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailView.bottomAnchor.constraint(equalTo: detailSep.topAnchor),
            detailSep.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailSep.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailSep.bottomAnchor.constraint(equalTo: detailFooter.topAnchor),
            detailFooter.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailFooter.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailFooter.bottomAnchor.constraint(equalTo: detailPane.bottomAnchor),
            detailFooter.heightAnchor.constraint(equalToConstant: 34),
        ])

        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(tableScroll)
        split.addArrangedSubview(detailPane)

        let topSep = NSBox()
        topSep.boxType = .separator

        for v in [headerBar, searchField, filterControl, topSep, split] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 30),
            searchField.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 2),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            searchField.heightAnchor.constraint(equalToConstant: 22),
            filterControl.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            filterControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            filterControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            filterControl.heightAnchor.constraint(equalToConstant: 22),
            topSep.topAnchor.constraint(equalTo: filterControl.bottomAnchor, constant: 6),
            topSep.leadingAnchor.constraint(equalTo: leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: leadingAnchor),
            split.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.bottomAnchor.constraint(equalTo: bottomAnchor),
            tableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            detailPane.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        ])
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
    }

    override func layout() {
        super.layout()
        if !didPlaceSplit && split.bounds.height > 320 {
            didPlaceSplit = true
            split.setPosition((split.bounds.height * 0.50).rounded(), ofDividerAt: 0)
        }
    }

    func update(source: String, data: LoomCompletionData, deferred: Bool = false) {
        model.source = source
        model.data = data
        cancelSourceReload()
        if deferred {
            let work = DispatchWorkItem { [weak self] in self?.reload() }
            pendingSourceReload = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        } else {
            reload()
        }
    }

    private var pendingSourceReload: DispatchWorkItem?

    func cancelSourceReload() {
        pendingSourceReload?.cancel()
        pendingSourceReload = nil
    }

    private func refreshPendingSource() {
        if pendingSourceReload != nil { reload() }
    }

    func setQuery(_ value: String) {
        model.query = value
        searchField.stringValue = value
        reload()
    }

    func setFilter(_ value: LoomBrowserFilter) {
        model.filter = value
        if let idx = LibraryBrowserState.filterTabs.firstIndex(where: { $0.1 == value }) {
            filterControl.selectedSegment = idx
        }
        reload()
    }

    @discardableResult
    func selectEntry(named name: String, kind: LoomDocEntry.Kind? = nil) -> Bool {
        refreshPendingSource()
        if let row = model.findRow(named: name, kind: kind) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
            refreshSelection()
            return true
        }
        if !model.query.isEmpty || model.filter != .all {
            model.query = ""
            searchField.stringValue = ""
            model.filter = .all
            filterControl.selectedSegment = 0
            reload()
            if let row = model.findRow(named: name, kind: kind) {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                table.scrollRowToVisible(row)
                refreshSelection()
                return true
            }
        }
        return false
    }

    var visibleEntryNames: [String] {
        refreshPendingSource()
        return model.visibleEntryNames
    }

    var selectedEntry: LoomDocEntry? {
        refreshPendingSource()
        return activeEntry
    }

    private var activeEntry: LoomDocEntry? {
        model.selection(at: table.selectedRow)?.entry
    }

    @discardableResult
    func insertSelected() -> Bool {
        guard let requested = activeEntry else { return false }
        refreshPendingSource()
        guard let selected = model.insertion(requested: requested, selectedRow: table.selectedRow) else { return false }
        onInsert?(selected.entry, selected.missingImport)
        return true
    }

    private func reload(searchChanged: Bool = false) {
        let sourcePending = pendingSourceReload != nil
        cancelSourceReload()
        let previousEntry = activeEntry
        let result = model.reload(searchChanged: searchChanged, sourcePending: sourcePending, previousEntry: previousEntry)
        if result.rowsChanged {
            countLabel.stringValue = "\(result.total) items"
            table.reloadData()
        }
        if let idx = result.selectedRow {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        }
        refreshSelection()
    }

    private func refreshSelection() {
        guard let selected = model.selection(at: table.selectedRow) else {
            detailView.display(nil)
            insertButton.isEnabled = false
            insertButton.title = "Insert"
            return
        }
        detailView.display(selected.entry)
        insertButton.isEnabled = true
        if let libName = selected.missingImport {
            insertButton.title = "Insert + import \(libName)"
        } else {
            insertButton.title = "Insert"
        }
    }

    @objc private func filterChanged() {
        let idx = filterControl.selectedSegment
        guard idx >= 0 && idx < LibraryBrowserState.filterTabs.count else { return }
        model.filter = LibraryBrowserState.filterTabs[idx].1
        reload()
    }

    @objc private func insertPressed() {
        _ = insertSelected()
    }

    @objc private func closePressed() {
        onClose?()
    }

    func controlTextDidChange(_ obj: Notification) {
        model.query = searchField.stringValue
        reload(searchChanged: true)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 24 }
        return 36
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case let .header(title, count, imported, libName):
            let id = NSUserInterfaceItemIdentifier("browser.header")
            let view = (tableView.makeView(withIdentifier: id, owner: nil) as? BrowserHeaderCell) ?? BrowserHeaderCell(identifier: id)
            view.configure(title: title, count: count, imported: imported, isLibrary: libName != nil)
            return view
        case let .entry(entry, _, _):
            let id = NSUserInterfaceItemIdentifier("browser.entry")
            let view = (tableView.makeView(withIdentifier: id, owner: nil) as? BrowserEntryCell) ?? BrowserEntryCell(identifier: id)
            view.configure(entry)
            return view
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshSelection()
    }
}

private final class BrowserHeaderCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let badge = PillBadgeView()
    private let count = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        title.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        title.textColor = .secondaryLabelColor
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.textColor = .tertiaryLabelColor
        for v in [title, badge, count] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.heightAnchor.constraint(equalToConstant: 14),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title text: String, count n: Int, imported: Bool, isLibrary: Bool) {
        title.stringValue = text.uppercased()
        count.stringValue = "\(n)"
        if isLibrary && imported {
            badge.configure(text: "imported", color: .systemGreen, subtle: true)
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }
    }
}

private final class BrowserEntryCell: NSTableCellView {
    private let badge = PillBadgeView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let trustBadge = PillBadgeView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private var currentEntry: LoomDocEntry?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        nameLabel.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .medium) as NSFont)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.maximumNumberOfLines = 1
        summaryLabel.font = NSFont.systemFont(ofSize: 10)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.usesSingleLineMode = true
        summaryLabel.maximumNumberOfLines = 1
        for v in [badge, nameLabel, trustBadge, summaryLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            badge.widthAnchor.constraint(equalToConstant: 48),
            badge.heightAnchor.constraint(equalToConstant: 15),
            nameLabel.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 6),
            nameLabel.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trustBadge.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: 4),
            trustBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trustBadge.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trustBadge.heightAnchor.constraint(equalToConstant: 15),
            summaryLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            summaryLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            summaryLabel.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 2),
        ])
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func configure(_ entry: LoomDocEntry) {
        currentEntry = entry
        badge.configure(text: entry.kind.badgeText, color: DocBadgePalette.color(for: entry.kind))
        nameLabel.stringValue = entry.name
        summaryLabel.stringValue = entry.summary
        applyColors()
    }

    private func applyColors() {
        guard let entry = currentEntry else { return }
        let selected = backgroundStyle == .emphasized
        nameLabel.textColor = selected ? .white : .labelColor
        summaryLabel.textColor = selected ? NSColor.white.withAlphaComponent(0.82) : .secondaryLabelColor
        if let perm = entry.permission, !perm.isEmpty {
            trustBadge.configure(text: perm, color: DocBadgePalette.trustColor(access: entry.access, permission: perm), subtle: true, onSelection: selected)
            trustBadge.isHidden = false
        } else if let access = entry.access, access != .public {
            trustBadge.configure(text: access.name, color: DocBadgePalette.trustColor(access: access, permission: nil), subtle: true, onSelection: selected)
            trustBadge.isHidden = false
        } else {
            trustBadge.isHidden = true
        }
    }
}
