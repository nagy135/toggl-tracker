import SwiftUI
import XCTest

@testable import Tracker

final class ReviewChangesTests: XCTestCase {
  @MainActor
  func testReviewSheetFitsContentAndCapsEachDimension() {
    func size(_ width: CGFloat, _ height: CGFloat) -> CGSize? {
      let sheet = ReviewSheetLayout(screenSize: CGSize(width: 1000, height: 750)) {
        Color.clear.frame(idealWidth: width, idealHeight: height)
      }
      let renderer = ImageRenderer(content: sheet)
      renderer.proposedSize = ProposedViewSize(width: 1000, height: 750)
      return renderer.nsImage?.size
    }
    XCTAssertEqual(size(530, 320), CGSize(width: 530, height: 320))
    XCTAssertEqual(size(1200, 320), CGSize(width: 800, height: 320))
    XCTAssertEqual(size(530, 900), CGSize(width: 530, height: 600))
    XCTAssertEqual(size(1200, 900), CGSize(width: 800, height: 600))
  }

  private let original = Entry(
    id: 8, workspace_id: 1, start: "2026-12-23T09:00:00+01:00", stop: "2026-12-23T17:00:00+01:00",
    duration: 28800, description: "Trainings", project_id: 10, task_id: 20,
    project_name: "Learning & Development", task_name: "Trainings", billable: false)

  func testReviewOrdersByOriginalDayThenStartWithoutChangingSyncOrder() {
    var earlier = original
    earlier.id = 9
    earlier.start = "2026-12-22T10:00:00+01:00"
    var moved = earlier
    moved.start = "2026-12-24T11:00:00+01:00"
    var timer = original
    timer.id = -1
    timer.start = "2026-12-22T08:30:00Z"
    timer.stop = nil
    timer.duration = -1
    let pending = ChangeSet(items: [
      LocalChange(original: original, entry: original, deleted: true),
      LocalChange(original: earlier, entry: moved),
      LocalChange(entry: timer),
    ])
    XCTAssertEqual(pending.reviewOrder.map(\.id), [-1, 9, 8])
    XCTAssertEqual(pending.reviewOrder.map(\.reviewContext), [timer, earlier, original])
    XCTAssertEqual(pending.syncOrder.map(\.id), [8, 9, -1])
  }

  func testReviewKeepsOriginalRangeForEndAndDurationChanges() {
    var edited = original
    edited.stop = "2026-12-23T17:00:05+01:00"
    edited.duration += 5
    let change = LocalChange(original: original, entry: edited)
    XCTAssertEqual(change.reviewContext, original)
    XCTAssertEqual(change.reviewedEntry, edited)
    let weekday = original.begin.formatted(.dateTime.weekday())
    XCTAssertTrue(EntryField.start.value(in: original).contains(weekday))
    XCTAssertTrue(EntryField.end.value(in: edited).contains(edited.end!.formatted(.dateTime.weekday())))
  }

  func testDescriptionOnlyEditIgnoresMetadataAndEquivalentInstants() throws {
    var draft = Draft(choice: original.recordedChoice, day: original.begin, entry: original)
    draft.notes = "test"
    let edit = try draft.entry()
    XCTAssertEqual(edit.changes(from: original), [.description])
    XCTAssertEqual(EntryField.description.value(in: original), "Trainings")
    XCTAssertEqual(EntryField.description.value(in: edit), "Trainings – test")
    var cleared = edit
    cleared.description = ""
    XCTAssertEqual(cleared.changes(from: edit), [.description])
    XCTAssertEqual(EntryField.description.value(in: cleared), "No description")
  }

  func testOnlyChangedFieldsAreCompared() {
    var edit = original
    edit.billable = true
    XCTAssertEqual(edit.changes(from: original), [.billing])
    edit.task_id = nil
    XCTAssertEqual(edit.changes(from: original), [.task, .billing])
    XCTAssertEqual(EntryField.task.value(in: edit), "No task")
    edit.project_id = nil
    edit.tags = ["New"]
    XCTAssertEqual(edit.changes(from: original), [.project, .task, .billing, .tags])
  }

  func testTimeEditsAndTimerStops() {
    var edit = original
    edit.stop = "2026-12-23T18:00:00+01:00"
    edit.duration += 3600
    XCTAssertEqual(edit.changes(from: original), [.end, .duration])
    edit.start = "2026-12-23T10:00:00+01:00"
    edit.duration = original.duration
    XCTAssertEqual(edit.changes(from: original), [.start, .end])
    var running = original
    running.stop = nil
    running.duration = -1
    XCTAssertEqual(original.changes(from: running), [.end])
    XCTAssertEqual(EntryField.end.value(in: running), "Running")
  }

  func testNoOpAndRevertedEditsAreNotQueued() throws {
    var changes = ChangeSet()
    var same = original
    same.start = "2026-12-23T08:00:00Z"
    same.stop = "2026-12-23T16:00:00Z"
    same.tags = []
    same.task_active = true
    try changes.stage(same, replacing: original)
    XCTAssertTrue(changes.items.isEmpty)
    var edit = same
    edit.description = "Update"
    try changes.stage(edit, replacing: original)
    XCTAssertEqual(changes.items.count, 1)
    try changes.stage(same, replacing: edit)
    XCTAssertTrue(changes.items.isEmpty)
  }
}
