import Foundation

public enum LoomWireBytes {
    public static func text(_ data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        return Data(text.utf8) == data ? text : nil
    }

    @inlinable
    @inline(__always)
    public static func word<Word: FixedWidthInteger & UnsignedInteger>(_ data: Data, at index: Int, as: Word.Type) -> Word {
        var result: Word = 0
        for byte in 0..<MemoryLayout<Word>.size {
            result |= Word(data[index + byte]) << (byte * 8)
        }
        return result
    }

    @available(macOS 10.14.4, *)
    @inlinable
    @inline(__always)
    public static func u32(_ bytes: Span<UInt8>, at index: Int) -> UInt32 {
        #if compiler(>=6.4)
        return UInt32(littleEndian: bytes.bytes.load(fromByteOffset: index, as: UInt32.self))
        #else
        return UInt32(bytes[index])
            | (UInt32(bytes[index + 1]) << 8)
            | (UInt32(bytes[index + 2]) << 16)
            | (UInt32(bytes[index + 3]) << 24)
        #endif
    }

    @available(macOS 10.14.4, *)
    @inlinable
    @inline(__always)
    public static func u16(_ bytes: Span<UInt8>, at index: Int) -> UInt16 {
        #if compiler(>=6.4)
        return UInt16(littleEndian: bytes.bytes.load(fromByteOffset: index, as: UInt16.self))
        #else
        return UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
        #endif
    }

    @inlinable
    public static func words16(_ data: Data, in range: Range<Int>) -> [UInt16] {
        precondition(range.lowerBound >= data.startIndex && range.upperBound <= data.endIndex && range.count % 2 == 0)
        if range.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 2
            var result = [UInt16](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = u16(bytes, at: index &* 2)
            }
            return result
        }
        return fallbackWords(data, in: range, as: UInt16.self) { $0 }
    }

    @inlinable
    public static func words32(_ data: Data, in range: Range<Int>) -> [UInt32] {
        precondition(range.lowerBound >= data.startIndex && range.upperBound <= data.endIndex && range.count % 4 == 0)
        if range.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 4
            var result = [UInt32](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = u32(bytes, at: index &* 4)
            }
            return result
        }
        return fallbackWords(data, in: range, as: UInt32.self) { $0 }
    }

    @inlinable
    public static func signedWords32(_ data: Data) -> [Int32] {
        precondition(data.count % 4 == 0)
        if data.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let bytes = data.span
            let count = bytes.count / 4
            var result = [Int32](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = Int32(bitPattern: u32(bytes, at: index &* 4))
            }
            return result
        }
        return fallbackWords(data, in: data.startIndex..<data.endIndex, as: UInt32.self) { Int32(bitPattern: $0) }
    }

    @inlinable
    public static func floats(_ data: Data, in range: Range<Int>) -> [Float] {
        precondition(range.lowerBound >= data.startIndex && range.upperBound <= data.endIndex && range.count % 4 == 0)
        if range.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 4
            var result = [Float](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = Float(bitPattern: u32(bytes, at: index &* 4))
            }
            return result
        }
        return fallbackWords(data, in: range, as: UInt32.self) { Float(bitPattern: $0) }
    }

    @inlinable
    @inline(__always)
    static func fallbackWords<Element, Word: FixedWidthInteger & UnsignedInteger>(
        _ data: Data,
        in range: Range<Int>,
        as: Word.Type,
        convert: (Word) -> Element
    ) -> [Element] {
        let width = MemoryLayout<Word>.size
        var result: [Element] = []
        result.reserveCapacity(range.count / width)
        for index in stride(from: range.lowerBound, to: range.upperBound, by: width) {
            result.append(convert(word(data, at: index, as: Word.self)))
        }
        return result
    }

    @inlinable
    @inline(__always)
    public static func append<Word: FixedWidthInteger & UnsignedInteger>(_ value: Word, to data: inout Data) {
        for byte in 0..<MemoryLayout<Word>.size {
            data.append(UInt8(truncatingIfNeeded: value >> (8 * byte)))
        }
    }

    @inlinable
    public static func append(_ value: UInt32, to data: inout Data) {
        data.append(contentsOf: [
            UInt8(truncatingIfNeeded: value),
            UInt8(truncatingIfNeeded: value >> 8),
            UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 24)
        ])
    }

    @inlinable
    public static func appendWords(_ values: [Float], to data: inout Data) {
        appendWords(values, to: &data) { $0.bitPattern }
    }

    @inlinable
    public static func appendWords(_ values: [UInt16], to data: inout Data) {
        appendWords(values, to: &data) { $0 }
    }

    @inlinable
    public static func appendWords(_ values: [UInt32], to data: inout Data) {
        appendWords(values, to: &data) { $0 }
    }

    @inlinable
    static func appendWords<Element, Word: FixedWidthInteger & UnsignedInteger>(
        _ values: [Element], to data: inout Data, convert: (Element) -> Word
    ) {
        guard !values.isEmpty else { return }
        if #available(macOS 10.14.4, *) {
            let width = MemoryLayout<Word>.size
            var offset = data.count
            data.count += values.count * width
            var bytes = data.mutableSpan
            for value in values {
                let word = convert(value)
                precondition(offset >= 0 && offset <= bytes.count - width)
                for byte in 0..<width {
                    bytes[offset + byte] = UInt8(truncatingIfNeeded: word >> (8 * byte))
                }
                offset += width
            }
        } else {
            data.append(contentsOf: fallbackBytes(values, convert: convert))
        }
    }

    @inlinable
    static func fallbackBytes<Element, Word: FixedWidthInteger & UnsignedInteger>(
        _ values: [Element], convert: (Element) -> Word
    ) -> [UInt8] {
        let width = MemoryLayout<Word>.size
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * width)
        for value in values {
            let word = convert(value)
            for byte in 0..<width { bytes.append(UInt8(truncatingIfNeeded: word >> (8 * byte))) }
        }
        return bytes
    }
}
