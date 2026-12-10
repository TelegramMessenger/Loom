import Foundation
import XCTest
@testable import LoomUICore

private final class Journal {
    var entries: [String] = []

    func take() -> [String] {
        defer { entries = [] }
        return entries
    }
}

private final class Asking: LoomCoreLayer {
    let journal: Journal

    init(_ name: String, _ journal: Journal) {
        self.journal = journal
        super.init()
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        self.name = name
        LoomTransaction.commit()
    }

    override init(layer: Any) {
        journal = (layer as? Asking)?.journal ?? Journal()
        super.init(layer: layer)
    }

    override func action(forKey event: String) -> LoomAction? {
        journal.entries.append("\(name ?? "?").\(event) opacity=\(opacity)")
        return super.action(forKey: event)
    }
}

private final class Recorded: LoomAction {
    let tag: String
    let journal: Journal

    init(_ tag: String, _ journal: Journal) {
        self.tag = tag
        self.journal = journal
    }

    func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {
        journal.entries.append("run \(tag) \(event) opacity=\((object as! LoomCoreLayer).opacity)")
    }
}

private final class Answering: LoomLayerDelegate {
    var answer: LoomAction?
    let journal: Journal

    init(_ journal: Journal) {
        self.journal = journal
    }

    func action(for layer: LoomCoreLayer, forKey event: String) -> LoomAction? {
        journal.entries.append("delegate.\(event)")
        return answer
    }
}

final class LayerTests: XCTestCase {
    private func names(_ layer: LoomCoreLayer) -> String {
        layer.sublayers.map { "[" + $0.map { $0.name ?? "?" }.joined(separator: ",") + "]" } ?? "nil"
    }

    func testTreeEditsFollowCoreAnimation() {
        let journal = Journal()
        let p = Asking("p", journal), q = Asking("q", journal), a = Asking("a", journal), b = Asking("b", journal), c = Asking("c", journal)
        XCTAssertEqual(names(p), "nil")
        p.addSublayer(a)
        p.addSublayer(b)
        XCTAssertEqual(journal.take(), ["p.sublayers opacity=1.0", "p.sublayers opacity=1.0"])
        a.removeFromSuperlayer()
        b.removeFromSuperlayer()
        XCTAssertEqual(names(p), "nil")
        XCTAssertEqual(journal.take().count, 2)
        p.addSublayer(a)
        p.addSublayer(b)
        p.addSublayer(c)
        _ = journal.take()
        p.addSublayer(a)
        XCTAssertEqual(names(p), "[b,c,a]")
        XCTAssertEqual(journal.take(), ["p.sublayers opacity=1.0"])
        q.addSublayer(b)
        XCTAssertEqual(names(p), "[c,a]")
        XCTAssertEqual(names(q), "[b]")
        XCTAssertTrue(b.superlayer === q)
        XCTAssertEqual(journal.take(), ["p.sublayers opacity=1.0", "q.sublayers opacity=1.0"])
        p.insertSublayer(b, at: 0)
        XCTAssertEqual(names(p), "[b,c,a]")
        p.insertSublayer(c, at: 2)
        XCTAssertEqual(names(p), "[b,c,a]")
        p.insertSublayer(q, below: nil)
        XCTAssertEqual(names(p), "[q,b,c,a]")
        q.removeFromSuperlayer()
        p.insertSublayer(q, above: nil)
        XCTAssertEqual(names(p), "[b,c,a,q]")
        p.insertSublayer(a, above: b)
        XCTAssertEqual(names(p), "[b,a,c,q]")
        p.insertSublayer(a, below: q)
        XCTAssertEqual(names(p), "[b,c,a,q]")
        _ = journal.take()
        p.replaceSublayer(b, with: q)
        XCTAssertEqual(names(p), "[q,c,a]")
        XCTAssertNil(b.superlayer)
        XCTAssertEqual(journal.take().count, 2)
        let d = Asking("d", journal)
        p.replaceSublayer(c, with: d)
        XCTAssertEqual(names(p), "[q,d,a]")
        XCTAssertNil(c.superlayer)
        p.sublayers = [b, c]
        XCTAssertEqual(names(p), "[b,c]")
        XCTAssertNil(a.superlayer)
        XCTAssertNil(d.superlayer)
        p.sublayers = nil
        XCTAssertEqual(names(p), "nil")
        XCTAssertNil(b.superlayer)
        p.sublayers = []
        XCTAssertEqual(names(p), "nil")
    }

    func testAMaskBelongsToTheLayerItMasks() {
        let journal = Journal()
        let p = Asking("p", journal), q = Asking("q", journal), m = Asking("m", journal)
        p.mask = m
        XCTAssertTrue(m.superlayer === p)
        XCTAssertEqual(names(p), "nil")
        XCTAssertEqual(journal.take(), ["p.mask opacity=1.0"])
        m.removeFromSuperlayer()
        XCTAssertNil(p.mask)
        XCTAssertNil(m.superlayer)
        XCTAssertEqual(journal.take(), ["p.mask opacity=1.0"])
        p.mask = m
        _ = journal.take()
        q.addSublayer(m)
        XCTAssertNil(p.mask)
        XCTAssertTrue(m.superlayer === q)
        XCTAssertEqual(journal.take(), ["p.mask opacity=1.0", "q.sublayers opacity=1.0"])
    }

    func testActionsAreAskedBeforeTheChangeAndRunAfterIt() {
        let journal = Journal()
        let layer = Asking("l", journal)
        layer.opacity = 0.5
        XCTAssertEqual(journal.take(), ["l.opacity opacity=1.0"])
        layer.opacity = 0.5
        XCTAssertEqual(journal.take(), [])
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        layer.opacity = 0.3
        LoomTransaction.commit()
        XCTAssertEqual(journal.take(), [])
        layer.frame = CGRect(x: 1, y: 2, width: 3, height: 4)
        XCTAssertEqual(journal.take().map { $0.components(separatedBy: " ")[0] }, ["l.position", "l.bounds"])
        layer.actions = ["opacity": Recorded("dict", journal)]
        layer.opacity = 0.9
        XCTAssertEqual(journal.take(), ["l.opacity opacity=0.3", "run dict opacity opacity=0.9"])
        layer.actions = ["opacity": NSNull()]
        layer.opacity = 0.8
        XCTAssertEqual(journal.take(), ["l.opacity opacity=0.9"])
        layer.actions = nil
        layer.style = ["actions": ["opacity": Recorded("style", journal)] as [String: LoomAction]]
        layer.opacity = 0.7
        XCTAssertEqual(journal.take(), ["l.opacity opacity=0.8", "run style opacity opacity=0.7"])
        layer.style = nil
        let delegate = Answering(journal)
        layer.delegate = delegate
        delegate.answer = Recorded("delegate", journal)
        layer.actions = ["opacity": Recorded("dict", journal)]
        layer.opacity = 0.6
        XCTAssertEqual(journal.take(), ["l.opacity opacity=0.7", "delegate.opacity", "run delegate opacity opacity=0.6"])
        delegate.answer = NSNull()
        layer.opacity = 0.5
        XCTAssertEqual(journal.take(), ["l.opacity opacity=0.6", "delegate.opacity"])
        delegate.answer = nil
        layer.opacity = 0.4
        XCTAssertEqual(journal.take(), ["l.opacity opacity=0.5", "delegate.opacity", "run dict opacity opacity=0.4"])
    }

    func testNonGeometryKeysAreAskedUnderCoreAnimationsNames() {
        let journal = Journal()
        let layer = Asking("l", journal)
        layer.anchorPoint = .zero
        layer.zPosition = 1
        layer.isHidden = true
        layer.masksToBounds = true
        layer.isDoubleSided = false
        layer.name = "l"
        XCTAssertEqual(journal.take().map { $0.components(separatedBy: " ")[0] },
                       ["l.anchorPoint", "l.zPosition", "l.hidden", "l.masksToBounds", "l.doubleSided"])
    }
}
