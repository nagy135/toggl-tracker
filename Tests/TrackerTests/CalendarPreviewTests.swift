import XCTest

@testable import Tracker

final class CalendarPreviewTests: XCTestCase {
  @MainActor
  func testPreviewMovesWithoutStagingOrReplacingTheSavedEntry() throws {
    let store = Store()
    store.calendarVisible = true
    store.workspace = 1
    let day = store.day
    let choice = Demo.choices[1]
    var original = try XCTUnwrap(CalendarSelection(from: 600, to: 660, scale: 60))
      .draft(on: day, choice: choice).entry()
    original.id = 42
    store.records = [original]
    var draft = Draft(choice: choice, day: day, entry: original)
    store.editor = draft
    draft.start = "10:17:00"
    draft.updateDuration()
    store.preview(draft)
    XCTAssertEqual(store.calendarEntries.count, 1)
    XCTAssertEqual(store.previewEntry?.duration, 43 * 60)
    XCTAssertEqual(store.previewEntry?.id, original.id)
    draft.stop = "11:0"
    draft.updateDuration()
    store.preview(draft)
    XCTAssertEqual(store.previewEntry?.duration, 43 * 60)
    draft.setDuration("8")
    draft.choice = Demo.choices[2]
    store.preview(draft)
    let blocks = CalendarBlock.layout(
      store.calendarEntries, on: day, now: day, scale: 60, previewID: store.previewEntry?.id)
    let block = try XCTUnwrap(blocks.first)
    XCTAssertEqual(block.top, 617, accuracy: 0.001)
    XCTAssertEqual(block.height, 8, accuracy: 0.001)
    XCTAssertEqual(block.entry.key, draft.choice.id)
    XCTAssertEqual(store.records, [original])
    XCTAssertTrue(store.changes.items.isEmpty)
    store.editor = nil
    XCTAssertNil(store.previewEntry)
    XCTAssertEqual(store.calendarEntries, [original])
  }

  @MainActor
  func testNewPreviewFollowsDateAndClearsOnCancel() throws {
    let store = Store()
    store.calendarVisible = true
    store.workspace = 1
    let day = store.day
    var draft = try XCTUnwrap(CalendarSelection(from: 1035, to: 1095, scale: 60))
      .draft(on: day, choice: Demo.choices[1])
    store.editor = draft
    XCTAssertEqual(store.calendarEntries.first?.duration, 3600)
    draft.date = Clock.shift(day, 7)
    draft.endDate = draft.date
    draft.updateDuration()
    store.preview(draft)
    XCTAssertEqual(Clock.day(store.displayDay), draft.date)
    XCTAssertEqual(store.calendarEntries.count, 1)
    XCTAssertTrue(store.records.isEmpty)
    store.editor = nil
    XCTAssertEqual(store.displayDay, day)
    XCTAssertTrue(store.calendarEntries.isEmpty)
  }
}
