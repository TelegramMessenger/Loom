#if DEBUG
import LoomCore

extension LoomView {
    public static func setSignpostSubsystem(_ subsystem: String?) {
        LoomSignposts.setSubsystem(subsystem)
    }
}
#endif
