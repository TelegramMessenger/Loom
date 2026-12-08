#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore

package struct LoomTextHostStatus: Equatable {
    package var matches: Bool
    package var resolves: Bool

    package init(matches: Bool, resolves: Bool) {
        self.matches = matches
        self.resolves = resolves
    }
}

package protocol LoomTextHosting: AnyObject {
    var boxKeyCount: Int { get }
    func entryMatches(_ host: HostTextIdentity, paletteIdentity: Int, filterID: AnyHashable?) -> Bool
    func status(_ id: String, existing: HostTextIdentity?, smooth: Bool, font: FontSpec, paletteIdentity: Int, filterID: AnyHashable?) -> LoomTextHostStatus
    func box(_ k: TextKey, id: String, paletteIdentity: Int, filter: (any LoomTextContentFiltering)?, reusing old: TextBox?) -> TextBox?
}
#endif
