#if os(Windows)
import Foundation
import LoomGeometry

package struct LoomAccessibleTraits: OptionSet, Hashable {
    package let rawValue: UInt32

    package init(rawValue: UInt32) { self.rawValue = rawValue }

    package static let enabled = LoomAccessibleTraits(rawValue: 1 << 0)
    package static let focusable = LoomAccessibleTraits(rawValue: 1 << 1)
    package static let focused = LoomAccessibleTraits(rawValue: 1 << 2)
    package static let selected = LoomAccessibleTraits(rawValue: 1 << 3)
    package static let on = LoomAccessibleTraits(rawValue: 1 << 4)
    package static let secure = LoomAccessibleTraits(rawValue: 1 << 5)
    package static let presses = LoomAccessibleTraits(rawValue: 1 << 6)
    package static let toggles = LoomAccessibleTraits(rawValue: 1 << 7)
    package static let selects = LoomAccessibleTraits(rawValue: 1 << 8)
    package static let hasText = LoomAccessibleTraits(rawValue: 1 << 9)
    package static let edits = LoomAccessibleTraits(rawValue: 1 << 10)
    package static let hasNumber = LoomAccessibleTraits(rawValue: 1 << 11)
    package static let adjusts = LoomAccessibleTraits(rawValue: 1 << 12)
    package static let reveals = LoomAccessibleTraits(rawValue: 1 << 13)
    package static let hasMenu = LoomAccessibleTraits(rawValue: 1 << 14)
    package static let scrolls = LoomAccessibleTraits(rawValue: 1 << 15)
    package static let reads = LoomAccessibleTraits(rawValue: 1 << 16)
}

package struct LoomAccessibleState: Equatable {
    package var role: LoomAccessibilityRole
    package var traits: LoomAccessibleTraits
    package var label: String
    package var text = ""
    package var help = ""
    package var identifier = ""
    package var frame: CGRect
    package var number = 0.0
    package var minimum = 0.0
    package var maximum = 1.0
    package var step = 0.0

    package init(role: LoomAccessibilityRole, traits: LoomAccessibleTraits, label: String, frame: CGRect) {
        self.role = role
        self.traits = traits
        self.label = label
        self.frame = frame
    }
}

package enum LoomAccessibleAction {
    case press
    case focus
    case select
    case reveal
    case showMenu
    case setText(String)
    case setNumber(Double)
    case scrollPages(Double)
    case scrollTo(Double)
}

package enum LoomAccessibleTextUnit {
    case character
    case word
    case line
    case paragraph
}

package enum LoomAccessibleTextQuery {
    case selection
    case caret
    case unit(LoomAccessibleTextUnit, Int)
    case part(NSRange)
    case offset(CGPoint)
    case select(NSRange)
    case reveal(NSRange)
}

package struct LoomAccessibleTextPart {
    package var range: NSRange
    package var frame: CGRect

    package init(_ range: NSRange, frame: CGRect = .zero) {
        self.range = range
        self.frame = frame
    }
}

package enum LoomAccessibleTextChange {
    case selection
    case content
}

package protocol LoomAccessible: LoomPlatformAccessibilityElement {
    var accessibleState: LoomAccessibleState? { get }
    var accessibleNodes: [any LoomAccessible] { get }
    func performAccessible(_ action: LoomAccessibleAction) -> Bool
    func accessibleText(_ query: LoomAccessibleTextQuery) -> LoomAccessibleTextPart?
}

extension LoomAccessible {
    package func accessibleText(_ query: LoomAccessibleTextQuery) -> LoomAccessibleTextPart? { nil }
}

package protocol LoomAccessibleView: LoomCoreView {
    var accessibleNodes: [any LoomAccessible] { get }
    var accessibleFocus: (any LoomAccessible)? { get }
    func accessibleNode(at point: CGPoint) -> (any LoomAccessible)?
}

package protocol LoomAccessibilityLink: AnyObject {
    var isListening: Bool { get }
    func structureChanged()
    func focusChanged()
    func contentChanged()
    func textChanged(_ element: any LoomAccessible, _ change: LoomAccessibleTextChange)
    func menuOpened()
    func menuClosed()
    func menuHighlighted(_ element: (any LoomAccessible)?)
}

package enum LoomScreenReader {
    package static var isRunning: () -> Bool = { false }
}

extension LoomCoreView {
    package var nodesForAccessibility: [any LoomAccessible] {
        guard !isHidden else { return [] }
        return (self as? any LoomAccessibleView)?.accessibleNodes ?? subviews.flatMap(\.nodesForAccessibility)
    }

    package func nodeForAccessibility(at point: CGPoint) -> (any LoomAccessible)? {
        guard !isHidden else { return nil }
        if let view = self as? any LoomAccessibleView { return view.accessibleNode(at: point) }
        for view in subviews.reversed() {
            if let node = view.nodeForAccessibility(at: point) { return node }
        }
        return nil
    }
}
#endif
