import XCTest

@testable import Tracker

final class TrackingPreviewTests: XCTestCase {
  private func entry(_ id: Int, on day: Date, from start: Int, to end: Int) throws -> Entry {
    let selection = try XCTUnwrap(CalendarSelection(from: CGFloat(start), to: CGFloat(end), scale: 60))
    var entry = try selection.draft(on: day, choice: Demo.choices[1]).entry()
    entry.id = id
    return entry
  }

  @MainActor
  func testEmptyDraftFollowsStartDateAndRestoresOriginalDayOnCancel() throws {
    let store = Store()
    store.workspace = 1
    let day = try Command.date("2026-12-24")
    let destination = Clock.shift(day, -2)
    let existing = try entry(1, on: destination, from: 540, to: 1020)
    store.day = day
    store.records = [existing]
    var draft = Draft(choice: Demo.choices[1], day: day, now: destination)
    store.editor = draft
    draft.date = try Clock.set("12:30:00", on: destination)
    draft.endDate = draft.date
    store.preview(draft)

    XCTAssertNil(store.previewEntry)
    XCTAssertEqual(store.displayDay, destination)
    XCTAssertEqual(store.shown, [existing])
    XCTAssertEqual(store.day, day)
    store.editor = nil
    XCTAssertEqual(store.displayDay, day)
    XCTAssertTrue(store.shown.isEmpty)
    XCTAssertTrue(store.changes.items.isEmpty)
  }

  @MainActor
  func testIncompleteTimeDoesNotCarryPreviewOrOverlapsToAnotherDay() throws {
    let store = Store()
    store.workspace = 1
    let day = store.day
    store.records = [try entry(1, on: day, from: 600, to: 660)]
    var draft = try XCTUnwrap(CalendarSelection(from: 600, to: 660, scale: 60))
      .draft(on: day, choice: Demo.choices[1])
    store.editor = draft
    draft.stop = "11:0"
    draft.updateDuration()
    store.preview(draft)
    XCTAssertNotNil(store.previewEntry)
    draft.date = Clock.shift(day, 1)
    draft.endDate = draft.date
    store.preview(draft)
    XCTAssertEqual(store.displayDay, draft.date)
    XCTAssertNil(store.previewEntry)
    XCTAssertTrue(store.shown.isEmpty)
    XCTAssertTrue(store.previewOverlaps(now: day).isEmpty)

    draft.stop = "11:00:00"
    draft.updateDuration()
    store.preview(draft)
    XCTAssertEqual(store.shown.map(\.id), [0])
    XCTAssertEqual(store.previewEntry?.begin, try Clock.set("10:00:00", on: draft.date))
  }

  @MainActor
  func testPreviewShowsOnlyActualIntersectionsAndRestoresDayOnCancel() throws {
    let store = Store()
    store.workspace = 1
    let day = try Command.date("2026-03-10")
    store.day = Clock.shift(day, -1)
    var foreign = try entry(4, on: day, from: 625, to: 655)
    foreign.workspace_id = 2
    let first = try entry(1, on: day, from: 570, to: 615)
    let second = try entry(2, on: day, from: 630, to: 690)
    let adjacent = try entry(3, on: day, from: 660, to: 720)
    store.records = [first, second, adjacent, foreign]
    var draft = try XCTUnwrap(CalendarSelection(from: 600, to: 660, scale: 60))
      .draft(on: day, choice: Demo.choices[2])
    store.editor = draft
    XCTAssertEqual(store.displayDay, day)
    XCTAssertEqual(store.shown.map(\.id), [1, 0, 2, 3])
    let now = Clock.shift(day, 1)
    let overlaps = store.previewOverlaps(now: now)
    XCTAssertEqual(overlaps.count, 2)
    XCTAssertEqual(overlaps[1], try Clock.set("10:00:00", on: day)..<XCTUnwrap(first.end))
    XCTAssertEqual(overlaps[2], second.begin..<(try Clock.set("11:00:00", on: day)))

    draft.start = "10:15:00"
    draft.setDuration("15")
    store.preview(draft)
    XCTAssertTrue(store.previewOverlaps(now: now).isEmpty)
    XCTAssertEqual(store.shown[1].duration, 900)
    XCTAssertTrue(store.changes.items.isEmpty)
    store.editor = nil
    XCTAssertTrue(store.shown.isEmpty)
    XCTAssertEqual(store.records, [first, second, adjacent, foreign])
  }

  @MainActor
  func testEditReplacesOriginalAndClipsRunningOverlapAtNow() throws {
    let store = Store()
    store.workspace = 1
    let day = try Command.date("2026-03-10")
    store.day = day
    let original = try entry(5, on: day, from: 600, to: 620)
    var running = try entry(6, on: day, from: 630, to: 660)
    running.stop = nil
    running.duration = -1
    store.records = [original, running]
    var draft = Draft(choice: original.recordedChoice, day: day, entry: original)
    store.editor = draft
    draft.setDuration("60")
    store.preview(draft)
    let now = try Clock.set("10:45:00", on: day)
    XCTAssertEqual(store.shown.map(\.id), [5, 6])
    XCTAssertEqual(store.previewOverlaps(now: now), [6: running.begin..<now])
    store.editor = nil
    XCTAssertEqual(store.shown, [original, running])
  }
}
