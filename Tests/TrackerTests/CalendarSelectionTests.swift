import XCTest

@testable import Tracker

final class CalendarSelectionTests: XCTestCase {
  func testDragInEitherDirectionAtDifferentZoomLevels() throws {
    for scale: CGFloat in [20, 48, 75.5, 240] {
      let a = 9.25 * scale
      let b = 10.5 * scale
      let down = try XCTUnwrap(CalendarSelection(from: a, to: b, scale: scale))
      XCTAssertEqual(down, CalendarSelection(from: b, to: a, scale: scale))
      XCTAssertEqual(down.label, "09:15 – 10:30")
    }
  }

  func testClickAndShortDrags() {
    XCTAssertNil(CalendarSelection(from: 80, to: 82, scale: 60))
    XCTAssertEqual(CalendarSelection(from: 240, to: 244, scale: 240)?.label, "01:00 – 01:05")
    XCTAssertEqual(CalendarSelection(from: 240, to: 236, scale: 240)?.label, "00:55 – 01:00")
    XCTAssertEqual(CalendarSelection(from: 32, to: -10, scale: 60)?.label, "00:00 – 00:30")
  }

  func testDraftUsesSelectionInsteadOfCurrentTime() throws {
    let day = Clock.day(Date())
    let selection = try XCTUnwrap(CalendarSelection(from: 541, to: 628, scale: 60))
    let draft = selection.draft(on: day, choice: Demo.choices[1])
    XCTAssertNil(draft.original)
    XCTAssertFalse(draft.running)
    XCTAssertEqual(draft.choice, Demo.choices[1])
    XCTAssertEqual(draft.date, day)
    XCTAssertEqual(draft.endDate, day)
    XCTAssertEqual(draft.start, "09:00:00")
    XCTAssertEqual(draft.stop, "10:30:00")
    XCTAssertEqual(draft.duration, "1:30:00")
  }

  func testDraggingPastBottomEndsAtNextMidnight() throws {
    let day = Clock.day(try Clock.parse("2026-01-15T12:00:00Z"))
    let selection = try XCTUnwrap(CalendarSelection(from: 1410, to: 1460, scale: 60))
    let draft = selection.draft(on: day, choice: Demo.choices[1])
    XCTAssertEqual(draft.start, "23:30:00")
    XCTAssertEqual(draft.stop, "00:00:00")
    XCTAssertEqual(draft.duration, "0:30:00")
    XCTAssertEqual(try draft.input().stop, Clock.stamp(Clock.shift(day, 1)))
  }
}
