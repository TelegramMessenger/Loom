import CLoomBridge
import Foundation
import LoomAssetWire
import LoomBridge

public enum LoomAssetJSONParser {
    public static func parse(_ data: Data, limits: LoomAssetValuePayload.Limits, requiresRecord: Bool,
                             uniqueKeys: Bool = false) throws -> LoomAssetValue {
        try LoomAssetValuePayload.decode(payload(data, limits: limits, requiresRecord: requiresRecord, uniqueKeys: uniqueKeys), limits: limits)
    }

    static func payload(_ data: Data, limits: LoomAssetValuePayload.Limits, requiresRecord: Bool, uniqueKeys: Bool) throws -> Data {
        let bytes = [UInt8](data)
        return Data(try loom_asset_values_json(bytes, bytes.count, limits.bridged, requiresRecord, uniqueKeys).bytes())
    }
}
