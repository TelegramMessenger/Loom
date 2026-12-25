import Foundation
import LoomAssetWire
import LoomWireBytes

public enum LoomCMSSignature {
    private typealias Reader = LoomCMSSignerExtractor

    private struct Certificate {
        let issuer: Range<Int>
        let serial: Range<Int>
        let keyIdentifier: Range<Int>?
        let publicKeyInfo: Reader.Element
    }

    private enum KeyReference {
        case rsa(modulus: Range<Int>, exponent: Range<Int>)
        case curve(SignatureCurve, point: Range<Int>)
    }

    private static let plainData: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01]
    private static let contentType: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x03]
    private static let messageDigest: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x04]
    private static let md5: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x02, 0x05]
    private static let sha1: [UInt8] = [0x2b, 0x0e, 0x03, 0x02, 0x1a]
    private static let sha2Prefix: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02]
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
              digestsValid(signature, message.digests),
              embeddedMatches(message, content),
              let key = signerKey(message, certificate: certificate) else { return false }
        let digest: [UInt8]
        if let set = message.attributes {
            guard attest(message, digest: LoomWireSHA256.digest(content)) else { return false }
            var signed = Array(signature[set.start..<set.end])
            signed[0] = 0x31
            digest = LoomWireSHA256.digest(signed)
        } else {
            digest = LoomWireSHA256.digest(content)
        }
        switch (message.algorithm, key) {
        case let (.rsaSHA256, .rsa(modulus, exponent)):
            return RSASignature.verify(signature[message.signature], digest: digest, modulus: certificate[modulus], exponent: certificate[exponent])
        case let (.ecdsaSHA256, .curve(curve, point)):
            guard let (r, s) = integerRanges(signature, in: message.signature) else { return false }
            return curve.verify(r: signature[r], s: signature[s], digest: digest, point: certificate[point])
        default:
            return false
        }
    }

    private static func digestsValid(_ bytes: [UInt8], _ digests: Reader.Element) -> Bool {
        var hasSHA256 = false
        let ok = Reader.visitChildren(bytes, of: digests, depth: 4) { element in
            guard element.tag == 0x30, let oid = Reader.algorithmRange(bytes, element, depth: 5) else { return false }
            if oid.count == 9 {
                let start = oid.lowerBound
                var prefixMatch = true
                for idx in 0..<8 where bytes[start &+ idx] != sha2Prefix[idx] { prefixMatch = false; break }
                if prefixMatch {
                    let last = bytes[start &+ 8]
                    if last == 1 { hasSHA256 = true; return true }
                    if (2...4).contains(last) { return true }
                }
            }
            return Reader.matches(bytes, oid, md5) || Reader.matches(bytes, oid, sha1)
        }
        return ok && hasSHA256
    }

    private static func embeddedMatches(_ message: Reader.Message, _ expected: [UInt8]) -> Bool {
        let bytes = message.bytes
        var fieldCount = 0
        var f0: Reader.Element?
        var f1: Reader.Element?
        guard Reader.visitChildren(bytes, of: message.content, depth: 4, { child in
            if fieldCount == 0 { f0 = child }
            else if fieldCount == 1 { f1 = child }
            else { return false }
            fieldCount &+= 1
            return true
        }), fieldCount == 2, let first = f0, let second = f1,
              first.tag == 0x06, Reader.matches(bytes, first.content, plainData), second.tag == 0xa0 else { return false }

        var wrappedCount = 0
        var wrapped0: Reader.Element?
        guard Reader.visitChildren(bytes, of: second, depth: 5, { child in
            guard wrappedCount == 0 else { return false }
            wrapped0 = child
            wrappedCount = 1
            return true
        }), wrappedCount == 1, let inner = wrapped0 else { return false }

        if inner.tag == 0x04 {
            return Reader.matches(bytes, inner.content, expected)
        }
        guard inner.tag == 0x24 else { return false }
        var offset = 0
        let expectedCount = expected.count
        let ok = Reader.visitChildren(bytes, of: inner, depth: 6) { part in
            guard part.tag == 0x04 else { return false }
            let partLen = part.content.count
            guard offset + partLen <= expectedCount else { return false }
            let start = part.content.lowerBound
            for index in 0..<partLen where bytes[start &+ index] != expected[offset &+ index] { return false }
            offset &+= partLen
            return true
        }
        return ok && offset == expectedCount
    }

    private static func signerKey(_ message: Reader.Message, certificate: [UInt8]) -> KeyReference? {
        let bytes = message.bytes
        guard let bag = message.certificates,
              let pinned = parse(certificate, in: 0..<certificate.count),
              matches(pinned, certificate, message) else { return nil }
        var found = false
        let ok = Reader.visitChildren(bytes, of: bag, depth: 4) { element in
            let range = element.start..<element.end
            if Reader.equalRanges(bytes, range, certificate, 0..<certificate.count) {
                found = true
                return true
            }
            guard let other = parse(bytes, in: range), !matches(other, bytes, message) else { return false }
            return true
        }
        guard ok, found else { return nil }
        return key(certificate, pinned.publicKeyInfo)
    }

    private static func matches(_ certificate: Certificate, _ certBytes: [UInt8], _ message: Reader.Message) -> Bool {
        let bytes = message.bytes
        if message.signer.tag == 0x80 {
            guard let keyId = certificate.keyIdentifier else { return false }
            return Reader.equalRanges(certBytes, keyId, bytes, message.signer.content)
        }
        guard message.signer.tag == 0x30 else { return false }
        var count = 0
        var n0: Reader.Element?
        var n1: Reader.Element?
        guard Reader.visitChildren(bytes, of: message.signer, depth: 6, { child in
            if count == 0 { n0 = child }
            else if count == 1 { n1 = child }
            else { return false }
            count &+= 1
            return true
        }), count == 2, let issuer = n0, let serial = n1, issuer.tag == 0x30, serial.tag == 0x02 else { return false }
        return Reader.equalRanges(bytes, issuer.start..<issuer.end, certBytes, certificate.issuer) &&
            Reader.equalRanges(bytes, serial.content, certBytes, certificate.serial)
    }

    private static func attest(_ message: Reader.Message, digest: [UInt8]) -> Bool {
        let bytes = message.bytes
        guard let set = message.attributes, set.minimal else { return false }
        var types = 0
        var digests = 0
        let ok = Reader.visitChildren(bytes, of: set, depth: 6) { attribute in
            guard canonical(bytes, attribute, depth: 0), attribute.tag == 0x30 else { return false }
            var partCount = 0
            var p0: Reader.Element?
            var p1: Reader.Element?
            guard Reader.visitChildren(bytes, of: attribute, depth: 7, { part in
                if partCount == 0 { p0 = part }
                else if partCount == 1 { p1 = part }
                else { return false }
                partCount &+= 1
                return true
            }), partCount == 2, let oid = p0, let valueSet = p1,
                  oid.tag == 0x06, !oid.content.isEmpty, valueSet.tag == 0x31 else { return false }
            if Reader.matches(bytes, oid.content, contentType) {
                var valueCount = 0
                var v0: Reader.Element?
                guard Reader.visitChildren(bytes, of: valueSet, depth: 8, { val in
                    guard valueCount == 0 else { return false }
                    v0 = val
                    valueCount = 1
                    return true
                }), valueCount == 1, let first = v0, first.tag == 0x06, Reader.matches(bytes, first.content, plainData) else { return false }
                types &+= 1
                return true
            }
            if Reader.matches(bytes, oid.content, messageDigest) {
                var valueCount = 0
                var v0: Reader.Element?
                guard Reader.visitChildren(bytes, of: valueSet, depth: 8, { val in
                    guard valueCount == 0 else { return false }
                    v0 = val
                    valueCount = 1
                    return true
                }), valueCount == 1, let first = v0, first.tag == 0x04, Reader.matches(bytes, first.content, digest) else { return false }
                digests &+= 1
                return true
            }
            return Reader.validateChildren(bytes, of: valueSet, depth: 8)
        }
        return ok && types == 1 && digests == 1
    }

    private static func canonical(_ bytes: [UInt8], _ element: Reader.Element, depth: Int) -> Bool {
        guard element.minimal else { return false }
        guard element.tag & 0x20 != 0 else { return true }
        return Reader.visitChildren(bytes, of: element, depth: depth &+ 1) { canonical(bytes, $0, depth: depth &+ 1) }
    }

    private static func parse(_ bytes: [UInt8], in range: Range<Int>) -> Certificate? {
        guard let root = Reader.element(bytes, at: range.lowerBound, limit: range.upperBound, depth: 0),
              root.tag == 0x30, root.end == range.upperBound else { return nil }
        var partCount = 0
        var tbs: Reader.Element?
        guard Reader.visitChildren(bytes, of: root, depth: 1, { part in
            switch partCount {
            case 0:
                guard part.tag == 0x30 else { return false }
                tbs = part
            case 1:
                guard part.tag == 0x30 else { return false }
            case 2:
                guard part.tag == 0x03 else { return false }
            default:
                return false
            }
            partCount &+= 1
            return true
        }), partCount == 3, let tbsCert = tbs else { return nil }

        var rawIndex = 0
        var logicalIndex = 0
        var serial: Range<Int>?
        var issuer: Range<Int>?
        var publicKeyInfo: Reader.Element?
        var extensions: Reader.Element?
        guard Reader.visitChildren(bytes, of: tbsCert, depth: 2, { field in
            if rawIndex == 0 && field.tag == 0xa0 {
                rawIndex = 1
                return true
            }
            rawIndex &+= 1
            switch logicalIndex {
            case 0:
                guard field.tag == 0x02 else { return false }
                serial = field.content
            case 2:
                guard field.tag == 0x30 else { return false }
                issuer = field.start..<field.end
            case 5:
                guard field.tag == 0x30 else { return false }
                publicKeyInfo = field
            default:
                if logicalIndex >= 6 && extensions == nil && field.tag == 0xa3 {
                    extensions = field
                }
            }
            logicalIndex &+= 1
            return true
        }), logicalIndex >= 6, let serialRange = serial, let issuerRange = issuer, let spki = publicKeyInfo else { return nil }

        return Certificate(issuer: issuerRange, serial: serialRange,
                           keyIdentifier: extensions.flatMap { identifier(bytes, $0) }, publicKeyInfo: spki)
    }

    private static func identifier(_ bytes: [UInt8], _ extensions: Reader.Element) -> Range<Int>? {
        var wrapCount = 0
        var wrapped0: Reader.Element?
        guard Reader.visitChildren(bytes, of: extensions, depth: 3, { child in
            guard wrapCount == 0 else { return false }
            wrapped0 = child
            wrapCount = 1
            return true
        }), wrapCount == 1, let listElement = wrapped0 else { return nil }

        var found: Range<Int>?
        let ok = Reader.visitChildren(bytes, of: listElement, depth: 4) { item in
            guard found == nil else { return true }
            var first: Reader.Element?
            var last: Reader.Element?
            guard Reader.visitChildren(bytes, of: item, depth: 5, { part in
                if first == nil { first = part }
                last = part
                return true
            }), let name = first, let value = last,
                  name.tag == 0x06, Reader.matches(bytes, name.content, keyIdentifier), value.tag == 0x04,
                  let inner = Reader.element(bytes, at: value.content.lowerBound, limit: value.content.upperBound, depth: 6),
                  inner.tag == 0x04, inner.end == value.content.upperBound else { return true }
            found = inner.content
            return true
        }
        return ok ? found : nil
    }

    private static func key(_ bytes: [UInt8], _ info: Reader.Element) -> KeyReference? {
        var partCount = 0
        var p0: Reader.Element?
        var p1: Reader.Element?
        guard Reader.visitChildren(bytes, of: info, depth: 3, { part in
            if partCount == 0 { p0 = part }
            else if partCount == 1 { p1 = part }
            else { return false }
            partCount &+= 1
            return true
        }), partCount == 2, let algSeq = p0, let bitString = p1, algSeq.tag == 0x30, bitString.tag == 0x03,
              !bitString.content.isEmpty, bytes[bitString.content.lowerBound] == 0 else { return nil }

        var algCount = 0
        var a0: Reader.Element?
        var a1: Reader.Element?
        guard Reader.visitChildren(bytes, of: algSeq, depth: 4, { part in
            if algCount == 0 { a0 = part }
            else if algCount == 1 { a1 = part }
            else { return false }
            algCount &+= 1
            return true
        }), algCount >= 1, let algOid = a0, algOid.tag == 0x06 else { return nil }

        let keyRange = (bitString.content.lowerBound &+ 1)..<bitString.content.upperBound
        if Reader.matches(bytes, algOid.content, rsaKey) {
            guard algCount == 1 || (a1?.tag == 0x05 && a1?.content.isEmpty == true),
                  let (modulus, exponent) = integerRanges(bytes, in: keyRange) else { return nil }
            return .rsa(modulus: modulus, exponent: exponent)
        }
        if Reader.matches(bytes, algOid.content, curveKey) {
            guard algCount == 2, let param = a1, param.tag == 0x06,
                  let curve = SignatureCurve.named(bytes, range: param.content) else { return nil }
            return .curve(curve, point: keyRange)
        }
        return nil
    }

    static func integers(_ bytes: [UInt8]) -> ([UInt8], [UInt8])? {
        guard let (first, second) = integerRanges(bytes, in: 0..<bytes.count) else { return nil }
        return (Array(bytes[first]), Array(bytes[second]))
    }

    private static func integerRanges(_ bytes: [UInt8], in range: Range<Int>) -> (Range<Int>, Range<Int>)? {
        guard let root = Reader.element(bytes, at: range.lowerBound, limit: range.upperBound, depth: 0),
              root.tag == 0x30, root.minimal, root.end == range.upperBound else { return nil }
        var count = 0
        var p0: Reader.Element?
        var p1: Reader.Element?
        guard Reader.visitChildren(bytes, of: root, depth: 1, { part in
            if count == 0 { p0 = part }
            else if count == 1 { p1 = part }
            else { return false }
            count &+= 1
            return true
        }), count == 2, let firstElem = p0, let secondElem = p1,
              let first = unsignedRange(bytes, firstElem), let second = unsignedRange(bytes, secondElem) else { return nil }
        return (first, second)
    }

    private static func unsignedRange(_ bytes: [UInt8], _ element: Reader.Element) -> Range<Int>? {
        let range = element.content
        guard element.tag == 0x02, element.minimal, !range.isEmpty else { return nil }
        let first = bytes[range.lowerBound]
        guard first < 0x80 else { return nil }
        guard first == 0, range.count > 1 else { return range }
        let next = range.lowerBound &+ 1
        return bytes[next] >= 0x80 ? next..<range.upperBound : nil
    }
}
