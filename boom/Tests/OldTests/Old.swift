import XCTest
final class Old: XCTestCase { func testBoom() { raise(SIGSEGV) } }
