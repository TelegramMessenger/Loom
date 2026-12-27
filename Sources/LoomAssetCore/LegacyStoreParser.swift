import CLoomBridge
import Foundation
import LoomAssetWire
import LoomBridge

public enum LoomAssetLegacyStoreParser {
    public static func parse(_ data: Data, blob: Bool, limits: LoomAssetValuePayload.Limits) throws -> LoomAssetValue {
        try LoomAssetValuePayload.decode(payload(data, blob: blob, limits: limits), limits: limits)
    }

    static func payload(_ data: Data, blob: Bool, limits: LoomAssetValuePayload.Limits) throws -> Data {
        let bytes = [UInt8](data)
        return Data(try loom_asset_values_store(bytes, bytes.count, limits.bridged, blob).bytes())
    }
}
