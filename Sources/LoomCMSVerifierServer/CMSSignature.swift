import Foundation
import LoomAssetWire
import LoomWireBytes

public enum LoomCMSSignature {
    private typealias Reader = LoomCMSSignerExtractor

    private struct Certificate {
        let issuer: [UInt8]
        let serial: [UInt8]
        let keyIdentifier: [UInt8]?
        let key: SignatureKey?
    }

    private static let plainData: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01]
    private static let contentType: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x03]
    private static let messageDigest: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x04]
    private static let digestNames: [[UInt8]] = [[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x02, 0x05], [0x2b, 0x0e, 0x03, 0x02, 0x1a]] +
        (1...4).map { [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, $0] }
    private static let keyIdentifier: [UInt8] = [0x55, 0x1d, 0x0e]
    private static let rsaKey: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]
    private static let curveKey: [UInt8] = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]

    public static func verify(_ signature: Data, digest: Data, certificate: Data) -> Bool {
        LoomCMSVerifierInterface.acceptable(signature, digest: digest, certificate: certificate) &&
            verify([UInt8](signature), content: [UInt8](digest), certificate: [UInt8](certificate))
    }

    private static func verify(_ signature: [UInt8], content: [UInt8], certificate: [UInt8]) -> Bool {
        guard let message = Reader.parse(signature),
              message.unsigned?.content.isEmpty != false,
              let digests = Reader.children(signature, of: message.digests, depth: 4)?
                  .map({ $0.tag == 0x30 ? Reader.algorithm(signature, $0, depth: 5) : nil }),
              digests.contains(Reader.sha256), digests.allSatisfy({ $0.map(digestNames.contains) ?? false }),
              embedded(message) == content,
              let key = signerKey(message, certificate: certificate) else { return false }
        let signed: [UInt8]
        if let attributes = message.record.signedAttributes {
            guard attest(message, digest: LoomWireSHA256.digest(content)) else { return false }
            signed = [UInt8](attributes)
        } else {
            signed = content
        }
        let digest = LoomWireSHA256.digest(signed)
        switch (message.record.algorithm, key) {
        case let (.rsaSHA256, .rsa(modulus, exponent)):
            return RSASignature.verify([UInt8](message.record.signature), digest: digest, modulus: modulus, exponent: exponent)
        case let (.ecdsaSHA256, .curve(curve, point)):
            guard let (r, s) = integers([UInt8](message.record.signature)) else { return false }
            return curve.verify(r: r, s: s, digest: digest, point: point)
        default:
            return false
        }
    }

    private static func embedded(_ message: LoomCMSSignerExtractor.Message) -> [UInt8]? {
        let bytes = message.bytes
        guard let fields = Reader.children(bytes, of: message.content, depth: 4), fields.count == 2,
              fields[0].tag == 0x06, Array(bytes[fields[0].content]) == plainData, fields[1].tag == 0xa0,
              let wrapped = Reader.children(bytes, of: fields[1], depth: 5), wrapped.count == 1 else { return nil }
        if wrapped[0].tag == 0x04 { return Array(bytes[wrapped[0].content]) }
        guard wrapped[0].tag == 0x24, let parts = Reader.children(bytes, of: wrapped[0], depth: 6),
              parts.allSatisfy({ $0.tag == 0x04 }) else { return nil }
        return parts.flatMap { bytes[$0.content] }
    }

    private static func signerKey(_ message: LoomCMSSignerExtractor.Message, certificate: [UInt8]) -> SignatureKey? {
        let bytes = message.bytes
        guard message.certificates.count == 1, let embedded = Reader.children(bytes, of: message.certificates[0], depth: 4),
              let pinned = parse(certificate), matches(pinned, message) else { return nil }
        var found = false
        for element in embedded {
            let encoded = Array(bytes[element.start..<element.end])
            if encoded == certificate {
                found = true
            } else {
                guard let other = parse(encoded), !matches(other, message) else { return nil }
            }
        }
        return found ? pinned.key : nil
    }

    private static func matches(_ certificate: Certificate, _ message: LoomCMSSignerExtractor.Message) -> Bool {
        let bytes = message.bytes
        if message.signer.tag == 0x80 { return certificate.keyIdentifier == Array(bytes[message.signer.content]) }
        guard message.signer.tag == 0x30, let name = Reader.children(bytes, of: message.signer, depth: 6), name.count == 2,
              name[0].tag == 0x30, name[1].tag == 0x02 else { return false }
        return Array(bytes[name[0].start..<name[0].end]) == certificate.issuer && Array(bytes[name[1].content]) == certificate.serial
    }

    private static func attest(_ message: LoomCMSSignerExtractor.Message, digest: [UInt8]) -> Bool {
        let bytes = message.bytes
        guard let set = message.attributes, set.minimal, let attributes = Reader.children(bytes, of: set, depth: 6) else { return false }
        var types = 0, digests = 0
        for attribute in attributes {
            guard canonical(bytes, attribute, depth: 0), attribute.tag == 0x30, let parts = Reader.children(bytes, of: attribute, depth: 7), parts.count == 2,
                  parts[0].tag == 0x06, !parts[0].content.isEmpty, parts[1].tag == 0x31, let values = Reader.children(bytes, of: parts[1], depth: 8) else { return false }
            switch Array(bytes[parts[0].content]) {
            case contentType:
                guard values.count == 1, values[0].tag == 0x06, Array(bytes[values[0].content]) == plainData else { return false }
                types += 1
            case messageDigest:
                guard values.count == 1, values[0].tag == 0x04, Array(bytes[values[0].content]) == digest else { return false }
                digests += 1
            default:
                break
            }
        }
        return types == 1 && digests == 1
    }

    private static func canonical(_ bytes: [UInt8], _ element: LoomCMSSignerExtractor.Element, depth: Int) -> Bool {
        guard element.minimal else { return false }
        guard element.tag & 0x20 != 0 else { return true }
        return Reader.children(bytes, of: element, depth: depth + 1)?.allSatisfy { canonical(bytes, $0, depth: depth + 1) } ?? false
    }

    private static func parse(_ bytes: [UInt8]) -> Certificate? {
        guard let root = Reader.element(bytes, at: 0, depth: 0), root.tag == 0x30, root.end == bytes.count,
              let parts = Reader.children(bytes, of: root, depth: 1), parts.map(\.tag) == [0x30, 0x30, 0x03],
              var fields = Reader.children(bytes, of: parts[0], depth: 2) else { return nil }
        if fields.first?.tag == 0xa0 { fields.removeFirst() }
        guard fields.count >= 6, fields[0].tag == 0x02, fields[2].tag == 0x30, fields[5].tag == 0x30 else { return nil }
        let extensions = fields.dropFirst(6).first { $0.tag == 0xa3 }
        return Certificate(issuer: Array(bytes[fields[2].start..<fields[2].end]), serial: Array(bytes[fields[0].content]),
                           keyIdentifier: extensions.flatMap { identifier(bytes, $0) }, key: key(bytes, fields[5]))
    }

    private static func identifier(_ bytes: [UInt8], _ extensions: LoomCMSSignerExtractor.Element) -> [UInt8]? {
        guard let wrapped = Reader.children(bytes, of: extensions, depth: 3), wrapped.count == 1,
              let list = Reader.children(bytes, of: wrapped[0], depth: 4) else { return nil }
        for item in list {
            guard let parts = Reader.children(bytes, of: item, depth: 5), let name = parts.first, let value = parts.last,
                  name.tag == 0x06, Array(bytes[name.content]) == keyIdentifier, value.tag == 0x04,
                  let inner = Reader.element(bytes, at: value.content.lowerBound, depth: 6),
                  inner.tag == 0x04, inner.end == value.content.upperBound else { continue }
            return Array(bytes[inner.content])
        }
        return nil
    }

    private static func key(_ bytes: [UInt8], _ info: LoomCMSSignerExtractor.Element) -> SignatureKey? {
        guard let parts = Reader.children(bytes, of: info, depth: 3), parts.count == 2, parts[0].tag == 0x30, parts[1].tag == 0x03,
              let algorithm = Reader.children(bytes, of: parts[0], depth: 4), (1...2).contains(algorithm.count), algorithm[0].tag == 0x06,
              bytes[parts[1].content].first == 0 else { return nil }
        let value = Array(bytes[parts[1].content].dropFirst())
        switch Array(bytes[algorithm[0].content]) {
        case rsaKey:
            guard algorithm.count == 1 || (algorithm[1].tag == 0x05 && algorithm[1].content.isEmpty), let (modulus, exponent) = integers(value) else { return nil }
            return .rsa(modulus: modulus, exponent: exponent)
        case curveKey:
            guard algorithm.count == 2, algorithm[1].tag == 0x06, let curve = SignatureCurve.named(Array(bytes[algorithm[1].content])) else { return nil }
            return .curve(curve, point: value)
        default:
            return nil
        }
    }

    static func integers(_ bytes: [UInt8]) -> ([UInt8], [UInt8])? {
        guard let root = Reader.element(bytes, at: 0, depth: 0), root.tag == 0x30, root.minimal, root.end == bytes.count,
              let parts = Reader.children(bytes, of: root, depth: 1), parts.count == 2,
              let first = unsigned(bytes, parts[0]), let second = unsigned(bytes, parts[1]) else { return nil }
        return (first, second)
    }

    private static func unsigned(_ bytes: [UInt8], _ element: LoomCMSSignerExtractor.Element) -> [UInt8]? {
        let value = bytes[element.content]
        guard element.tag == 0x02, element.minimal, let first = value.first, first < 0x80 else { return nil }
        guard first == 0, value.count > 1 else { return Array(value) }
        return value[value.startIndex + 1] >= 0x80 ? Array(value.dropFirst()) : nil
    }
}
