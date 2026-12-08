import XCTest
@testable import TypesterCore

final class CaptionBuilderTests: XCTestCase {
    /// Fixed 10 pt advance per character keeps widths easy to reason about.
    private let measure: (String) -> CGFloat = { CGFloat($0.count * 10) }

    private func build(
        _ final: String,
        _ interim: String = "",
        joiner: String? = nil,
        viewport: CGFloat = 1000,
        slack: CGFloat = 0
    ) -> CaptionState {
        CaptionBuilder.build(
            final: final,
            joiner: joiner,
            interim: interim,
            viewportWidth: viewport,
            slack: slack,
            measure: measure
        )
    }

    func testEmptyAndWhitespaceOnlyProduceNothing() {
        XCTAssertEqual(build(""), .empty)
        XCTAssertEqual(build("   ", "  "), .empty)
    }

    func testWordsKeepLeadingWhitespaceAndFirstWordIsTrimmed() {
        let state = build(" hello  big world")
        XCTAssertEqual(state.chunks.map(\.text), ["hello", "  big", " world"])
        XCTAssertEqual(state.text, "hello  big world")
        XCTAssertEqual(state.naturalWidth, CGFloat("hello  big world".count * 10))
    }

    func testFinalAndInterimAreTaggedAndJoinerSeparatesThem() {
        let state = build("ship the", "release candidate", joiner: " ")
        XCTAssertEqual(state.text, "ship the release candidate")
        XCTAssertEqual(state.chunks.map(\.isFinal), [true, true, false, false])
    }

    func testTrailingSpaceOnFinalIsNotLost() {
        let state = build("ship the ", "release")
        XCTAssertEqual(state.chunks.map(\.text), ["ship", " the", " release"])
        XCTAssertEqual(state.chunks.map(\.isFinal), [true, true, false])
    }

    func testWordStraddlingTheBoundaryIsStillInterim() {
        // Sub-word tokens: "candi" is final, "date" continues it as interim.
        let state = build("the candi", "date")
        XCTAssertEqual(state.chunks.map(\.text), ["the", " candidate"])
        XCTAssertEqual(state.chunks.map(\.isFinal), [true, false])
    }

    func testIdentityIsStableAsTextGrowsAndFinalizes() {
        let before = build("one two", "three", joiner: " ")
        let after = build("one two three", "four", joiner: " ")
        XCTAssertEqual(before.chunks.map(\.id), [0, 1, 2])
        XCTAssertEqual(after.chunks.map(\.id), [0, 1, 2, 3])
        XCTAssertFalse(before.chunks[2].isFinal)
        XCTAssertTrue(after.chunks[2].isFinal)
    }

    func testOnlyTheVisibleTailIsKept() {
        // Each " wordN" chunk is 60 pt; a 130 pt viewport needs three of them
        // (the walk stops once the budget is exceeded).
        let words = (0..<20).map { "word\($0 % 10)" }.joined(separator: " ")
        let state = build(words, viewport: 130)
        XCTAssertEqual(state.chunks.count, 3)
        XCTAssertEqual(state.chunks.last?.id, 19)
        XCTAssertEqual(state.chunks.first?.id, 17)
        // A dropped head keeps its leading space: it is off-screen anyway.
        XCTAssertEqual(state.chunks.first?.text, " word7")
        XCTAssertGreaterThan(state.naturalWidth, 130)
    }

    func testSlackKeepsExtraWordsBeyondTheViewport() {
        let words = (0..<20).map { "word\($0 % 10)" }.joined(separator: " ")
        let tight = build(words, viewport: 130, slack: 0)
        let loose = build(words, viewport: 130, slack: 120)
        XCTAssertGreaterThan(loose.chunks.count, tight.chunks.count)
    }

    // MARK: Rewrites (shown at once instead of animated)

    func testAddingAndGrowingWordsIsNotARewrite() {
        let before = build("we can", " go to the")
        XCTAssertFalse(build("we can", " go to the store").rewrites(before), "new words")
        XCTAssertFalse(build("we can", " go to the sto").rewrites(build("we can", " go to the st")), "a word growing token by token")
        XCTAssertFalse(build("we can go to the", "").rewrites(before), "interim turning final unchanged")
        XCTAssertFalse(build("hello").rewrites(.empty), "the first words")
    }

    func testReplacingOrDroppingVisibleWordsIsARewrite() {
        let before = build("", "we can go to the")
        XCTAssertTrue(build("", "we can't go to").rewrites(before), "words dropped from the end")
        XCTAssertTrue(build("", "I scream").rewrites(build("", "we can't go to the store")), "a shorter, different line")
        XCTAssertTrue(build("Ice cream.").rewrites(build("", "I scream")), "final text differs from the interim")
        XCTAssertTrue(CaptionState.empty.rewrites(before), "everything removed")
    }

    func testWordsScrollingOffTheFrontAreNotARewrite() {
        let words = (0..<20).map { "word\($0 % 10)" }
        let before = build(words.prefix(19).joined(separator: " "), viewport: 130)
        let after = build(words.joined(separator: " "), viewport: 130)
        XCTAssertNotEqual(before.chunks.first?.id, after.chunks.first?.id, "the head did scroll off")
        XCTAssertFalse(after.rewrites(before))
    }
    func testHeldWidthNeverShrinksWhileTheCaptionIsShown() {
        let long = build("", "we can go to the")
        let revised = build("", "we can't go")
        var width = CaptionBuilder.heldWidth(long, previous: 0)
        XCTAssertEqual(width, long.naturalWidth)

        width = CaptionBuilder.heldWidth(revised, previous: width)
        XCTAssertEqual(width, long.naturalWidth, "a shorter interim keeps the capsule as wide")

        let final = build("we can't go to the store")
        width = CaptionBuilder.heldWidth(final, previous: width)
        XCTAssertEqual(width, final.naturalWidth, "longer text still grows it")
    }

    func testHeldWidthResetsWhenTheCaptionEmpties() {
        let width = CaptionBuilder.heldWidth(build("hello world"), previous: 0)
        XCTAssertEqual(CaptionBuilder.heldWidth(.empty, previous: width), 0)
    }
}
