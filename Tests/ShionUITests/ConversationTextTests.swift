import Foundation
import XCTest
@testable import ShionUI

final class ConversationTextTests: XCTestCase {
    func testInlineSubscriptsSurviveFoundationMarkdown() throws {
        let input = #"Adjust $\mathbf{X}_i\boldsymbol{\beta} + \mathbf{Z}_i\mathbf{b}_i$ for $W_{i,8}$."#
        let prepared = ConversationText.markdown(input)
        let parsed = try AttributedString(markdown: prepared)
        XCTAssertEqual(String(parsed.characters), input)
        XCTAssertEqual(parsed.runs.count, 1)
    }

    func testOtherMathDelimitersAndCodeExamples() throws {
        let input = #"\(\beta_i\)"#
        let display = #"\[A_{x} * b\]"#
        XCTAssertEqual(String(try AttributedString(markdown: ConversationText.markdown(input)).characters), #"$\beta_i$"#)
        XCTAssertEqual(String(try AttributedString(markdown: ConversationText.markdown(display)).characters), #"$$A_{x} * b$$"#)
        let code = "Use \u{60}$a_b$\u{60}\n\n~~~swift\nlet formula = \"$a_b$\"\n~~~"
        XCTAssertEqual(ConversationText.markdown(code), code)
        XCTAssertEqual(ConversationText.markdown("Incomplete $a_b"), "Incomplete $a_b")
        XCTAssertEqual(ConversationText.markdown("It costs $5 and $7."), "It costs $5 and $7.")
    }
}
