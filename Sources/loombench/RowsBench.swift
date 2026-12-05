import AppKit
import LoomCore
import LoomCompiler
import LoomUI
import LoomBenchSupport

let rowsBenchSource = """
state rows = []
state chrome = ["top": 52, "bottom": 0]
state hover = -1

component BenchChip(c) {
    HStack(spacing: 4) {
        Text(c.emoji).font(size: 13)
        Text("\\(c.count)").font(size: 12).color(c.chosen ? .accent : .secondary)
    }.padding(horizontal: 8, vertical: 4).background(c.chosen ? .accent : .separator, opacity: 0.2).cornerRadius(12)
}

component BenchPost(row, hover) {
    VStack(spacing: 6, alignment: .leading) {
        HStack(spacing: 8) {
            Circle().fill(row.avatar.color).frame(width: 36, height: 36)
            VStack(spacing: 2, alignment: .leading) {
                Text(row.name).font(size: 14, weight: "semibold").lineLimit(1)
                Text("\\(row.time) · \\(row.author.title)").font(size: 12).color(.secondary).lineLimit(1)
            }
            if row.verified {
                Circle().fill(.accent).frame(width: 12, height: 12)
            }
        }
        Text(row.text).font(size: 14).lineLimit(row.mode == "compact" ? 3 : 8)
        if row.media != nil {
            Rect().fill(row.media.color).frame(height: row.media.height).cornerRadius(8).fillWidth()
        }
        if count(row.reactions) > 0 {
            HStack(spacing: 6) {
                for c in row.reactions key c.id { BenchChip(c: c) }
            }
        }
        HStack(spacing: 16) {
            Text("\\(row.views) views").font(size: 12).color(.secondary)
            Text("\\(row.forwards) forwards").font(size: 12).color(.secondary)
            Text("\\(row.comments) comments").font(size: 12).color(row.key == hover ? .accent : .secondary)
        }
        DETAILS
    }.padding(horizontal: 14, top: 10, bottom: 10).fillWidth()
        .opacity(row.fading ? 0 : 1)
        .onTap { emit("open", row.key) }
        .id("bench_row_\\(row.key)")
}

component BenchFeed(tab, rows, chrome, hover) {
    ScrollView {
        LETLINE
        List(spacing: 0) {
            for row in ITEMS key row.key {
                if row.kind == "post" {
                    BenchPost(row: row, hover: hover)
                } else if row.kind == "stub" {
                    ZStack {}.frame(height: row.height).fillWidth().id("bench_row_\\(row.key)")
                }
            }
        }.fillWidth()
    }.fillWidth().fillHeight().contentInsets(top: chrome.top, bottom: chrome.bottom).id("feed\\(tab)")
}

BenchFeed(tab: 0, rows: rows, chrome: chrome, hover: hover)
"""

private let benchWords = ["Telegram", "channel", "posted", "a", "new", "update", "about", "the", "markets", "today", "and", "weather", "in", "Dubai", "with", "photos", "from", "the", "event", "last", "night"]

func rowsBenchRecord(key: Int, revision: Int) -> Value {
    var text = ""
    for i in 0..<(12 + key % 30) {
        if i > 0 { text += " " }
        text += benchWords[(key * 7 + i * 3) % benchWords.count]
    }
    let reactions: [Value] = (0..<(key % 4)).map { i in
        .record(["id": .int(i), "emoji": .string(["👍", "🔥", "❤️", "😂"][i]), "count": .int(10 + key + i), "chosen": .bool(i == 0 && key % 3 == 0)])
    }
    let fields: [String: Value] = [
        "key": .int(key),
        "kind": .string("post"),
        "mode": .string(key % 5 == 0 ? "compact" : "expanded"),
        "height": .double(Double(120 + (key % 7) * 30)),
        "avatar": .record(["name": .string("peer_\(key % 40)"), "color": .string(["#3366cc", "#cc6633", "#33aa66"][key % 3])]),
        "name": .string("Channel \(key % 40)"),
        "time": .string("\(key % 24):\(String(format: "%02d", key % 60))"),
        "author": .record(["id": .int(key % 40), "title": .string("Author \(key % 13)"), "username": .string("author\(key % 13)")]),
        "verified": .bool(key % 4 == 0),
        "text": .string(text),
        "media": key % 3 == 0 ? .record(["color": .string("#99aabb"), "height": .double(Double(80 + key % 5 * 20)), "width": .double(320), "kind": .string("photo")]) : .null,
        "reactions": .list(reactions),
        "views": .int(1000 + key * 13 + revision),
        "forwards": .int(key % 17),
        "comments": .int(key % 9),
        "active": .bool(false),
        "selected": .bool(false),
        "hides": .bool(key % 6 == 0),
        "leading": .list([.record(["id": .string("interesting"), "title": .string("Interesting"), "icon": .string("thumbsup")])]),
        "trailing": .list([.record(["id": .string("notInterested"), "title": .string("Not interested"), "icon": .string("thumbsdown")])]),
        "morph": .record(["duration": .double(0), "mass": .double(1), "stiffness": .double(300), "damping": .double(30)]),
        "fading": .bool(false),
        "fadeAt": .double(0),
        "motion": .record(["fade": .double(0.2)]),
        "link": .string("https://t.me/c\(key % 40)/\(key)"),
        "width": .double(420),
        "pinned": .bool(false),
        "edited": .bool(key % 11 == 0),
        "signature": key % 8 == 0 ? .string("Editor") : .null,
        "x": .null,
    ]
    return .record(LoomRecord(fields))
}

private func benchMedian(_ xs: [Double]) -> Double {
    let s = xs.sorted()
    return s.isEmpty ? 0 : s[s.count / 2]
}

func rowsBench(count: Int, iterations: Int, variant: String) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let size = NSSize(width: 420, height: 900)
    let derived = variant.hasPrefix("let")
    let detail = """
            VStack(spacing: 2, alignment: .leading) {
                Text("\\(row.name) · \\(row.link)").font(size: 12).color(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    Text(row.edited ? "edited" : "views").font(size: 11)
                    Text("\\(row.forwards + row.comments)").font(size: 11).color(row.verified ? .accent : .secondary)
                    Rect().fill(row.avatar.color).frame(width: 8, height: 8).cornerRadius(4)
                }
            }.opacity(row.hides ? 0.8 : 1)
    """
    let source = rowsBenchSource
        .replacingOccurrences(of: "DETAILS", with: variant.hasSuffix("heavy") ? Array(repeating: detail, count: 6).joined(separator: "\n") : "")
        .replacingOccurrences(of: "LETLINE", with: derived ? "let shown = filter(rows, r => r.kind != \"hidden\")" : "")
        .replacingOccurrences(of: "ITEMS", with: derived ? "shown" : "rows")
    let document = try! LoomCompiler.compile(source)
    print("variant \(derived ? "let (rows derived in the document)" : "inline (rows straight from the slot)")\(variant.hasSuffix("heavy") ? ", heavy rows" : "")")
    let records = (0..<count).map { rowsBenchRecord(key: $0, revision: 0) }

    func makeView() -> (NSWindow, LoomView) {
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: document, theme: .light, frame: NSRect(origin: .zero, size: size), trust: .app)
        window.contentView = view
        view.runtime.rowHeightHint = { _, row in
            guard case let .record(r) = row, let h = r["height"]?.asDouble else { return nil }
            return CGFloat(h)
        }
        window.orderFrontRegardless()
        view.updateNow()
        CATransaction.flush()
        return (window, view)
    }

    func instructions() -> Double { Double(LoomBenchCounters.counters()?.instructions ?? 0) }
    var populateInstructions: [Double] = []
    var populate: [Double] = [], populateFlush: [Double] = [], populateLayout: [Double] = [], populateRender: [Double] = [], populateCommit: [Double] = []
    var populateEvaluations = 0, populateElements = 0, populateRealized = 0, populateMeasures = 0
    for _ in 0..<iterations {
        let (window, view) = makeView()
        let evaluations = view.runtime.stats.evaluations
        let measures = view.metrics.measures
        CATransaction.begin()
        let i0 = instructions()
        let t0 = CACurrentMediaTime()
        view.runtime.set("rows", .list(records))
        view.updateNow()
        let t1 = CACurrentMediaTime()
        populateInstructions.append(instructions() - i0)
        CATransaction.commit()
        let t2 = CACurrentMediaTime()
        populate.append((t1 - t0) * 1000)
        populateCommit.append((t2 - t1) * 1000)
        populateFlush.append(view.metrics.lastFlush)
        populateLayout.append(view.metrics.lastLayout)
        populateRender.append(view.metrics.lastRender)
        populateEvaluations = view.runtime.stats.evaluations - evaluations
        populateElements = view.runtime.liveElements
        populateRealized = view.runtime.lazyForEaches.first?.children.count ?? 0
        populateMeasures = view.metrics.measures - measures
        window.close()
    }
    let p = benchMedian(populate)
    print(String(format: "rows x%d first population: %.2f M instructions (%.0f per record)", count, benchMedian(populateInstructions) / 1e6, benchMedian(populateInstructions) / Double(count)))
    print(String(format: "rows x%d first population: %.3f ms (%.2f µs/record), flush %.3f, layout %.3f, render %.3f, commit %.3f; evaluations %d, elements %d, realized rows %d, measures %d",
                 count, p, p * 1000 / Double(count), benchMedian(populateFlush), benchMedian(populateLayout), benchMedian(populateRender), benchMedian(populateCommit), populateEvaluations, populateElements, populateRealized, populateMeasures))

    let (window, view) = makeView()
    view.runtime.set("rows", .list(records))
    view.updateNow()
    CATransaction.flush()
    let idleBefore = view.metrics
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    let idle = view.metrics
    print(String(format: "rows x%d idle prefetch after the first population: %d passes, %.3f ms (realize %.3f, layout %.3f, render %.3f), realized rows %d",
                 count, idle.idlePasses - idleBefore.idlePasses, idle.idleWork - idleBefore.idleWork, idle.idleRealize - idleBefore.idleRealize,
                 idle.idleLayout - idleBefore.idleLayout, idle.idleRender - idleBefore.idleRender, view.runtime.lazyForEaches.first?.children.count ?? 0))
    var current = records
    func change(_ label: String, _ indices: () -> [Int]) {
        var counts: [Double] = []
        var times: [Double] = [], flush: [Double] = [], layout: [Double] = [], render: [Double] = []
        var evaluations = 0, rowUpdates = 0
        for revision in 1...max(1, iterations * 4) {
            var next = current.map { $0 }
            for i in indices() { next[i] = rowsBenchRecord(key: i, revision: revision) }
            let e0 = view.runtime.stats.evaluations
            let r0 = view.runtime.stats.rowUpdates
            CATransaction.begin()
            let i0 = instructions()
            let t0 = CACurrentMediaTime()
            view.runtime.set("rows", .list(next))
            view.updateNow()
            let t1 = CACurrentMediaTime()
            counts.append(instructions() - i0)
            CATransaction.commit()
            times.append((t1 - t0) * 1000)
            flush.append(view.metrics.lastFlush)
            layout.append(view.metrics.lastLayout)
            render.append(view.metrics.lastRender)
            evaluations = view.runtime.stats.evaluations - e0
            rowUpdates = view.runtime.stats.rowUpdates - r0
            current = next
        }
        let m = benchMedian(times)
        print(String(format: "rows x%d %@: %.1f k instructions (%.0f per record)", count, label, benchMedian(counts) / 1e3, benchMedian(counts) / Double(count)))
        print(String(format: "rows x%d %@: %.3f ms (%.3f µs/record), flush %.3f, layout %.3f, render %.3f; evaluations %d, row updates %d",
                     count, label, m, m * 1000 / Double(count), benchMedian(flush), benchMedian(layout), benchMedian(render), evaluations, rowUpdates))
    }
    if ProcessInfo.processInfo.environment["LOOM_ROWS_LOOP"] == "populate" {
        let started = CACurrentMediaTime()
        while CACurrentMediaTime() - started < 8 {
            let (window, view) = makeView()
            CATransaction.begin()
            view.runtime.set("rows", .list(records))
            view.updateNow()
            CATransaction.commit()
            window.close()
        }
        exit(0)
    }
    if let loop = ProcessInfo.processInfo.environment["LOOM_ROWS_LOOP"] {
        let index = loop == "visible" ? 2 : count / 2
        let started = CACurrentMediaTime()
        var revision = 1
        while CACurrentMediaTime() - started < 8 {
            var next = current.map { $0 }
            next[index] = rowsBenchRecord(key: index, revision: revision)
            revision += 1
            CATransaction.begin()
            view.runtime.set("rows", .list(next))
            view.updateNow()
            CATransaction.commit()
            current = next
        }
        exit(0)
    }
    change("republish, nothing changed", { [] })
    change("1 visible row changed", { [2] })
    change("1 offscreen row changed", { [count / 2] })
    change("2 distant rows changed", { [2, count - 3] })
    window.close()
    exit(0)
}
