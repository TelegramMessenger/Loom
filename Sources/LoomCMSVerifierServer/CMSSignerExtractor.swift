import Foundation
import LoomAssetWire

public enum LoomCMSSignerExtractor {
    struct Element {
        let tag: UInt8
        let start: Int
        let content: Range<Int>
        let end: Int
        let definite: Bool
        let minimal: Bool
    }

    struct Message {
        let bytes: [UInt8]
        let digests: Element
        let content: Element
        let certificates: Element?
        let signer: Element
        let attributes: Element?
        let unsigned: Element?
        let algorithm: LoomCMSSignerRecord.Algorithm
        let signature: Range<Int>
    }

    private static let signedData: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02]
    static let sha256: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]
    private static let rsaPlain: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]
    private static let rsaSHA256: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b]
    private static let ecdsa: [UInt8] = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02]
    private static let maximumDepth = 16

    public static func record(_ message: Data) -> LoomCMSSignerRecord? {
        guard let parsed = parse([UInt8](message)) else { return nil }
        var attributes: Data?
        if let set = parsed.attributes {
            var encoded = Array(parsed.bytes[set.start..<set.end])
            encoded[0] = 0x31
            attributes = Data(encoded)
        }
        return LoomCMSSignerRecord(algorithm: parsed.algorithm, signature: Data(parsed.bytes[parsed.signature]), signedAttributes: attributes)
    }

    @inline(__always)
    static func matches(_ bytes: [UInt8], _ range: Range<Int>, _ expected: [UInt8]) -> Bool {
        let count = expected.count
        guard range.count == count else { return false }
        let start = range.lowerBound
        for index in 0..<count where bytes[start &+ index] != expected[index] { return false }
        return true
    }

    @inline(__always)
    static func equalRanges(_ left: [UInt8], _ leftRange: Range<Int>, _ right: [UInt8], _ rightRange: Range<Int>) -> Bool {
        let count = leftRange.count
        guard count == rightRange.count else { return false }
        let a = leftRange.lowerBound
        let b = rightRange.lowerBound
        for index in 0..<count where left[a &+ index] != right[b &+ index] { return false }
        return true
    }

    static func parse(_ bytes: [UInt8]) -> Message? {
        guard bytes.count <= LoomCMSVerifierInterface.maxSignatureBytes,
              let root = element(bytes, at: 0, limit: bytes.count, depth: 0), root.tag == 0x30, root.end == bytes.count else { return nil }

        var topCount = 0
        var top0: Element?
        var top1: Element?
        guard visitChildren(bytes, of: root, depth: 1, { child in
            if topCount == 0 { top0 = child }
            else if topCount == 1 { top1 = child }
            else { return false }
            topCount &+= 1
            return true
        }), topCount == 2, let t0 = top0, let t1 = top1,
              t0.tag == 0x06, matches(bytes, t0.content, signedData), t1.tag == 0xa0 else { return nil }

        var wrappedCount = 0
        var wrapped0: Element?
        guard visitChildren(bytes, of: t1, depth: 2, { child in
            guard wrappedCount == 0 else { return false }
            wrapped0 = child
            wrappedCount = 1
            return true
        }), wrappedCount == 1, let w0 = wrapped0, w0.tag == 0x30 else { return nil }

        var fieldIndex = 0
        var digests: Element?
        var content: Element?
        var certificates: Element?
        var sawCRLs = false
        var signers: Element?
        guard visitChildren(bytes, of: w0, depth: 3, { child in
            if signers != nil { return false }
            switch fieldIndex {
            case 0:
                guard child.tag == 0x02, !child.content.isEmpty else { return false }
            case 1:
                guard child.tag == 0x31 else { return false }
                digests = child
            case 2:
                guard child.tag == 0x30 else { return false }
                content = child
            default:
                if child.tag == 0x31 {
                    signers = child
                } else if child.tag == 0xa0 {
                    guard certificates == nil, !sawCRLs, validateChildren(bytes, of: child, depth: 4) else { return false }
                    certificates = child
                } else if child.tag == 0xa1 {
                    guard !sawCRLs, validateChildren(bytes, of: child, depth: 4) else { return false }
                    sawCRLs = true
                } else {
                    return false
                }
            }
            fieldIndex &+= 1
            return true
        }), let digestSet = digests, let encapContent = content, let signerSet = signers else { return nil }

        var infoCount = 0
        var signerInfoElem: Element?
        guard visitChildren(bytes, of: signerSet, depth: 4, { child in
            guard infoCount == 0 else { return false }
            signerInfoElem = child
            infoCount = 1
            return true
        }), infoCount == 1, let infoParent = signerInfoElem, infoParent.tag == 0x30 else { return nil }

        var step = 0
        var signer: Element?
        var signedAttrs: Element?
        var sigAlgorithm: LoomCMSSignerRecord.Algorithm?
        var sigRange: Range<Int>?
        var unsignedAttrs: Element?
        guard visitChildren(bytes, of: infoParent, depth: 5, { child in
            switch step {
            case 0:
                guard child.tag == 0x02, !child.content.isEmpty else { return false }
                step = 1
            case 1:
                guard child.tag == 0x30 || child.tag == 0x80 || child.tag == 0xa0 else { return false }
                signer = child
                step = 2
            case 2:
                guard child.tag == 0x30, let oid = algorithmRange(bytes, child, depth: 6), matches(bytes, oid, sha256) else { return false }
                step = 3
            case 3:
                if child.tag == 0xa0 {
                    guard child.definite else { return false }
                    signedAttrs = child
                    step = 4
                } else {
                    guard child.tag == 0x30, let oid = algorithmRange(bytes, child, depth: 6) else { return false }
                    if matches(bytes, oid, rsaPlain) || matches(bytes, oid, rsaSHA256) { sigAlgorithm = .rsaSHA256 }
                    else if matches(bytes, oid, ecdsa) { sigAlgorithm = .ecdsaSHA256 }
                    else { return false }
                    step = 5
                }
            case 4:
                guard child.tag == 0x30, let oid = algorithmRange(bytes, child, depth: 6) else { return false }
                if matches(bytes, oid, rsaPlain) || matches(bytes, oid, rsaSHA256) { sigAlgorithm = .rsaSHA256 }
                else if matches(bytes, oid, ecdsa) { sigAlgorithm = .ecdsaSHA256 }
                else { return false }
                step = 5
            case 5:
                guard child.tag == 0x04, child.definite else { return false }
                sigRange = child.content
                step = 6
            case 6:
                guard child.tag == 0xa1 else { return false }
                unsignedAttrs = child
                step = 7
            default:
                return false
            }
            return true
        }), step >= 6, let signerId = signer, let kind = sigAlgorithm, let signature = sigRange else { return nil }

        guard (1...LoomCMSSignerRecord.maxSignatureBytes).contains(signature.count) else { return nil }
        if let set = signedAttrs {
            guard (2...LoomCMSSignerRecord.maxAttributeBytes).contains(set.end - set.start) else { return nil }
        }
        return Message(bytes: bytes, digests: digestSet, content: encapContent, certificates: certificates,
                       signer: signerId, attributes: signedAttrs, unsigned: unsignedAttrs, algorithm: kind, signature: signature)
    }

    static func algorithmRange(_ bytes: [UInt8], _ sequence: Element, depth: Int) -> Range<Int>? {
        var count = 0
        var oid: Range<Int>?
        guard visitChildren(bytes, of: sequence, depth: depth, { child in
            if count == 0 {
                guard child.tag == 0x06, !child.content.isEmpty else { return false }
                oid = child.content
            } else if count == 1 {
                guard child.tag == 0x05, child.content.isEmpty else { return false }
            } else {
                return false
            }
            count &+= 1
            return true
        }), count >= 1 else { return nil }
        return oid
    }

    static func element(_ bytes: [UInt8], at offset: Int, limit: Int, depth: Int) -> Element? {
        guard depth <= maximumDepth, offset + 2 <= limit else { return nil }
        let tag = bytes[offset]
        guard tag & 0x1f != 0x1f else { return nil }
        let first = Int(bytes[offset &+ 1])
        var cursor = offset &+ 2
        if first == 0x80 {
            guard tag & 0x20 != 0 else { return nil }
            var children = cursor
            while true {
                guard children + 2 <= limit else { return nil }
                if bytes[children] == 0, bytes[children &+ 1] == 0 {
                    return Element(tag: tag, start: offset, content: cursor..<children, end: children &+ 2, definite: false, minimal: false)
                }
                guard let child = element(bytes, at: children, limit: limit, depth: depth &+ 1) else { return nil }
                children = child.end
            }
        }
        var length = first
        var minimal = true
        if first > 0x80 {
            let count = first &- 0x80
            guard count <= 3, cursor + count <= limit else { return nil }
            if count == 1 {
                length = Int(bytes[cursor])
                minimal = length >= 0x80
            } else if count == 2 {
                let b0 = Int(bytes[cursor])
                length = b0 << 8 | Int(bytes[cursor &+ 1])
                minimal = b0 != 0
            } else {
                let b0 = Int(bytes[cursor])
                length = b0 << 16 | Int(bytes[cursor &+ 1]) << 8 | Int(bytes[cursor &+ 2])
                minimal = b0 != 0
            }
            cursor &+= count
        }
        guard length <= limit - cursor else { return nil }
        return Element(tag: tag, start: offset, content: cursor..<(cursor &+ length), end: cursor &+ length, definite: true, minimal: minimal)
    }

    @inline(__always)
    static func visitChildren(_ bytes: [UInt8], of parent: Element, depth: Int, _ body: (Element) -> Bool) -> Bool {
        guard parent.tag & 0x20 != 0 else { return false }
        var count = 0
        var cursor = parent.content.lowerBound
        let upper = parent.content.upperBound
        while cursor < upper {
            guard count < 64, let child = element(bytes, at: cursor, limit: upper, depth: depth), child.end <= upper else { return false }
            guard body(child) else { return false }
            count &+= 1
            cursor = child.end
        }
        return true
    }

    @inline(__always)
    static func validateChildren(_ bytes: [UInt8], of parent: Element, depth: Int) -> Bool {
        visitChildren(bytes, of: parent, depth: depth) { _ in true }
    }
}
