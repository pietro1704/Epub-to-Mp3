import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

final class ConversionChapterRangeStateTests: XCTestCase {
    #if APP_FOUNDATION_HOST_TESTS
    override func setUpWithError() throws {
        try XCTSkipUnless(ConverterFFIAdapter.shared.chapterRange != nil, "A chapter-range FFI library is required.")
    }
    #endif

    private func book() -> [ConversionChapterOption] {
        [("1", "Intro", 0), ("2", "Market", 0), ("2.1", "Fruit", 1), ("2.2", "Bread", 1), ("3", "End", 0)]
            .enumerated().map { ConversionChapterOption(position: $0.offset, number: $0.element.0,
                                                         title: $0.element.1, level: $0.element.2) }
    }

    private func makeState(text: String = "") -> ConversionChapterRangeState {
        var state = ConversionChapterRangeState()
        state.setOptions(book(), matching: text)
        return state
    }

    func testPickersAreUnavailableUntilABookHasChapters() {
        var empty = ConversionChapterRangeState()
        XCTAssertFalse(empty.isAvailable)
        empty.select(from: 1)
        XCTAssertEqual(empty.text, "")
        XCTAssertTrue(makeState().isAvailable)
    }

    func testPickerWritesSingleAndNestedBookNumbers() throws {
        var state = makeState()
        state.selectRange()
        state.select(to: 0)
        XCTAssertEqual(state.text, "1")
        XCTAssertEqual(state.options[0].displayTitle, "1 Intro")

        state.apply(text: "2.1-2.2")
        XCTAssertEqual([state.from, state.to], [2, 3])
        XCTAssertEqual(state.text, "2.1-2.2")
    }
    func testAllChaptersIsTheEmptyFieldAndTheDefault() {
        let state = makeState()
        XCTAssertEqual(state.mode, .all)
        XCTAssertEqual(state.text, "")
    }

    func testChoosingRangeStartsWithTheWholeBookAndFillsTheField() {
        var state = makeState()
        state.selectRange()
        XCTAssertEqual(state.mode, .range)
        XCTAssertEqual(state.text, "1-3")
        state.selectAll()
        XCTAssertEqual(state.text, "")
    }

    func testPickingFromAndToWritesTheFieldText() {
        var state = makeState()
        state.selectRange()
        state.select(from: 1)
        state.select(to: 3)
        XCTAssertEqual(state.text, "2-2.2")
        state.select(to: 1)
        XCTAssertEqual(state.text, "2", "one chapter is written as a single number")
    }

    func testToNeverFallsBeforeFrom() {
        var state = makeState()
        state.selectRange()
        state.select(from: 2)
        state.select(to: 4)
        state.select(from: 3)
        XCTAssertEqual(state.to, 4)
        state.select(from: 4)
        XCTAssertEqual(state.to, 4)
        state.select(to: 0)
        XCTAssertEqual(state.to, 4, "a To before From is refused")
        state.select(from: 2)
        state.select(to: 3)
        state.select(from: 4)
        XCTAssertEqual(state.to, 4, "moving From past To drags To along")
        XCTAssertEqual(state.toOptions.map(\.position), [4])
        XCTAssertEqual(state.text, "3")
    }

    func testPositionsOutsideTheBookAreRefused() {
        var state = makeState()
        state.selectRange()
        state.select(from: 9)
        state.select(to: -1)
        XCTAssertEqual(state.text, "1-3")
    }

    func testTypingAValidRangeUpdatesThePickers() {
        var state = makeState()
        state.apply(text: " 2 - 2.2 ")
        XCTAssertEqual(state.mode, .range)
        XCTAssertEqual(state.from, 1)
        XCTAssertEqual(state.to, 3)
        state.apply(text: "2.1")
        XCTAssertEqual(state.from, 2)
        XCTAssertEqual(state.to, 2)
        state.apply(text: "")
        XCTAssertEqual(state.mode, .all)
    }

    func testTypingAnInvalidOrOutOfBookRangeLeavesThePickersAlone() {
        var state = makeState()
        state.apply(text: "2-2.2")
        for typed in ["3-1", "1-", "x", "2-9", "9", "-1", "0"] {
            state.apply(text: typed)
            XCTAssertEqual(state.mode, .range, typed)
            XCTAssertEqual([state.from, state.to], [1, 3], typed)
        }
    }

    func testOptionsLoadedAfterTheFieldWasFilledAdoptItsRange() {
        let state = makeState(text: "2.1-2.2")
        XCTAssertEqual(state.mode, .range)
        XCTAssertEqual([state.from, state.to], [2, 3])
        XCTAssertEqual(self.makeState(text: "7-9").mode, .all, "a range outside the new book is not shown")
    }

    func testMetadataChaptersBecomeNumberedOptionsInSourceOrder() throws {
        let json = """
        {"title":"T","chapters":[
          {"index":"1","name":"Intro","level":0,"text":"a"},
          {"index":"2.1","name":"Fruit","level":1,"text":"b"},
          {"name":"No number"}]}
        """
        let options = ConversionChapterRangeState.options(fromMetadata: Data(json.utf8))
        XCTAssertEqual(options.map(\.position), [0, 1, 2])
        XCTAssertEqual(options.map(\.number), ["1", "2.1", "3"])
        XCTAssertEqual(options.map(\.title), ["Intro", "Fruit", "No number"])
        XCTAssertEqual(options.map(\.level), [0, 1, 0])
        XCTAssertTrue(ConversionChapterRangeState.options(fromMetadata: Data("nope".utf8)).isEmpty)
    }
}
