import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class DocumentCacheTests: XCTestCase {
    static let source = """
    state items = map(range(48), i => ["v": i, "name": "row \\(i)", "on": i % 2 == 0])
    state k = 3
    state title = "Rows"
    func label(item, k) = item.on ? "\\(item.name) on \\(item.v * k + 1)" : "\\(item.name) off"
    func width(item, i, k) = [10 + k, 20 - i % 4][item.v % 3 == 0 ? 0 : 1]
    func fade(item, k) = ["full": 1, "dim": 0.5 + k * 0.01][item.v % 5 == 0 ? "full" : "dim"]
    on bump() { k = k + 1 }
    on rename(t) { title = t }
    VStack(spacing: 2) {
        Text(title).font(size: 15)
        for item, i in items {
            HStack(spacing: 4) {
                Text(label(item, k))
                Rect().frame(width: width(item, i, k), height: 4).opacity(fade(item, k))
            }
        }
    }
    """

    private var savedLimits: (documents: Int, bytes: Int, enabled: Bool)!

    override func setUp() {
        super.setUp()
        savedLimits = (LoomDocumentCache.documentLimit, LoomDocumentCache.byteLimit, LoomDocumentCache.isEnabled)
        LoomDocumentCache.purge()
        LoomDocumentCache.isEnabled = true
    }

    override func tearDown() {
        LoomDocumentCache.purge()
        LoomDocumentCache.documentLimit = savedLimits.documents
        LoomDocumentCache.byteLimit = savedLimits.bytes
        LoomDocumentCache.isEnabled = savedLimits.enabled
        super.tearDown()
    }

    private func document(_ source: String = DocumentCacheTests.source) throws -> Document {
        try Document(data: LoomCompiler.compile(source).encoded())
    }

    private struct Snapshot: Equatable {
        var nodes: [Int32] = []
        var values: [String] = []
        var styles: [Style] = []
        var frames: [CGRect] = []
    }

    private func snapshot(_ runtime: LoomRuntime) -> Snapshot {
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 320, height: 4000))
        var result = Snapshot()
        runtime.root.forEachDescendant {
            _ = $0.alignCode
            result.nodes.append($0.node)
            result.values.append("\($0.values)")
            result.styles.append($0.storedStyle)
            result.frames.append($0.frame)
        }
        return result
    }

    private func run(_ runtime: LoomRuntime, _ steps: [(String, [Value])]) -> [Snapshot] {
        _ = runtime.flush()
        var out = [snapshot(runtime)]
        for (event, args) in steps {
            _ = runtime.handle(event, args)
            _ = runtime.flush()
            out.append(snapshot(runtime))
        }
        return out
    }

    private let steps: [(String, [Value])] = [("bump", []), ("rename", [.string("Renamed")]), ("bump", []), ("bump", [])]

    func testDisablingCacheRejectsAnInFlightPreparation() throws {
        let doc = try document()
        let owner = doc.cacheIdentity
        let pending = LoomPreparedDocument(doc, key: ObjectIdentifier(owner))
        LoomDocumentCache.isEnabled = false
        XCTAssertNil(LoomDocumentCache.registry.register(pending, owner: owner))
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
        LoomDocumentCache.isEnabled = true
        let fresh = try XCTUnwrap(LoomDocumentCache.prepared(doc))
        XCTAssertFalse(fresh === pending)
    }

    func testLaterRuntimesOfADocumentAdoptItsCompiledKernels() throws {
        let doc = try document()
        let first = LoomRuntime(document: doc, trust: .app)
        _ = first.flush()
        XCTAssertEqual(first.adoptedKernels, 0)
        XCTAssertGreaterThan(first.compiledKernelCount, 0)
        let compiled = LoomDocumentCache.statistics
        XCTAssertEqual(compiled.documents, 1)
        XCTAssertGreaterThan(compiled.kernels, 0)
        XCTAssertGreaterThan(compiled.bytes, 0)

        let second = LoomRuntime(document: doc, trust: .app)
        _ = second.flush()
        XCTAssertEqual(second.adoptedKernels, compiled.kernels)
        let after = LoomDocumentCache.statistics
        XCTAssertEqual(after.kernels, compiled.kernels)
        XCTAssertEqual(after.misses, compiled.misses)
        XCTAssertEqual(after.hits - compiled.hits, second.adoptedKernels)
        XCTAssertEqual(after.documents, 1)
    }

    func testAdoptedKernelsGiveTheSameStatesAndOutputAsAnUnsharedRuntime() throws {
        let doc = try document()
        LoomDocumentCache.isEnabled = false
        let reference = run(LoomRuntime(document: doc, trust: .app), steps)
        LoomDocumentCache.isEnabled = true
        let warm = LoomRuntime(document: doc, trust: .app)
        let first = run(warm, steps)
        let adopting = LoomRuntime(document: doc, trust: .app)
        let second = run(adopting, steps)
        XCTAssertGreaterThan(adopting.adoptedKernels, 0)
        XCTAssertEqual(first, reference)
        XCTAssertEqual(second, reference)
        XCTAssertEqual(adopting.slots, warm.slots)
        for trust in [LoomTrust.untrusted, .user] {
            LoomDocumentCache.isEnabled = false
            let plainRuntime = LoomRuntime(document: doc, trust: trust)
            let plain = run(plainRuntime, steps)
            LoomDocumentCache.isEnabled = true
            let sharedRuntime = LoomRuntime(document: doc, trust: trust)
            XCTAssertEqual(run(sharedRuntime, steps), plain, "\(trust)")
            XCTAssertEqual(sharedRuntime.adoptedKernels, 0, "\(trust) runtimes keep the interpreter's warm-up and its step metering")
            XCTAssertEqual(sharedRuntime.stats.evaluations, plainRuntime.stats.evaluations, "\(trust)")
        }
    }

    func testDocumentsCompiledSeparatelyDoNotShare() throws {
        let a = try document()
        let b = try document()
        _ = LoomRuntime(document: a, trust: .app).flush()
        let other = LoomRuntime(document: b, trust: .app)
        _ = other.flush()
        XCTAssertEqual(other.adoptedKernels, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 2)
    }

    func testAChangedDocumentIsANewEntry() throws {
        let doc = try document()
        _ = LoomRuntime(document: doc, trust: .app).flush()
        var edited = doc
        edited.exprs = try document(DocumentCacheTests.source.replacingOccurrences(of: "item.v * k + 1", with: "item.v * k + 2")).exprs
        let reloaded = LoomRuntime(document: edited, trust: .app)
        _ = reloaded.flush()
        XCTAssertEqual(reloaded.adoptedKernels, 0)
        var texts: [String] = []
        reloaded.root.forEachDescendant { texts.append("\($0.values)") }
        XCTAssertTrue(texts.contains { $0.contains("row 2 on 8") })
        var renamed = doc
        renamed.title = "Other"
        let copy = LoomRuntime(document: renamed, trust: .app)
        _ = copy.flush()
        XCTAssertGreaterThan(copy.adoptedKernels, 0)
    }

    func testReleasedDocumentsLeaveTheCache() throws {
        do {
            let doc = try document()
            _ = LoomRuntime(document: doc, trust: .app).flush()
        }
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
        let kept = try document()
        _ = LoomRuntime(document: kept, trust: .app).flush()
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
    }

    func testTheLeastRecentlyUsedDocumentIsEvicted() throws {
        LoomDocumentCache.documentLimit = 2
        let evictions = LoomDocumentCache.statistics.evictions
        let docs = try (0..<3).map { _ in try document() }
        for doc in docs.prefix(2) { _ = LoomRuntime(document: doc, trust: .app).flush() }
        _ = LoomRuntime(document: docs[0], trust: .app).flush()
        _ = LoomRuntime(document: docs[2], trust: .app).flush()
        let stats = LoomDocumentCache.statistics
        XCTAssertEqual(stats.documents, 2)
        XCTAssertEqual(stats.evictions - evictions, 1)
        let evicted = LoomRuntime(document: docs[1], trust: .app)
        _ = evicted.flush()
        XCTAssertEqual(evicted.adoptedKernels, 0)
        let kept = LoomRuntime(document: docs[2], trust: .app)
        _ = kept.flush()
        XCTAssertGreaterThan(kept.adoptedKernels, 0)
    }

    func testOversizedDocumentRespectsByteLimit() throws {
        let doc = try document()
        for limit in [0, 256] {
            LoomDocumentCache.purge()
            LoomDocumentCache.byteLimit = limit
            let runtime = LoomRuntime(document: doc, trust: .app)
            _ = runtime.flush()
            XCTAssertGreaterThan(runtime.compiledKernelCount, 0)
            XCTAssertLessThanOrEqual(LoomDocumentCache.statistics.bytes, limit)
        }
    }

    func testOversizedDocumentPreservesSmallerEntry() throws {
        LoomDocumentCache.byteLimit = 512
        let small = try document("Rect()")
        let cached = try XCTUnwrap(LoomDocumentCache.prepared(small))
        let runtime = LoomRuntime(document: try document(), trust: .app)
        _ = runtime.flush()
        XCTAssertGreaterThan(runtime.compiledKernelCount, 0)
        XCTAssertTrue(LoomDocumentCache.prepared(small) === cached)
    }

    func testTheByteLimitBoundsTheCache() throws {
        let docs = try (0..<3).map { _ in try document() }
        _ = LoomRuntime(document: docs[0], trust: .app).flush()
        let one = LoomDocumentCache.statistics.bytes
        XCTAssertGreaterThan(one, 0)
        LoomDocumentCache.byteLimit = one
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
        LoomDocumentCache.byteLimit = one - 1
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)

        // Kernel array capacities can vary between equivalent documents. Test
        // eviction on insertion without assuming byte-for-byte identical costs.
        let limit = one + one / 2
        LoomDocumentCache.byteLimit = limit
        for doc in docs { _ = LoomRuntime(document: doc, trust: .app).flush() }
        let stats = LoomDocumentCache.statistics
        XCTAssertLessThanOrEqual(stats.bytes, limit)
        XCTAssertEqual(stats.documents, 1)
        LoomDocumentCache.purge()
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
    }

    func testDisabledCacheSharesNothing() throws {
        let doc = try document()
        _ = LoomRuntime(document: doc, trust: .app).flush()
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
        LoomDocumentCache.isEnabled = false
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
        _ = LoomRuntime(document: doc, trust: .app).flush()
        let second = LoomRuntime(document: doc, trust: .app)
        _ = second.flush()
        XCTAssertEqual(second.adoptedKernels, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
    }

    func testThreadsShareOneEntryAndGetTheirOwnKernels() throws {
        let doc = try document()
        let compiles = doc.exprs.indices.filter { doc.exprs[$0].compiles }
        XCTAssertFalse(compiles.isEmpty)
        let lock = NSLock()
        var prepared: [ObjectIdentifier] = []
        var kernels: [[Kernel?]] = []
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            guard let shared = LoomDocumentCache.prepared(doc) else { return }
            let built = compiles.map { shared.kernel($0, doc.exprs, speculate: true) }
            lock.lock()
            prepared.append(ObjectIdentifier(shared))
            kernels.append(built)
            lock.unlock()
        }
        XCTAssertEqual(prepared.count, 8)
        XCTAssertEqual(Set(prepared).count, 1)
        for (j, i) in compiles.enumerated() {
            let ids = kernels.compactMap { $0[j].map(ObjectIdentifier.init) }
            XCTAssertEqual(ids.count, kernels.count, "expr \(i)")
            XCTAssertEqual(Set(ids).count, ids.count, "expr \(i) handed one kernel object to two threads")
        }
        let stats = LoomDocumentCache.statistics
        XCTAssertEqual(stats.documents, 1)
        XCTAssertEqual(stats.kernels + stats.failedKernels, compiles.count)
    }
}
