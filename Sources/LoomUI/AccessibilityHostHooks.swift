import Foundation
import CoreGraphics
import LoomCore
import LoomPlatform

public enum LoomAccessibilityScrollDirection: Equatable, Hashable {
    case up
    case down
    case left
    case right
    case next
    case previous
}

#if os(iOS)
struct LoomTrackedInvertNative {
    weak var view: UIView?
    let original: Bool
}

struct LoomInvertClipKey: Hashable {
    let scroll: ObjectIdentifier
    let plane: UInt8
}
#endif

final class LoomAccessibilityHostHooksState {
    var traitsRaw: ((Element) -> UInt64?)?
    var duplicatePrefix = true
    var automaticShowMenuAction = true
    var onFocus: ((Element) -> Bool)?
    var scrollHandler: ((Element, LoomAccessibilityScrollDirection) -> Bool)?
    var postsStructuralLayoutChange = true
    var exposureBand: CGFloat?
    var onStructuralLayoutChangePost: (() -> Void)?
    #if os(iOS)
    var invertExemptionViews: [ObjectIdentifier: LoomInvertExemptionView] = [:]
    var invertClipViews: [LoomInvertClipKey: LoomInvertExemptionClipView] = [:]
    var nativeInvertDefaults: [ObjectIdentifier: LoomTrackedInvertNative] = [:]
    var invertObserver: NSObjectProtocol?
    var invertScrollObserverID: Int?

    var hasActiveInvertExemptions: Bool {
        !invertExemptionViews.isEmpty || !invertClipViews.isEmpty || !nativeInvertDefaults.isEmpty || invertObserver != nil || invertScrollObserverID != nil
    }

    deinit {
        if let invertObserver {
            NotificationCenter.default.removeObserver(invertObserver)
        }
    }
    #endif
}

extension LoomView {
    func ensureAccessibilityHooks() -> LoomAccessibilityHostHooksState {
        if let existing = accessibilityHooks { return existing }
        let created = LoomAccessibilityHostHooksState()
        accessibilityHooks = created
        return created
    }

    public var accessibilityTraitsRaw: ((Element) -> UInt64?)? {
        get { accessibilityHooks?.traitsRaw }
        set {
            if newValue == nil, accessibilityHooks == nil { return }
            ensureAccessibilityHooks().traitsRaw = newValue
            invalidateAccessibilityCollection()
        }
    }

    public var accessibilityDuplicatePrefix: Bool {
        get { accessibilityHooks?.duplicatePrefix ?? true }
        set {
            if newValue, accessibilityHooks == nil { return }
            let state = ensureAccessibilityHooks()
            guard state.duplicatePrefix != newValue else { return }
            state.duplicatePrefix = newValue
            invalidateAccessibilityCollection()
        }
    }

    public var automaticShowMenuAction: Bool {
        get { accessibilityHooks?.automaticShowMenuAction ?? true }
        set {
            if newValue, accessibilityHooks == nil { return }
            let state = ensureAccessibilityHooks()
            guard state.automaticShowMenuAction != newValue else { return }
            state.automaticShowMenuAction = newValue
            invalidateAccessibilityCollection()
        }
    }

    public var onAccessibilityFocus: ((Element) -> Bool)? {
        get { accessibilityHooks?.onFocus }
        set {
            if newValue == nil, accessibilityHooks == nil { return }
            ensureAccessibilityHooks().onFocus = newValue
        }
    }

    public var accessibilityScrollHandler: ((Element, LoomAccessibilityScrollDirection) -> Bool)? {
        get { accessibilityHooks?.scrollHandler }
        set {
            if newValue == nil, accessibilityHooks == nil { return }
            ensureAccessibilityHooks().scrollHandler = newValue
        }
    }

    public var postsStructuralLayoutChange: Bool {
        get { accessibilityHooks?.postsStructuralLayoutChange ?? true }
        set {
            if newValue, accessibilityHooks == nil { return }
            ensureAccessibilityHooks().postsStructuralLayoutChange = newValue
        }
    }

    public var accessibilityExposureBand: CGFloat? {
        get { accessibilityHooks?.exposureBand }
        set {
            let sanitized = newValue.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            if sanitized == nil, accessibilityHooks == nil { return }
            let state = ensureAccessibilityHooks()
            guard state.exposureBand != sanitized else { return }
            state.exposureBand = sanitized
            invalidateAccessibilityCollection()
        }
    }

    var onStructuralLayoutChangePost: (() -> Void)? {
        get { accessibilityHooks?.onStructuralLayoutChangePost }
        set {
            if newValue == nil, accessibilityHooks == nil { return }
            ensureAccessibilityHooks().onStructuralLayoutChangePost = newValue
        }
    }

    var validAccessibilityExposureBand: CGFloat? {
        guard let band = accessibilityHooks?.exposureBand,
              band.isFinite, band >= 0 else { return nil }
        return band
    }

    func resolvedAccessibilityTraitsRaw(for element: Element) -> UInt64? {
        accessibilityHooks?.traitsRaw?(element)
    }

    func handleAccessibilityFocus(_ element: Element) -> Bool {
        accessibilityHooks?.onFocus?(element) == true
    }

    func finishAccessibilityUpdate(structural: Bool) {
        #if os(iOS)
        if runtime.hasInvertExemptions || accessibilityHooks?.hasActiveInvertExemptions == true {
            syncInvertExemptionsIfNeeded()
        }
        #endif
        guard accessibilityHooks?.postsStructuralLayoutChange ?? true, structural, !accessibilityNodes.isEmpty else { return }
        accessibilityHooks?.onStructuralLayoutChangePost?()
        postAccessibilityLayoutChange()
    }
}
