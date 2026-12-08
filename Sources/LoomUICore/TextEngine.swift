#if canImport(CoreText) || os(Windows)
import Dispatch
import Foundation
import LoomCore
import LoomGeometry
#if canImport(CoreText)
import LoomPlatform
#endif

package final class LoomTextEngine: TextMeasurer {
    package var theme: LoomTheme {
        get {
            lock.lock()
            defer { lock.unlock() }
            return current
        }
        set {
            lock.lock()
            var theme = newValue
            swap(&theme, &current)
            paletteKey = nil
            imageSizes.removeAll(keepingCapacity: true)
            lock.unlock()
        }
    }
    private var current: LoomTheme
    private var paletteKey: Int?
    private struct ImageSizeKey: Hashable {
        let name: String
        let scale: CGFloat
    }
    private var imageSizes: [ImageSizeKey: CGSize] = [:]
    package weak var images: (any LoomImageSizing)? {
        didSet {
            if images !== oldValue { clearImageSizeCache() }
        }
    }
    package var scale: CGFloat = 2 {
        didSet {
            if scale != oldValue { clearImageSizeCache() }
        }
    }

    private func clearImageSizeCache() {
        lock.lock()
        imageSizes.removeAll(keepingCapacity: true)
        lock.unlock()
    }
    package var sharedBoxes: LoomSharedTextBoxes? = .shared
    private let hostText: (any LoomTextHosting)?
    package var hostBoxKeyCount: Int { hostText?.boxKeyCount ?? 0 }
    package var onHostLayoutInvalidated: ((Element) -> Void)?
    private var hostTrust: LoomTrust = .untrusted
    private var mainThreadHostText = false
    package var hostTextTrust: LoomTrust {
        get {
            lock.lock()
            defer { lock.unlock() }
            return hostTrust
        }
        set {
            lock.lock()
            hostTrust = newValue
            lock.unlock()
        }
    }

    package var requiresMainThreadHostText: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadHostText
    }

    package func setRequiresMainThreadHostText(_ required: Bool) {
        precondition(Thread.isMainThread)
        lock.lock()
        defer { lock.unlock() }
        guard mainThreadHostText != required else { return }
        mainThreadHostText = required
        generation += 1
    }

    private func canResolveHostLocked() -> Bool {
        hostTrust >= .app && (!mainThreadHostText || Thread.isMainThread)
    }
    private var boxCache = LoomTextBoxCache()
    private let lock = NSLock()
    private var warmedCount = 0
    private var fonts: [FontSpec: LoomTextBase] = [:]
    package var cacheLimit: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return boxCache.limit
        }
        set {
            lock.lock()
            boxCache.limit = newValue
            lock.unlock()
        }
    }
    package var cacheUnitLimit: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return boxCache.unitLimit
        }
        set {
            lock.lock()
            boxCache.unitLimit = newValue
            lock.unlock()
        }
    }
    private var generation = 0
    private var liveResizing = false
    private var learned: [Int32: [CGFloat]] = [:]
    package private(set) var learnedVersion = 0
    private var layoutCount = 0
    package private(set) var mainLayouts = 0
    package var hits = 0

    package var warmed: Int {
        lock.lock()
        defer { lock.unlock() }
        return warmedCount
    }

    package var evictions: Int {
        lock.lock()
        defer { lock.unlock() }
        return boxCache.evictions
    }

    package var layouts: Int {
        lock.lock()
        defer { lock.unlock() }
        return layoutCount
    }

    package init(theme: LoomTheme, host: (any LoomTextHosting)?) {
        self.current = theme
        self.hostText = host
    }

    package func reset() {
        lock.lock()
        defer { lock.unlock() }
        fonts.removeAll()
        boxCache.removeAll()
        imageSizes.removeAll(keepingCapacity: true)
        generation += 1
        learned.removeAll()
        learnedVersion += 1
    }

    package var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    package func setLiveResizing(_ active: Bool) {
        lock.lock()
        liveResizing = active
        if active { generation += 1 }
        lock.unlock()
    }

    package func learnedWidths(_ node: Int32) -> [CGFloat] {
        learned[node] ?? []
    }

    package func forgetWidths() {
        learned.removeAll()
        learnedVersion += 1
    }

    package func cachedWidths(_ k: TextKey) -> [CGFloat] {
        lock.lock()
        defer { lock.unlock() }
        return boxCache.widths(k)
    }

    package func dropSizedBoxes() {
        lock.lock()
        boxCache.dropSizedBoxes()
        lock.unlock()
    }

    private func learn(_ node: Int32, _ width: CGFloat) {
        var widths = learned[node] ?? []
        guard !widths.contains(width) else { return }
        widths.append(width)
        if widths.count > 3 { widths.removeFirst() }
        learned[node] = widths
        learnedVersion += 1
    }

    private func key(_ e: Element) -> TextKey { key(e, e.style) }

    private var secretTexts: [String: String] = [:]

    package func setSecretText(_ text: String?, for name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard secretTexts[name] != text else { return false }
        secretTexts[name] = text
        return true
    }

    package func secretText(for name: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return secretTexts[name]
    }

    private func key(_ e: Element, _ s: ElementStyle) -> TextKey {
        let secretName = s.secretText
        if !secretName.isEmpty { return TextKey(secret: secretText(for: secretName) ?? "", e, style: s) }
        return TextKey(e, style: s, text: s.rawText)
    }

    private struct HostSnapshot {
        let resolves: Bool
        let paletteIdentity: Int
        let filter: (any LoomTextContentFiltering)?
    }

    private func hostSnapshot(generation g: Int? = nil) -> HostSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return HostSnapshot(resolves: hostText != nil && (g == nil || g == generation) && canResolveHostLocked(),
                            paletteIdentity: current.identity, filter: current.contentFilter)
    }

    private func hostStatus(_ id: String?, existing: HostTextIdentity?, for e: Element) -> LoomTextHostStatus {
        guard let id else { return LoomTextHostStatus(matches: existing == nil, resolves: false) }
        let snapshot = hostSnapshot()
        guard snapshot.resolves, let hostText else { return LoomTextHostStatus(matches: existing == nil, resolves: false) }
        return hostText.status(id, existing: existing, smooth: e.style.smoothFonts, font: e.effectiveFont,
                               paletteIdentity: snapshot.paletteIdentity, filterID: snapshot.filter?.id)
    }

    private func resolveHost(_ k: TextKey, generation: Int? = nil, reusing old: TextBox? = nil) -> (key: TextKey, host: TextBox?) {
        guard let id = TextKey.hostID(k.spans) else { return (k, nil) }
        let snapshot = hostSnapshot(generation: generation)
        if snapshot.resolves, let hostText,
           let box = hostText.box(k, id: id, paletteIdentity: snapshot.paletteIdentity, filter: snapshot.filter, reusing: old) { return (k, box) }
        return (k.hostFallbackKey, nil)
    }

    package static let parallelMinimum = 16
    package var deferring = false
    private var deferred: [(element: Element, key: TextKey, width: CGFloat)] = []

    package func needsShaping(_ e: Element) -> TextKey? {
        let old = e.textLayout as? TextBox
        let stampMatches = e.textStamp == e.styleStamp
        let stale = old.map { $0.themed && $0.key.host == nil && $0.paletteIdentity != self.current.identity } ?? false
        if stampMatches, let old, !old.checksHostRegistration, !stale { return nil }
        let s = e.style
        guard s.counter.isEmpty else { return nil }
        if let id = TextKey.hostID(s.spans) {
            let host = hostStatus(id, existing: old?.key.host, for: e)
            if host.matches, host.resolves || (stampMatches && old?.checksHostRegistration == true) {
                e.textStamp = e.styleStamp
                return nil
            }
            let k = key(e, s)
            let resolvedKey = host.resolves ? k : k.hostFallbackKey
            if host.matches, old?.key == resolvedKey {
                e.textStamp = e.styleStamp
                return nil
            }
            e.invalidateLayout()
            e.dirty.insert(.layout)
            return resolvedKey
        }
        let k = key(e, s)
        if old?.key == k, !stale {
            e.textStamp = e.styleStamp
            return nil
        }
        return k
    }

    package func cachedFont(_ spec: FontSpec) -> LoomFont {
        lock.lock()
        let known = fonts[spec]?.font
        lock.unlock()
        return known ?? theme.font(spec)
    }

    package func refreshPaintOnly(_ e: Element) {
        guard !e.dirty.contains(.layout), let old = e.textLayout as? TextBox else { return }
        let s = e.style
        guard s.counter.isEmpty else { return }
        let k: TextKey
        let id = TextKey.hostID(s.spans)
        if id != nil || old.key.host != nil {
            let host = hostStatus(id, existing: old.key.host, for: e)
            guard host.matches else {
                e.invalidateLayout()
                e.dirty.insert(.layout)
                onHostLayoutInvalidated?(e)
                return
            }
            if host.resolves {
                e.textStamp = e.styleStamp
                return
            }
            k = key(e, s).hostFallbackKey
        } else {
            k = key(e, s)
        }
        if old.key == k {
            e.textStamp = e.styleStamp
            return
        }
        _ = box(e, key: k, width: old.width)
    }

    private static func width(_ maxWidth: CGFloat) -> CGFloat {
        maxWidth.isFinite ? max(0, maxWidth.rounded(.down)) : .greatestFiniteMagnitude
    }

    private func current(_ e: Element, width: CGFloat, maxWidth: CGFloat) -> TextBox? {
        guard e.textStamp == e.styleStamp, let b = e.textLayout as? TextBox,
              b.serves(b.key.host == nil ? width : maxWidth) else { return nil }
        if b.themed, b.key.host == nil, b.paletteIdentity != self.current.identity { return nil }
        if b.checksHostRegistration {
            guard let id = b.key.host?.id ?? TextKey.hostID(e.style.spans),
                  hostStatus(id, existing: b.key.host, for: e).matches else { return nil }
        }
        return b
    }

    private func attachHost(_ box: TextBox, to e: Element) {
        e.textLayout = box
        e.textStamp = e.styleStamp
    }

    package func prepare(_ jobs: [(key: TextKey, widths: [CGFloat])], attach owners: [Element]? = nil) {
        var requests: [(TextKey, CGFloat)] = []
        var first: [TextKey: Int] = [:]
        first.reserveCapacity(jobs.count)
        var ideal = [TextBox?](repeating: nil, count: owners == nil ? 0 : jobs.count)
        var idealRequest = [Int](repeating: -1, count: ideal.count)
        var duplicates: [(job: Int, of: Int)] = []
        for (j, job) in jobs.enumerated() {
            let probed = job.widths.isEmpty
            if probed, let b = cached(job.key, width: .greatestFiniteMagnitude) {
                if owners != nil { ideal[j] = b }
                continue
            }
            if let f = first[job.key] {
                if owners != nil { duplicates.append((j, f)) }
                continue
            }
            first[job.key] = j
            if !probed, let b = cached(job.key, width: .greatestFiniteMagnitude) {
                if owners != nil { ideal[j] = b }
            } else {
                if owners != nil { idealRequest[j] = requests.count }
                requests.append((job.key, .greatestFiniteMagnitude))
            }
            for w in job.widths where cached(job.key, width: w) == nil { requests.append((job.key, w)) }
        }
        if !requests.isEmpty {
            let boxes = LoomTextEngine.parallelMap(requests.count) { i in layout(requests[i].0, width: requests[i].1, generation: nil) }
            for case let b? in boxes { insert(b, generation: nil) }
            if owners != nil {
                for j in 0..<idealRequest.count where idealRequest[j] >= 0 { ideal[j] = boxes[idealRequest[j]] }
            }
        }
        guard let owners else { return }
        for d in duplicates { ideal[d.job] = ideal[d.of] }
        for j in 0..<owners.count {
            guard let b = ideal[j] else { continue }
            let e = owners[j]
            guard e.awaitsMeasure else { continue }
            e.textLayout = b
            e.textStamp = e.styleStamp
        }
    }

    package func isCached(_ k: TextKey, width: CGFloat) -> Bool { cached(k, width: LoomTextEngine.width(width)) != nil }

    package func cachedBox(_ k: TextKey, width: CGFloat, generation: Int? = nil) -> TextBox? {
        cached(k, width: LoomTextEngine.width(width), generation: generation)
    }

    package func takeDeferred() -> [(element: Element, key: TextKey, width: CGFloat)] {
        defer { deferred = [] }
        return deferred
    }

    private func estimate(_ e: Element, key k: TextKey, width: CGFloat) -> CGSize? {
        if let b = e.textLayout as? TextBox, b.key == k, b.serves(width) { return nil }
        guard cached(k, width: width) == nil, let ideal = cached(k, width: .greatestFiniteMagnitude), ideal.lineHeight > 0 else { return nil }
        deferred.append((e, k, width))
        var lines = max(1, Int((ideal.size.width / max(1, width)).rounded(.up)))
        if k.lineLimit > 0 { lines = min(lines, k.lineLimit) } else if k.truncates { lines = 1 }
        let spacing = k.font.lineHeightBits != 0 ? 0 : floor(ideal.lineHeight * 0.12)
        return CGSize(width: min(ideal.size.width, width), height: CGFloat(lines) * (ideal.lineHeight + spacing))
    }

    package func box(_ e: Element, maxWidth: CGFloat) -> TextBox {
        let width = LoomTextEngine.width(maxWidth)
        if let b = current(e, width: width, maxWidth: maxWidth) { hits += 1; return b }
        let (k, hosted) = resolveHost(key(e), reusing: e.textLayout as? TextBox)
        if let hosted {
            attachHost(hosted, to: e)
            return hosted
        }
        return box(e, key: k, width: width)
    }

    private func box(_ e: Element, key k: TextKey, width: CGFloat) -> TextBox {
        if let b = e.textLayout as? TextBox, b.key == k, b.serves(width), adopt(b) {
            hits += 1
            e.textStamp = e.styleStamp
            return b
        }
        e.textStamp = e.styleStamp
        if let b = cached(k, width: width) {
            hits += 1
            e.textLayout = b
            return b
        }
        let b = layout(k, width: width, generation: nil) ?? TextBox(key: k, width: width, lines: [], origins: [], size: .zero)
        mainLayouts += 1
        if b.wrapped && width < .greatestFiniteMagnitude { learn(e.node, width) }
        insert(b, generation: nil)
        e.textLayout = b
        return b
    }

    private func cached(_ k: TextKey, width: CGFloat, generation g: Int? = nil) -> TextBox? {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return hosted.serves(width) ? hosted : nil }
        lock.lock()
        defer { lock.unlock() }
        guard g == nil || g == generation else { return nil }
        return boxCache.box(k, width: width, adopt: adoptLocked)
    }

    @inline(__always) private func adoptLocked(_ b: TextBox) -> Bool {
        if let host = b.key.host {
            guard canResolveHostLocked(), let hostText else { return false }
            return hostText.entryMatches(host, paletteIdentity: current.identity, filterID: current.contentFilter?.id)
        }
        guard b.paletteIdentity != current.identity else { return true }
        guard b.themed else {
            b.paletteIdentity = current.identity
            return true
        }
        guard b.recolorable, !b.backgroundInks.contains(where: { (current.colorOrNil($0)?.alpha ?? 0) == 0 }) else { return false }
        b.recolor(current)
        return true
    }

    package func adopt(_ b: TextBox) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return adoptLocked(b)
    }

    private func insert(_ b: TextBox, generation g: Int?) {
        guard b.key.host == nil else { return }
        lock.lock()
        defer { lock.unlock() }
        if let g = g, g != generation { return }
        boxCache.insert(b, finiteLimit: liveResizing ? 1 : 2)
    }

    package func warm(_ keys: [TextKey]) {
        warm(keys.map { ($0, []) }, generation: currentGeneration)
    }

    package func warm(_ jobs: [(key: TextKey, widths: [CGFloat])], generation g: Int) {
        for job in jobs {
            var ideal = cached(job.key, width: .greatestFiniteMagnitude, generation: g)
            if ideal == nil {
                guard let b = layout(job.key, width: .greatestFiniteMagnitude, generation: g) else { return }
                insert(b, generation: g)
                lock.lock(); warmedCount += 1; lock.unlock()
                ideal = b
            }
            for w in job.widths where (ideal?.size.width ?? 0) > w && cached(job.key, width: w, generation: g) == nil {
                guard let b = layout(job.key, width: w, generation: g) else { return }
                insert(b, generation: g)
                lock.lock(); warmedCount += 1; lock.unlock()
            }
        }
    }

    package func layout(_ k: TextKey, width: CGFloat, generation g: Int?) -> TextBox? {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return hosted }
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return nil
        }
        let resizing = liveResizing
        let identity = current.identity
        let palette = paletteKey ?? {
            let key = LoomSharedTextBoxes.palette(current)
            paletteKey = key
            return key
        }()
        lock.unlock()
        guard !k.secret, let pool = sharedBoxes else { return shape(k, width: width, generation: g) }
        let shared = LoomSharedTextBoxes.Key(palette: palette, text: k, width: width)
        if let b = pool.get(shared), !b.themed || b.paletteIdentity == identity { return b }
        if width < .greatestFiniteMagnitude, let b = pool.get(LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude)), b.serves(width), !b.themed || b.paletteIdentity == identity {
            return b
        }
        guard let b = shape(k, width: width, generation: g) else { return nil }
        if b.images.isEmpty, !resizing || b.width == .greatestFiniteMagnitude {
            pool.set(b.width == .greatestFiniteMagnitude ? LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude) : shared, b)
        }
        return b
    }

    private func shape(_ k: TextKey, width: CGFloat, generation g: Int?) -> TextBox? {
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return nil
        }
        layoutCount += 1
        let theme = current
        let known = fonts[k.font]
        lock.unlock()
        let base: LoomTextBase
        if let f = known {
            base = f
        } else {
            base = LoomTextBase(theme.font(k.font))
            lock.lock()
            if g == nil || g == generation { fonts[k.font] = base }
            lock.unlock()
        }
        return LoomTextShape.box(k, width: width, theme: theme, base: base, scale: scale)
    }

    package func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let width = LoomTextEngine.width(maxWidth)
        if let b = current(element, width: width, maxWidth: maxWidth) { hits += 1; return b.size }
        let (k, hosted) = resolveHost(key(element), reusing: element.textLayout as? TextBox)
        if let hosted {
            attachHost(hosted, to: element)
            return hosted.size
        }
        if deferring, let size = estimate(element, key: k, width: width) { return size }
        return box(element, key: k, width: width).size
    }

    package func box(for k: TextKey) -> TextBox {
        if let b = cached(k, width: .greatestFiniteMagnitude) { hits += 1; return b }
        let b = layout(k, width: .greatestFiniteMagnitude, generation: nil) ?? TextBox(key: k, width: .greatestFiniteMagnitude, lines: [], origins: [], size: .zero)
        insert(b, generation: nil)
        return b
    }

    package func imageSize(_ element: Element) -> CGSize {
        let s = element.style
        let f = element.effectiveFont
        let side = f.size ?? theme.fontSizes[f.style ?? "body"]?.0 ?? 16
        if s.width == nil, s.height == nil, !s.image.isEmpty {
            let imageScale = theme.resolvedImageScale(fallback: scale)
            if let images, images.handles(s.image) {
                let key = ImageSizeKey(name: s.image, scale: imageScale)
                lock.lock()
                let cached = imageSizes[key]
                lock.unlock()
                if let cached { return cached }
                if let resolved = images.imageSize(s.image, scale: imageScale) {
                    lock.lock()
                    if imageSizes.count >= 512 { imageSizes.removeAll(keepingCapacity: true) }
                    imageSizes[key] = resolved
                    lock.unlock()
                    return resolved
                }
            } else if let img = theme.images?(s.image) {
                let check = s.checkmark
                if !check.isEmpty, let mark = theme.images?(check) {
                    return CGSize(width: CGFloat(max(img.width, mark.width)) / imageScale, height: CGFloat(max(img.height, mark.height)) / imageScale)
                }
                return CGSize(width: CGFloat(img.width) / imageScale, height: CGFloat(img.height) / imageScale)
            }
        }
        let w = s.width.flatMap { $0.isFinite ? $0 : nil }
        let h = s.height.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: w ?? h ?? side + 4, height: h ?? w ?? side + 4)
    }

    package func firstBaseline(_ element: Element) -> CGFloat? {
        (element.textLayout as? TextBox)?.origins.first?.y
    }

    package static func parallelMap<T>(_ count: Int, _ body: (Int) -> T?) -> [T?] {
        if count == 1 { return [body(0)] }
        let results = ParallelResults<T>(count)
        DispatchQueue.concurrentPerform(iterations: count) { i in results.set(i, body(i)) }
        return results.items
    }
}

private final class ParallelResults<T> {
    private let lock = NSLock()
    private(set) var items: [T?]

    init(_ count: Int) {
        items = [T?](repeating: nil, count: count)
    }

    func set(_ i: Int, _ value: T?) {
        lock.lock()
        items[i] = value
        lock.unlock()
    }
}
extension TextBox {
    package func recolor(_ theme: LoomTheme) {
        guard paletteIdentity != theme.identity else { return }
        paletteIdentity = theme.identity
        guard themed else { return }
        if !inks.isEmpty { inkColors = inks.map { theme.color($0.ref, default: $0.fallback) } }
        if !backgroundInks.isEmpty {
            for i in 0..<min(backgrounds.count, backgroundInks.count) {
                backgrounds[i].color = theme.colorOrNil(backgroundInks[i]) ?? backgrounds[i].color
            }
        }
        if !imageNames.isEmpty {
            for i in 0..<min(images.count, imageNames.count) {
                if let image = theme.images?(imageNames[i]) { images[i].image = image }
            }
        }
        inkVersion &+= 1
        inkResolved = false
    }
}
#endif
