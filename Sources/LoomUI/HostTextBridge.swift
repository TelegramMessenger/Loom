import Foundation
import LoomCore

final class LoomHostTextBridge: LoomTextHosting {
    private let registry: LoomHostText?
    private var hostRegistry: LoomHostText { registry ?? LoomHostText.shared }
    private let lock = NSLock()
    private var cache: HostTextBoxCache?

    init(registry: LoomHostText?) {
        self.registry = registry
    }

    private var boxes: HostTextBoxCache {
        lock.lock()
        defer { lock.unlock() }
        if let cache { return cache }
        let made = HostTextBoxCache()
        cache = made
        return made
    }

    var boxKeyCount: Int { hostRegistry.boxKeyCount(in: boxes) }

    func entryMatches(_ host: HostTextIdentity, paletteIdentity: Int, filterID: AnyHashable?) -> Bool {
        guard let entry = hostRegistry.entry(host.id), entry.layout.supported,
              entry.layout.matchesPalette(paletteIdentity) else { return false }
        return host.matchesRegistration(id: host.id, generation: entry.generation, paletteIdentity: entry.layout.paletteIdentity, filterID: filterID)
    }

    func status(_ id: String, existing: HostTextIdentity?, smooth: Bool, font: FontSpec, paletteIdentity: Int, filterID: AnyHashable?) -> LoomTextHostStatus {
        if let existing = existing as? RegisteredHostTextIdentity,
           existing.id == id, existing.paletteIdentity == paletteIdentity,
           hostRegistry.isNewestRegistration(existing.generation) {
            return LoomTextHostStatus(matches: existing.filterID == filterID && existing.smooth == smooth && existing.font == font, resolves: true)
        }
        guard let entry = hostRegistry.entry(id), entry.layout.supported,
              entry.layout.matchesPalette(paletteIdentity) else { return LoomTextHostStatus(matches: existing == nil, resolves: false) }
        guard let existing else { return LoomTextHostStatus(matches: false, resolves: true) }
        let matches = existing.matchesRegistration(id: id, generation: entry.generation, paletteIdentity: entry.layout.paletteIdentity, filterID: filterID)
            && existing.smooth == smooth && existing.font == font
        return LoomTextHostStatus(matches: matches, resolves: true)
    }

    func box(_ k: TextKey, id: String, paletteIdentity: Int, filter: (any LoomTextContentFiltering)?, reusing old: TextBox?) -> TextBox? {
        let cache = boxes
        let registry = hostRegistry
        return registry.cachedBox(id, cache: cache) { layout, generation in
            guard layout.supported, layout.matchesPalette(paletteIdentity) else { return nil }
            if let old, let host = old.key.host,
               host.matchesRegistration(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id),
               host.smooth == k.smooth, host.font == k.font { return old }
            let identity: HostTextIdentity
            if registry.keepsTextForRegistration {
                identity = RegisteredHostTextIdentity(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id, smooth: k.smooth, font: k.font)
            } else {
                identity = HostTextIdentity(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id, smooth: k.smooth, font: k.font)
            }
            return cache.box(for: identity) {
                var key = k
                key.host = identity
                let box = TextBox(key: key, width: layout.size.width, lines: layout.lines, origins: layout.origins, size: layout.size)
                box.paletteIdentity = layout.paletteIdentity
                box.links = layout.links.filter { link in
                    let range = link.range
                    return range.location >= 0 && range.location <= layout.string.length && range.length > 0 && range.length <= layout.string.length - range.location
                }
                box.backgroundFills = layout.backgroundFills
                box.fills = layout.fills
                box.hostLineFills = layout.lineFills
                if !layout.spoilers.isEmpty {
                    box.spoilers = layout.spoilers.map { $0.range }
                    box.hostSpoilerRects = layout.spoilers.map { $0.rect }
                    box.hostSpoilerColor = layout.spoilerColor
                    box.hostSpoilerMaskBounds = layout.spoilerMaskBounds
                    box.hostSpoilerReveal = layout.onSpoilerReveal
                }
                if !layout.emojis.isEmpty {
                    box.emojis = layout.emojis.map { (range: $0.range, id: $0.id) }
                    box.hostEmojiRects = layout.emojis.map { $0.rect }
                    box.hostInlineMediaTint = layout.inlineMediaTint
                }
                box.hostDecoration = layout.decoration
                box.hostGlyphInk = layout.glyphInk?.bounds
                box.hostRollSource = layout.rollSource
                box.hostContentFilter = filter
                box.string = layout.string
                box.lineHeight = layout.lineHeight
                return box
            }
        }
    }
}
