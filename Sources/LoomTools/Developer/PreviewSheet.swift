import AppKit
import LoomCore
import LoomCompiler
@_spi(LoomTools) import LoomUI

public struct LoomPreviewSkin {
    public let prelude: String
    public let style: (LoomUIContext) -> LoomUIContext
    public init(prelude: String, style: @escaping (LoomUIContext) -> LoomUIContext) {
        self.prelude = prelude
        self.style = style
    }
}

struct LoomPreviewSheet {
    typealias Row = [String: Any]
    struct Candidate {
        let source: String
        let skin: String
        let scenario: LoomScenario
        let label: String
        let scale: CGFloat
    }
    struct Tile {
        let image: CGImage
        let label: String
        let rows: [Row]
    }

    static func candidates(_ variants: [Row], source: String, file: URL?, skins: [String]) throws -> [Candidate] {
        let mocks = try file.map { try LoomScenarioFile.load(beside: $0) }
        guard !variants.isEmpty, variants.count <= 12 else { throw LoomToolError("Expected 1 to 12 variants") }
        var result = [Candidate]()
        for item in variants {
            let key = item["skin"] as? String ?? "builtin"
            let theme = item["theme"] as? String
            guard key == "builtin" || key == "all" || skins.contains(key), theme.map({ ["light", "dark", "both"].contains($0) }) ?? true else {
                throw LoomToolError("Unknown skin or theme")
            }
            let scale = (item["scale"] as? NSNumber)?.doubleValue ?? 1
            var scenario = try mocks?.resolve(item["scenario"] as? String) ?? LoomScenario()
            scenario.width = (item["width"] as? NSNumber)?.doubleValue ?? scenario.width
            scenario.height = (item["height"] as? NSNumber)?.doubleValue ?? scenario.height
            guard (0.5...3).contains(scale), (1...2048).contains(scenario.width ?? 400),
                  (1...2048).contains(scenario.height ?? 700) else { throw LoomToolError("Scale must be 0.5–3 and dimensions 1–2048") }
            var text = source
            if let edits = item["edits"] {
                guard let changes = edits as? [Row], !changes.isEmpty else { throw LoomToolError("Expected candidate edits") }
                text = try LoomAgentTools.apply(changes, to: source)
            }
            let themes = theme == "both" ? ["light", "dark"] : [theme ?? scenario.theme ?? "light"]
            for skin in key == "all" ? ["builtin"] + skins.sorted() : [key] {
                for name in themes {
                    guard result.count < 12 else { throw LoomToolError("Expanded sheet exceeds 12 variants") }
                    scenario.theme = name
                    let title = String((item["label"] as? String ?? "").prefix(48))
                    let label = [title, skin, name].filter { !$0.isEmpty }.joined(separator: " · ")
                    result.append(Candidate(source: text, skin: skin, scenario: scenario, label: label, scale: scale))
                }
            }
        }
        return result
    }

    static func render(_ candidates: [Candidate], output: URL? = nil, make: (Candidate) throws -> LoomDeveloperSession) throws -> Row {
        var tiles = [Tile]()
        var pixels = 0
        for candidate in candidates {
            try autoreleasepool {
                let tile = try LoomView.withSoftwareSnapshot {
                    let session = try make(candidate)
                    try session.playScenario()
                    let view = session.view
                    let size = view.bounds.size
                    let area = size.width * size.height * candidate.scale * candidate.scale
                    guard area.isFinite, area > 0, area <= CGFloat(16000000 - pixels),
                          let image = view.snapshotImage(scale: candidate.scale, drawsNativeControls: true) else {
                        throw LoomToolError("Preview exceeds 16 megapixels or cannot render")
                    }
                    pixels += image.width * image.height
                    let label = candidate.label + " · \(Int(size.width))×\(Int(size.height)) @\(candidate.scale)x"
                    return Tile(image: image, label: label, rows: view.inspectionRows())
                }
                tiles.append(tile)
            }
        }
        guard let first = tiles.first else { throw LoomToolError("Empty sheet") }
        let columns = tiles.count == 4 ? 2 : min(3, tiles.count)
        let rows = (tiles.count + columns - 1) / columns
        let w = max(290, min(520, tiles.map { $0.image.width }.max() ?? 0))
        let h = min(760, tiles.map { $0.image.height }.max() ?? 0)
        let width = columns * (w + 16) + 16, height = rows * (h + 50) + 12
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw LoomToolError("Could not allocate preview sheet")
        }
        canvas.setFillColor(CGColor(gray: 0.14, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: paragraph]
        var reports = [Row]()
        for (index, tile) in tiles.enumerated() {
            let x = 16 + index % columns * (w + 16), top = height - index / columns * (h + 50)
            (tile.label as NSString).draw(in: CGRect(x: x, y: top - 31, width: w, height: 18), withAttributes: attributes)
            let scale = min(CGFloat(w) / CGFloat(tile.image.width), CGFloat(h) / CGFloat(tile.image.height), 1)
            let size = CGSize(width: CGFloat(tile.image.width) * scale, height: CGFloat(tile.image.height) * scale)
            canvas.draw(tile.image, in: CGRect(x: CGFloat(x) + (CGFloat(w) - size.width) / 2, y: CGFloat(top - 40) - size.height, width: size.width, height: size.height))
            reports.append(["label": tile.label, "changes": index == 0 ? [] : LoomElementDiff.compare(first.rows, tile.rows, limit: 25)])
        }
        guard let image = canvas.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw LoomToolError("Failed to encode the contact sheet")
        }
        var reply: Row = ["variants": reports, "width": width, "height": height]
        if let output {
            try data.write(to: output, options: .atomic)
            reply["png"] = output.path
        } else {
            guard data.count <= 2 << 20 else { throw LoomToolError("Reduce the preview size or number of variants") }
            reply["images"] = [["base64": data.base64EncodedString()]]
        }
        return reply
    }
}

extension LoomAgentTools {
    func previews(_ input: [String: Any]) throws -> [String: Any] {
        let component = input["component"] as? String
        let id = input["screen"] as? String
        guard (component == nil) != (id == nil), let variants = input["variants"] as? [[String: Any]] else {
            throw LoomToolError("Supply variants and one screen or component")
        }
        let source: String
        if let component, let contract = previewContracts[component] { source = try LoomComponentContracts.probe(contract).0 }
        else if let id, host.screens().contains(where: { $0.id == id }), let text = host.source(of: id) { source = text }
        else { throw LoomToolError("Unknown screen or component") }
        let skins = previewSkins?() ?? LoomHostProfile.current.previewSkins.mapValues { load in
            { LoomPreviewSkin(prelude: try load().prelude ?? "") { $0 } }
        }
        let file = id.flatMap { (host as? LoomDirectoryHost)?.screenURL($0) }
        let candidates = try LoomPreviewSheet.candidates(variants, source: source, file: file, skins: Array(skins.keys))
        var loaded = [String: LoomPreviewSkin](), documents = [String: [String: Document]]()
        return try LoomPreviewSheet.render(candidates) { candidate in
            let key = candidate.skin
            if loaded[key] == nil { loaded[key] = try skins[key]?() }
            let document: Document
            if let cached = documents[key]?[candidate.source] { document = cached }
            else {
                document = try self.compile(candidate.source, id: id, useCurrentSource: false, prelude: loaded[key]?.prelude)
                documents[key, default: [:]][candidate.source] = document
            }
            let dark = candidate.scenario.theme == "dark"
            let theme = self.host.themes.first(where: { $0.theme.isDark == dark })?.theme ?? (dark ? .dark : .light)
            let base = LoomUIContext(theme: theme, localize: self.host.context.localize)
            return try LoomDeveloperSession(document, context: loaded[key]?.style(base) ?? base, registry: self.host.overrideLibraries,
                                            scenario: candidate.scenario, diagnostics: nil, recordCalls: false, trust: self.host.overrideTrust)
        }
    }
}

extension LoomDeveloperTools {
    private final class Job {
        let tools: LoomDeveloperTools
        var result: Result<Document, Error>?
        init(_ tools: LoomDeveloperTools) { self.tools = tools }
    }

    func previews(_ file: URL?, component: String?, variants: [[String: Any]], output: URL) throws -> [String: Any] {
        let source: String
        if let file { source = try String(contentsOf: file, encoding: .utf8) }
        else if let component, let contract = profile.previewContracts[component] { source = try LoomComponentContracts.probe(contract).0 }
        else { throw LoomToolError("Unknown contract sample") }
        let candidates = try LoomPreviewSheet.candidates(variants, source: source, file: file, skins: Array(profile.previewSkins.keys))
        let group = DispatchGroup()
        let workers = DispatchSemaphore(value: 3)
        var jobs = [String: [String: Job]]()
        for candidate in candidates where jobs[candidate.skin]?[candidate.source] == nil {
            let selected = try profile.previewSkins[candidate.skin]?() ?? profile
            let job = Job(LoomDeveloperTools(root: root, profile: selected, trust: trust))
            jobs[candidate.skin, default: [:]][candidate.source] = job
            workers.wait()
            group.enter()
            let thread = Thread {
                defer { workers.signal(); group.leave() }
                job.result = Result {
                    if let file { return try job.tools.compile(file, source: candidate.source) }
                    return try LoomCompiler.compile(candidate.source, prelude: selected.prelude, libraries: job.tools.registry, trust: job.tools.trust)
                }
            }
            thread.stackSize = 64 << 20
            thread.start()
        }
        group.wait()
        return try LoomPreviewSheet.render(candidates, output: output) { candidate in
            guard let job = jobs[candidate.skin]?[candidate.source], let result = job.result else { throw LoomToolError("Missing preview") }
            return try job.tools.makeSession(result.get(), scenario: candidate.scenario)
        }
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

    public init?(exported: [String: Any]) {
        guard let decoded = LoomThemeArtifact.decode(exported) else { return nil }
        var cg = decoded.colors.mapValues { LoomTheme.rgb($0.0, $0.1) }
        for (name, color) in LoomTheme.systemColors(dark: decoded.isDark) where cg[name] == nil { cg[name] = color }
        self.init(colors: cg, fontSizes: decoded.fonts, isDark: decoded.isDark)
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
        guard let json = (try? LoomToolJSON.read(directory.appendingPathComponent("themes.json")))?.json as? [String: Any] else { return [] }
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
        return LoomThemeArtifact.orderedPayloads(json).compactMap { name, payload in
            guard var theme = LoomTheme(exported: payload) else { return nil }
            let colors = theme.colors
            var symbols = [String: CGImage]()
            theme.images = { key in
                guard systemSymbols, key.hasPrefix("symbol:"), key.utf8.count <= 128 else { return lookup(key) }
                if let existing = symbols[key] { return existing }
                let parts = key.split(separator: ":")
                guard #available(macOS 11.0, *), parts.count == 4, let size = Double(parts[2]), (1...128).contains(size),
                      let image = NSImage(systemSymbolName: String(parts[1]), accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) else { return lookup(key) }
                let color = colors[parts[3] == "gray" ? "secondary" : String(parts[3])].flatMap(NSColor.init(cgColor:)) ?? .gray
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
