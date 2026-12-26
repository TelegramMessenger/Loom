private func check<T>(_ value: () throws -> T) -> T {
    do { return try value() }
    catch { fatalError("unexpected error \(error)") }
}

func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ reason: String = "") {
    precondition(check(a) == check(b), reason)
}

func XCTAssertEqual<T: FloatingPoint>(_ a: T, _ b: T, accuracy: T) {
    precondition(abs(a - b) <= accuracy)
}

func XCTAssertNotEqual<T: Equatable>(_ a: T, _ b: T, _ reason: String = "") { precondition(a != b, reason) }
func XCTAssertTrue(_ value: Bool, _ reason: String = "") { precondition(value, reason) }
func XCTAssertGreaterThan<T: Comparable>(_ a: @autoclosure () throws -> T, _ b: T, _ reason: String = "") { precondition(check(a) > b, reason) }
func XCTAssertGreaterThanOrEqual<T: Comparable>(_ a: @autoclosure () throws -> T, _ b: T, _ reason: String = "") { precondition(check(a) >= b, reason) }
func XCTAssertLessThan<T: Comparable>(_ a: T, _ b: T, _ reason: String = "") { precondition(a < b, reason) }
func XCTAssertNil<T>(_ v: @autoclosure () throws -> T?) { precondition(check(v) == nil) }
func XCTAssertNotNil<T>(_ v: T?) { precondition(v != nil) }
func XCTAssertNoThrow<T>(_ v: @autoclosure () throws -> T) { _ = check(v) }

func XCTAssertThrowsError<T>(_ v: @autoclosure () throws -> T, _ reason: String = "", _ inspect: (Error) -> Void) {
    do { _ = try v(); fatalError(reason) }
    catch { inspect(error) }
}

func XCTUnwrap<T>(_ v: T?, _ reason: String = "") throws -> T {
    guard let v else { fatalError(reason) }
    return v
}
