import CLoomBridge
import Foundation
import LoomAssetWire
import LoomBridge

public enum LoomCMSSignature {
    public static func verify(_ signature: Data, digest: Data, certificate: Data) -> Bool {
        let (signature, digest, certificate) = ([UInt8](signature), [UInt8](digest), [UInt8](certificate))
        return loom_signatures_verify(signature, signature.count, digest, digest.count, certificate, certificate.count)
    }
}

public enum LoomCMSSignerExtractor {
    public static func record(_ message: Data) -> LoomCMSSignerRecord? {
        let bytes = [UInt8](message)
        return (try? loom_signatures_record(bytes, bytes.count).bytes()).flatMap { LoomCMSSignerRecord.decode(Data($0)) }
    }
}
