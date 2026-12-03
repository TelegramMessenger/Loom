#if os(iOS)
import LoomPlatform

extension LoomView: UIToolTipInteractionDelegate {
    func replaceTooltipRegions(_ removed: ArraySlice<Int>, with rects: [CGRect]) -> [Int] {
        if !rects.isEmpty, !interactions.contains(where: { $0 is UIToolTipInteraction }) {
            let interaction = UIToolTipInteraction()
            interaction.delegate = self
            addInteraction(interaction)
        }
        let first = (tooltipTags.max() ?? 0) + 1
        return rects.indices.map { first + $0 }
    }

    public func toolTipInteraction(_ interaction: UIToolTipInteraction, configurationAt point: CGPoint) -> UIToolTipConfiguration? {
        guard let region = tooltipRegions.last(where: { $0.rect.contains(point) }) else { return nil }
        return UIToolTipConfiguration(toolTip: region.text, in: region.rect)
    }
}
#endif
