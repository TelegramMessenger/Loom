import XCTest
@testable import WindowsClipboard

final class DropTests: XCTestCase {
    func testNetworkPathsKeepCombiningMarksAtComponentStarts() throws {
        let cases = [
            (#"\\host\share\two.txt"#, "host/share/two.txt"),
            ("\\\\host\\\u{0301}share", "host/%CC%81share"),
            ("\\\\host\\\u{0301}share\\\u{0308}e\u{0301}.txt", "host/%CC%81share/%CC%88e%CC%81.txt"),
        ]
        for (path, address) in cases {
            for prefix in ["file://", "file:////"] {
                let url = try XCTUnwrap(URL(string: prefix + address))
                XCTAssertEqual(WindowsFormat.path(url).map { Array($0.utf16) }, Array(path.utf16))
            }
        }
    }

    func testPathsOfFiles() throws {
        for (address, path) in [
            ("file:///D:/my%20%231/%F0%9F%8E%A8.png", #"D:\my #1\🎨.png"#),
            ("file:///C:/%CC%81file", "C:\\\u{0301}file"),
            ("file://localhost/C:/photo.jpg", #"C:\photo.jpg"#),
            ("file://LOCALHOST/D:/dir/a%20b.txt", #"D:\dir\a b.txt"#),
            ("file://localhost/share/two.txt", #"\\localhost\share\two.txt"#),
        ] {
            XCTAssertEqual(WindowsFormat.path(try XCTUnwrap(URL(string: address))).map { Array($0.utf16) }, Array(path.utf16))
        }
        for address in ["https://example.org", "file:///relative", "file:///C:/a%2Fb", "file:///C:/a%5Cb", "file:///C:/a?b", "file:////host", "file:////%3F/share/file"] {
            XCTAssertNil(WindowsFormat.path(try XCTUnwrap(URL(string: address))), address)
        }
    }
}
