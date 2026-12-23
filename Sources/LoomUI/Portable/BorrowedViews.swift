import Foundation

struct BorrowedViews<View: AnyObject, Window: AnyObject> {
    enum Place {
        case content(of: Window)
        case above(View, in: View)
        case bottom(of: View)
        case nowhere
    }

    private struct Loan {
        let view: View
        weak var home: View?
        weak var window: Window?
        let frame: CGRect
        weak var above: View?
    }

    private var loans: [Loan] = []

    var lastFirst: [View] { loans.reversed().map(\.view) }

    func contains(_ view: View) -> Bool { loans.contains { $0.view === view } }

    mutating func borrow(_ view: View, frame: CGRect, home: View?, siblings: [View], window: Window?) {
        guard !contains(view) else { return }
        let index = siblings.firstIndex { $0 === view } ?? 0
        loans.append(Loan(view: view, home: home, window: window, frame: frame, above: index > 0 ? siblings[index - 1] : nil))
    }

    mutating func release(_ view: View) -> Bool { take(view) != nil }

    mutating func giveBack(_ view: View, siblings: (View) -> [View]) -> (place: Place, frame: CGRect)? {
        guard let loan = take(view) else { return nil }
        if let window = loan.window { return (.content(of: window), loan.frame) }
        guard let home = loan.home else { return (.nowhere, loan.frame) }
        guard let above = loan.above, siblings(home).contains(where: { $0 === above }) else { return (.bottom(of: home), loan.frame) }
        return (.above(above, in: home), loan.frame)
    }

    private mutating func take(_ view: View) -> Loan? {
        loans.firstIndex { $0.view === view }.map { loans.remove(at: $0) }
    }
}
