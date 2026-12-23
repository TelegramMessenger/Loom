import Foundation

public protocol LoomHorizontalScrollConsumer: AnyObject {
    func consumesHorizontalScroll(atWindowPoint windowPoint: CGPoint) -> Bool
}
