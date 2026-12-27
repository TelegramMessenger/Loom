extension LoomView {
    func applyLayoutDirection() {
        guard turnLayout(rightToLeft: isRightToLeftLayout) else { return }
        redrawAll()
    }
}
