import Foundation
import LoomCore

protocol LoomCaptureNode: AnyObject {
    associatedtype CaptureChild: LoomCaptureNode where CaptureChild.CaptureChild == CaptureChild
    var isHidden: Bool { get }
    var bounds: CGRect { get }
    var masksToBounds: Bool { get }
    var captureChildren: [CaptureChild] { get }
    func captureClip(_ clip: CGRect, for child: CaptureChild) -> CGRect
}

extension LoomCaptureTraversal {
    func excludes<Node: LoomCaptureNode>(_ child: Node.CaptureChild, in parent: Node, clip: CGRect?) -> (skip: Bool, clip: CGRect?) {
        excludes(id: ObjectIdentifier(child), isHidden: child.isHidden, bounds: child.bounds, masksToBounds: child.masksToBounds,
                 hasSublayers: !child.captureChildren.isEmpty, localClip: clip.map { parent.captureClip($0, for: child) })
    }

    mutating func copyChildren<Node: LoomCaptureNode, Copy>(of parent: Node, _ copy: (Node.CaptureChild, inout LoomCaptureTraversal) -> Copy?) -> [Copy] {
        recordCopied()
        let clip = self.clip
        var copies: [Copy] = []
        for child in parent.captureChildren {
            if shouldStop(at: ObjectIdentifier(child)) { break }
            let check = excludes(child, in: parent, clip: clip)
            if check.skip { continue }
            self.clip = check.clip
            if let made = copy(child, &self) { copies.append(made) }
            self.clip = clip
        }
        return copies
    }
}
