import Foundation
import Testing
@Test func boom() { raise(SIGSEGV) }
