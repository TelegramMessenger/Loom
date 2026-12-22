import Foundation
import LoomAssetWire
import XCTest

final class MetadataUnkeyedRetryTests: XCTestCase {
    private struct FlexibleValues: Decodable, Equatable {
        let first: String
        let second: Int
        let third: String

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            if let number = try? values.decode(Int.self) {
                first = String(number)
            } else {
                first = try values.decode(String.self)
            }
            second = try values.decode(Int.self)
            if let _ = try? values.nestedUnkeyedContainer() {
                third = "list"
            } else {
                third = try values.decode(String.self)
            }
        }
    }

    private struct FlexibleContainers: Decodable, Equatable {
        enum Key: String, CodingKey { case name }
        let first: String
        let second: String
        let third: String

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            if var nested = try? values.nestedUnkeyedContainer() {
                first = try nested.decode(String.self)
            } else {
                first = try values.decode(String.self)
            }
            if let nested = try? values.nestedContainer(keyedBy: Key.self) {
                second = try nested.decode(String.self, forKey: .name)
            } else {
                second = try values.decode(String.self)
            }
            let nested = try values.nestedContainer(keyedBy: Key.self)
            third = try nested.decode(String.self, forKey: .name)
        }
    }

    func testFailedNestedContainersDoNotConsumeValues() throws {
        let json = Data(#"["first","second",{"name":"third"}]"#.utf8)
        let expected = try JSONDecoder().decode(FlexibleContainers.self, from: json)
        let value: LoomAssetValue = .list([.string("first"), .string("second"), .record(["name": .string("third")])])
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode(FlexibleContainers.self, from: value), expected)
    }

    func testFailedUnkeyedDecodesDoNotConsumeValues() throws {
        let json = Data(#"["first",42,"third"]"#.utf8)
        let expected = try JSONDecoder().decode(FlexibleValues.self, from: json)
        XCTAssertEqual(expected.first, "first")
        XCTAssertEqual(expected.second, 42)
        XCTAssertEqual(expected.third, "third")
        let value: LoomAssetValue = .list([.string("first"), .int(42), .string("third")])
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode(FlexibleValues.self, from: value), expected)
    }
}
