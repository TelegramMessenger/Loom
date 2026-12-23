package enum LoomMenuWindowDismissalPolicy {
    package struct Candidate: Equatable {
        package let isSelf: Bool
        package let isVisible: Bool
        package let canBecomeMain: Bool

        package init(isSelf: Bool, isVisible: Bool, canBecomeMain: Bool) {
            self.isSelf = isSelf
            self.isVisible = isVisible
            self.canBecomeMain = canBecomeMain
        }

        package var isEligible: Bool { !isSelf && isVisible && canBecomeMain }
    }

    package enum MainRestoration: Equatable {
        case previousMain
        case keyWindow
        case none
    }

    package static func restoration(
        tookMain: Bool,
        appActive: Bool,
        currentMainIsSelf: Bool,
        currentMainVisible: Bool,
        previousMain: Candidate?,
        keyWindow: Candidate?
    ) -> MainRestoration {
        guard tookMain, appActive, currentMainIsSelf || !currentMainVisible else { return .none }
        if previousMain?.isEligible == true { return .previousMain }
        if keyWindow?.isEligible == true { return .keyWindow }
        return .none
    }
}
