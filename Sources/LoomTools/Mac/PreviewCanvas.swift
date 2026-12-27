import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomEditorView: LoomConsentSubject {}

final class EditorTree: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTabViewDelegate {
    let scroll = NSScrollView()
    let outline = NSOutlineView()
    weak var preview: LoomView? {
        didSet { if preview !== oldValue { selected = nil; reload() } }
    }
    var onSelect: ((Element?) -> Void)?
    private(set) var selected: Element?
    private var model = EditorTreeModel()
    private var visible = false
    private var pending = false
    private var revealing = false

    override init() {
        super.init()
        let columns: [(String, String, CGFloat)] = [("element", "Element", 240), ("frame", "Frame", 160), ("layers", "Layers", 58), ("flags", "Flags", 110)]
        for (id, title, width) in columns {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            outline.addTableColumn(c)
            if id == "element" { outline.outlineTableColumn = c }
        }
        outline.dataSource = self
        outline.delegate = self
        outline.rowHeight = 22
        outline.usesAlternatingRowBackgroundColors = false
        outline.autoresizesOutlineColumn = false
        outline.indentationPerLevel = 14
        if #available(macOS 11.0, *) { outline.style = .plain }
        outline.setAccessibilityLabel("Element tree")
        outline.setAccessibilityIdentifier("editor.tree")
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
    }

    func setVisible(_ isVisible: Bool) {
        visible = isVisible
        if visible { reload() }
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        visible = (tabViewItem?.identifier as? String) == "tree"
        if visible { reload() }
    }

    func setNeedsReload() {
        guard visible, !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            self.pending = false
            self.reload()
        }
    }

    func reload() {
        guard visible else { return }
        let keep = selected
        let runtime = preview?.runtime
        switch model.reload(root: runtime?.root, generation: runtime?.hierarchyGeneration,
                            hasOffscreenRows: outline.numberOfRows > outline.rows(in: outline.visibleRect).length) {
        case .cells:
            let rows = IndexSet(integersIn: 0..<outline.numberOfRows)
            let columns = IndexSet(integersIn: 0..<outline.numberOfColumns)
            outline.reloadData(forRowIndexes: rows, columnIndexes: columns)
        case .hierarchy:
            outline.reloadData()
            if let root = model.initialExpansion(for: runtime?.root) {
                outline.expandItem(root)
                for child in root.children { outline.expandItem(child) }
            }
        }
        if let keep = EditorTreeModel.retainedSelection(keep, root: preview?.runtime.root) {
            reveal(keep)
        } else {
            selected = nil
        }
    }

    func reveal(_ e: Element) {
        for ancestor in EditorTreeModel.ancestors(of: e) { outline.expandItem(ancestor) }
        let row = outline.row(forItem: e)
        selected = e
        guard row >= 0 else { return }
        revealing = true
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        revealing = false
    }

    var rows: [String] {
        (0..<outline.numberOfRows).compactMap { row in (outline.item(atRow: row) as? Element).map { String(repeating: "  ", count: outline.level(forRow: row)) + label($0) } }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let e = item as? Element { return e.children.count }
        return preview == nil ? 0 : 1
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let e = item as? Element else { return preview!.runtime.root! }
        return e.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Element).map { !$0.children.isEmpty } ?? false
    }

    func label(_ e: Element) -> String { EditorTreeModel.label(e) }

    static func layerCount(_ layer: CALayer) -> Int {
        1 + (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1) }
    }

    static func layerCount(_ e: Element) -> Int {
        if let layer = e.renderObject as? CALayer { return layerCount(layer) }
        return e.children.reduce(0) { $0 + layerCount($1) }
    }

    func flags(_ e: Element) -> String { EditorTreeModel.flags(e) }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let e = item as? Element else { return nil }
        let text: String
        switch tableColumn?.identifier.rawValue {
        case "frame":
            let f = preview?.renderedFrame(e) ?? e.frame
            text = String(format: "%.0f, %.0f  %.0f×%.0f", f.minX, f.minY, f.width, f.height)
        case "layers":
            text = "\(EditorTree.layerCount(e))"
        case "flags":
            text = flags(e)
        default:
            text = label(e)
        }
        let identifier = tableColumn?.identifier ?? NSUserInterfaceItemIdentifier("element")
        let field: NSTextField
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTextField {
            field = reused
        } else {
            field = NSTextField(labelWithString: "")
            field.identifier = identifier
            field.font = (LoomFont.loomMonospaced(ofSize: 11, weight: identifier.rawValue == "element" ? .medium : .regular) as NSFont)
            field.lineBreakMode = .byTruncatingTail
        }
        field.stringValue = text
        field.textColor = identifier.rawValue == "flags" || e.style.hidden || !e.rendered ? .secondaryLabelColor : .labelColor
        return field
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !revealing else { return }
        let row = outline.selectedRow
        selected = row >= 0 ? outline.item(atRow: row) as? Element : nil
        onSelect?(selected)
    }
}

final class PreviewCanvas: NSView {
    let host = LoomChromeHostView(source: EditorChromeDocuments.previewStage)
    var onHover: ((CGPoint?) -> Void)?
    var onPick: ((CGPoint) -> Void)?
    var stage = PreviewStageState() {
        didSet {
            guard stage != oldValue else { return }
            needsLayout = true
            if oldValue.picking, !stage.picking { onHover?(nil) }
        }
    }
    private let zoomHost = FlippedStageView()
    private var eventMonitor: Any?

    var preview: LoomView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let preview { zoomHost.addSubview(preview) }
            needsLayout = true
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        zoomHost.wantsLayer = true
        host.loomView.acceptsFocus = false
        host.loomView.media = { [zoomHost] _, _ in LoomHostedControl(zoomHost) }
        host.onEmit = { [weak self] name, args in self?.receive(name, args) }
        addSubview(host)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .mouseMoved, .leftMouseDown]) { [weak self] event in
            self?.stage.optionHeld = event.modifierFlags.contains(.option)
            self?.layoutSubtreeIfNeeded()
            return event
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { eventMonitor.map(NSEvent.removeMonitor) }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        stage.size = bounds.size
        host.frame = bounds
        for (name, value) in stage.values(dark: effectiveAppearance.loomIsDark) { host.set(name, value) }
        host.flush()
        zoomHost.bounds = stage.layout.bodyBounds
        preview?.frame = stage.layout.preview
    }

    private func receive(_ name: String, _ args: [Value]) {
        switch stage.handle(name, args) {
        case let .hover(point): onHover?(point)
        case let .pick(point): onPick?(point)
        case .none: break
        }
    }

    func previewPoint(fromWindowPoint windowPoint: CGPoint) -> CGPoint? {
        guard let preview else { return nil }
        let point = preview.convert(windowPoint, from: nil)
        return preview.bounds.contains(point) ? point : nil
    }

    func windowRect(fromPreviewRect rect: CGRect) -> NSRect {
        zoomHost.convert(rect, to: nil)
    }
}

private final class FlippedStageView: NSView {
    override var isFlipped: Bool { true }
}

extension LoomPreviewSheet {
    static func render(_ candidates: [Candidate], output: URL? = nil, make: (Candidate) throws -> LoomDeveloperSession) throws -> Row {
        try assemble(candidates, output: output, capture: { _, candidate, pixels in
            try LoomView.withSoftwareSnapshot {
                let session = try make(candidate)
                try session.playScenario()
                let view = session.view, size = view.bounds.size
                guard PreviewSheetLayout.fits(size, scale: candidate.scale, after: pixels),
                      let image = view.snapshotImage(scale: candidate.scale, drawsNativeControls: true) else {
                    throw LoomToolError("Preview exceeds 16 megapixels or cannot render")
                }
                return CapturedTile(image: image, pixels: .init(width: image.width, height: image.height), label: tileLabel(for: candidate, size: size), rows: view.inspectionRows())
            }
        }, compose: { tiles, layout in
            guard let canvas = CGContext(data: nil, width: layout.width, height: layout.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw LoomToolError("Could not allocate preview sheet")
            }
            canvas.setFillColor(CGColor(gray: 0.14, alpha: 1))
            canvas.fill(CGRect(x: 0, y: 0, width: layout.width, height: layout.height))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: paragraph]
            for (index, tile) in tiles.enumerated() {
                (tile.label as NSString).draw(in: layout.label(index), withAttributes: attributes)
                canvas.draw(tile.image, in: layout.picture(index))
            }
            return canvas.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        })
    }
}

extension LoomTheme {
    public var exported: [String: Any] {
        var colors: [String: String] = [:]
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
            for (name, color) in self.colors {
                guard let c = color.converted(to: srgb, intent: .defaultIntent, options: nil), let p = c.components, p.count >= 3 else { continue }
                colors[name] = LoomThemeArtifact.hex(p)
            }
        }
        return LoomThemeArtifact.exported(colors: colors, fontSizes: fontSizes, isDark: isDark)
    }

    public static func exportThemes(_ themes: [(name: String, theme: LoomTheme)], to directory: URL, imageNames: [String]) {
        let lookup = themes.first?.theme.images
        let png: ((String) -> Data?)? = lookup.map { lookup in
            { name in
                guard let image = lookup(name) else { return nil }
                return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            }
        }
        LoomThemeArtifact.export(themes.map { ($0.name, $0.theme.exported) }, to: directory, imageNames: imageNames, png: png)
    }

    public static func importThemes(from directory: URL) -> [(name: String, theme: LoomTheme)] {
        let images = directory.appendingPathComponent("images")
        var cache: [String: CGImage?] = [:]
        let lookup: (String) -> CGImage? = { name in
            if let hit = cache[name] { return hit }
            let image = NSImage(contentsOf: images.appendingPathComponent(name + ".png")).flatMap { img -> CGImage? in
                var rect = CGRect(origin: .zero, size: img.size)
                return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            }
            cache[name] = image
            return image
        }
        let systemSymbols = ProcessInfo.processInfo.environment["LOOM_SHOT_SYMBOLS"] == "1"
        return LoomThemeArtifact.themes(in: directory).map { name, exported in
            var theme = exported
            let colors = theme.colors
            var symbols = [String: CGImage]()
            theme.images = { key in
                guard systemSymbols else { return lookup(key) }
                if let existing = symbols[key] { return existing }
                guard #available(macOS 11.0, *), let symbol = LoomPreviewSymbol.parse(key),
                      let image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: symbol.size, weight: .regular)) else { return lookup(key) }
                let color = colors[symbol.color].flatMap(NSColor.init(cgColor:)) ?? .gray
                let tinted = NSImage(size: image.size, flipped: false) { rect in
                    image.draw(in: rect)
                    color.setFill()
                    rect.fill(using: .sourceIn)
                    return true
                }
                let result = rasterize(tinted, scale: 2)
                symbols[key] = result
                return result
            }
            return (name, theme)
        }
    }

    static func rasterize(_ image: NSImage, scale: CGFloat) -> CGImage? {
        let width = Int((image.size.width * scale).rounded(.up)), height = Int((image.size.height * scale).rounded(.up))
        guard (1...1024).contains(width), (1...1024).contains(height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    public static func exportedImageNames(in directory: URL) -> [String] {
        LoomThemeArtifact.exportedImageNames(in: directory)
    }
}
