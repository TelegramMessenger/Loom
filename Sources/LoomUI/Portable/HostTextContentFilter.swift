import LoomCore

public struct LoomHostTextContentFilter {
    public let id: AnyHashable
    let applyBGRA: (inout [UInt8], Int, Int, Int) -> Void

    public init(id: AnyHashable, applyBGRA: @escaping (inout [UInt8], Int, Int, Int) -> Void) {
        self.id = id
        self.applyBGRA = applyBGRA
    }
}
