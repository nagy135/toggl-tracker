import SwiftUI
import XCTest

@testable import Tracker

final class TrackerTests: XCTestCase {
  let spaces = [Workspace(id: 3, name: "Example")]
  let project = Project(
    id: 77, name: "Product", workspace_id: 3, active: true, can_track_time: true, billable: true,
    client_name: "Atlas")
  let job = Job(id: 21, name: "Review", project_id: 77, active: true)
  let input = LogInput(
    workspace_id: 3, description: "Check layout", start: "2026-03-10T09:14:08+01:00",
    stop: "2026-03-10T09:44:53+01:00", project_id: 77, task_id: 21, billable: true)

  func testAppearanceFollowsMacAndDefaultsToDark() throws {
    let light = try XCTUnwrap(NSAppearance(named: .aqua))
    let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
    XCTAssertEqual(ColorScheme.systemAppearance(light), .light)
    XCTAssertEqual(ColorScheme.systemAppearance(dark), .dark)
    XCTAssertEqual(ColorScheme.systemAppearance(nil), .dark)
  }

  func testSecondsAndZone() throws {
    let output = try input.validated(running: false)
    XCTAssertEqual(output.start, "2026-03-10T08:14:08Z")
    XCTAssertEqual(output.duration, 1845)
    XCTAssertEqual(Clock.duration(output.duration), "0:30:45")
    let day = try Command.date("2026-03-10")
    for t in ["00:00:00", "09:14:08", "23:59:59"] {
      XCTAssertEqual(Clock.time(try Clock.set(t, on: day)), t)
    }
    for t in ["24:03:00", "14:33:77", "12:22", "xx:yy:zz"] {
      XCTAssertThrowsError(try Clock.set(t, on: day))
    }
  }

  func testManualEntryRequiresEndAndValidIDs() {
    var item = input
    item.stop = item.start
    XCTAssertThrowsError(try item.validated(running: false))
    item.stop = nil
    XCTAssertThrowsError(try item.validated(running: false))
    XCTAssertEqual(try item.validated(running: true).duration, -1)
    item.project_id = nil
    XCTAssertThrowsError(try item.validated(running: true))
  }

  func testSplitAtLocalMidnight() throws {
    let day = try Command.date("2026-03-10")
    let next = Clock.shift(day, 1)
    let e = Entry(
      id: 1, workspace_id: 3, start: Clock.stamp(next.addingTimeInterval(-57)),
      stop: Clock.stamp(next.addingTimeInterval(23)), duration: 80)
    XCTAssertEqual(e.seconds(on: day, now: next), 57)
    XCTAssertEqual(e.seconds(on: next, now: next), 23)
  }

  func testLiveElapsedFromClock() throws {
    let day = try Command.date("2026-03-10")
    let running = Entry(id: 1, workspace_id: 3, start: Clock.stamp(day), duration: -1)
    XCTAssertEqual(running.seconds(on: day, now: day.addingTimeInterval(47)), 47)
  }

  func testRankByLatestInstantAndCorrectProject() throws {
    let jobs = [
      job, Job(id: 22, name: "Build", project_id: 77), Job(id: 23, name: "New", project_id: 77),
    ]
    let all = Choice.catalogue(projects: [project], jobs: jobs, workspaces: spaces)
    var a = try input.validated(running: false)
    let old = a
    a.start = "2026-03-10T11:23:15+01:00"
    var b = a
    b.start = "2026-03-10T09:31:45Z"
    b.task_id = 22
    var other = b
    other.workspace_id = 4
    other.start = "2026-03-12T10:18:01Z"
    let ordered = Choice.ranked(all, history: [a, old, other, b])
    XCTAssertEqual(ordered.compactMap(\.task_id), [21, 22, 23])
    XCTAssertTrue(ordered[0].matches("atlas REVIEW"))
    XCTAssertTrue(ordered[0].billable)
    XCTAssertNil(ordered.last?.last_used)
  }

  func testDisabledProjectsAndCompletedTasksAreExcluded() {
    var disabled = project
    disabled.can_track_time = false
    XCTAssertEqual(Choice.catalogue(projects: [disabled], jobs: [job], workspaces: spaces).count, 1)
    var done = job
    done.active = false
    XCTAssertTrue(
      Choice.catalogue(projects: [project], jobs: [done], workspaces: spaces).allSatisfy {
        $0.task_id == nil
      })
  }

  func testDecodeCollectionsAndIgnoreUnknownFields() throws {
    let raw = #"[{"id":21,"project_id":77,"name":"Review","extra":15}]"#
    for body in [raw, "{\"items\":\(raw)}", "{\"data\":\(raw)}"] {
      let jobs = try JSONDecoder().decode(CollectionResponse<Job>.self, from: Data(body.utf8)).items
      XCTAssertEqual(jobs.first?.id, 21)
    }
  }

  func testUntrustedFieldsCannotBeForwarded() throws {
    var values = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
    values["user_id"] = 138
    values["duration"] = 1
    values["project_id"] = NSNull()
    values["task_id"] = NSNull()
    let value = try JSONDecoder().decode(
      LogInput.self, from: JSONSerialization.data(withJSONObject: values))
    let payload = try XCTUnwrap(
      JSONSerialization.jsonObject(with: value.payload(running: false, create: true))
        as? [String: Any])
    XCTAssertNil(payload["user_id"])
    XCTAssertTrue(payload["task_id"] is NSNull)
    XCTAssertEqual(payload["duration"] as? Int, 1845)
  }

  func testOmittingApplyCannotMutate() async {
    for verb in ["start", "create", "delete", "update", "stop"] {
      do {
        try await Command.run(["--demo", verb])
        XCTFail("Missing --apply succeeded")
      } catch { XCTAssertTrue(error.localizedDescription.contains("--apply")) }
    }
  }
}

extension TrackerTests {
  func testRecentTasksRecoveredFromEntriesWithEmptyCatalogue() throws {
    let empty = Choice.catalogue(projects: [], jobs: [], workspaces: spaces)
    var a = try input.validated(running: false)
    a.project_name = "Product"
    a.task_name = "Review"
    a.client_name = "Atlas"
    a.project_color = "#4288EE"
    var b = a
    b.start = "2026-03-10T10:41:13Z"
    b.task_id = 72
    b.task_name = "Support"
    var newer = a
    newer.start = "2026-03-10T10:55:03Z"
    newer.task_name = "New review"
    var foreign = a
    foreign.workspace_id = 4
    let ranked = Choice.ranked(empty, history: [newer, b, foreign, a])
    XCTAssertEqual(ranked.map(\.task_id), [21, 72, nil])
    XCTAssertEqual(ranked.first?.title, "New review")
    XCTAssertEqual(ranked.first?.color, a.project_color)
    XCTAssertEqual(ranked.first?.last_used, newer.start)
    XCTAssertEqual(ranked.filter { $0.matches("atlas support") }.map(\.task_id), [72])
    XCTAssertTrue(ranked[0].billable)
    XCTAssertEqual(Choice.ranked(empty, history: []), empty)
  }

  @MainActor func testDailyListRunsFromEarliestToLatestWithoutReversingHistory() {
    let store = Store()
    store.workspace = 3
    let day = Clock.day(Date())
    store.day = day
    store.records = [3, 1, 2].map { hour in
      let start = day.addingTimeInterval(Double(hour * 3600))
      return Entry(
        id: hour, workspace_id: 3, start: Clock.stamp(start),
        stop: Clock.stamp(start.addingTimeInterval(600)), duration: 600, project_id: 77, task_id: 21)
    }
    XCTAssertEqual(store.shown.map(\.id), [1, 2, 3])
    XCTAssertEqual(store.history.map(\.id), [3, 2, 1])
  }

  func testHoverPairsOneEntryAndIgnoresLateExits() {
    var active: EntryHover?
    EntryHover.row(1).update(&active, inside: true)
    XCTAssertEqual(active?.id, EntryHover.segment(1).id)
    EntryHover.segment(1).update(&active, inside: true)
    EntryHover.row(1).update(&active, inside: false)
    XCTAssertEqual(active, .segment(1))
    EntryHover.segment(2).update(&active, inside: true)
    EntryHover.segment(1).update(&active, inside: false)
    XCTAssertEqual(active?.id, EntryHover.row(2).id)
    EntryHover.segment(2).update(&active, inside: false)
    XCTAssertNil(active)
  }

  func testHistoryIncludesTodayAndPrevious29LocalDays() throws {
    let today = try Command.date("2026-04-04")
    let range = Clock.historyRange(today: today.addingTimeInterval(30_000))
    XCTAssertEqual(range.lowerBound, try Command.date("2026-03-06"))
    XCTAssertEqual(range.upperBound, try Command.date("2026-04-05"))
    XCTAssertFalse(range.contains(range.lowerBound.addingTimeInterval(-1)))
    XCTAssertTrue(range.contains(range.lowerBound))
    XCTAssertTrue(range.contains(range.upperBound.addingTimeInterval(-1)))
    XCTAssertFalse(range.contains(range.upperBound))
  }

  @MainActor func testHistoryPreservesRepeatedAndInactiveLogsWithoutLeakingOtherDaysOrWorkspaces()
    throws
  {
    let store = Store()
    store.workspace = 3
    let today = Clock.day(Date())
    var a = try input.validated(running: false)
    a.start = Clock.stamp(Clock.shift(today, -29))
    a.task_name = "Review"
    a.task_active = false
    var b = a
    b.id = 2
    b.start = Clock.stamp(today)
    var old = a
    old.start = Clock.stamp(Clock.shift(today, -30))
    var other = b
    other.workspace_id = 4
    store.records = [a, b, old, other]
    store.day = Clock.shift(today, -60)
    XCTAssertEqual(store.history.map(\.id), [2, 0])
    XCTAssertTrue(a.matches("review layout"))
    XCTAssertFalse(a.matches("review missing"))
    XCTAssertEqual(Choice.ranked([.none(3)], history: store.history), [.none(3)])
  }
}

extension TrackerTests {
  func testDraftUsesLatestFinishedTaskAndKeepsStartFixed() throws {
    let now = try Clock.parse("2026-03-10T12:19:36Z")
    var last = try input.validated(running: false)
    last.stop = "2026-03-10T11:19:10Z"
    var future = last
    future.stop = "2026-03-10T12:19:46Z"
    var foreign = last
    foreign.workspace_id = 4
    foreign.stop = "2026-03-10T12:19:30Z"
    var d = Draft(choice: .none(3), day: now, records: [last, future, foreign], now: now)
    XCTAssertEqual(try d.input().start, last.stop)
    XCTAssertEqual(try d.input().stop, Clock.stamp(now))
    XCTAssertFalse(try d.input().billable)
    XCTAssertEqual(d.duration, "1:00:26")
    d.setDuration("45")
    XCTAssertEqual(try d.input().start, last.stop)
    XCTAssertEqual(try d.input().stop, "2026-03-10T12:04:10Z")
    d.setDuration("2:03:04")
    XCTAssertEqual(try d.input().stop, "2026-03-10T13:22:14Z")
    d.start = Clock.time(try Clock.parse("2026-03-10T11:20:10Z"))
    d.updateDuration()
    XCTAssertEqual(d.duration, "2:02:04")
    d.setDuration("5:60:00")
    XCTAssertThrowsError(try d.input())
    XCTAssertTrue(Draft(choice: .none(3), day: now, now: now).start.isEmpty)
  }

  func testDraftCrossesMidnightAndPreservesHiddenFields() throws {
    var entry = try input.validated(running: false)
    let day = try Command.date("2026-03-10")
    entry.start = Clock.stamp(try Clock.set("23:55:01", on: day))
    entry.billable = false
    entry.tags = ["check"]
    var d = Draft(choice: entry.recordedChoice, day: day, entry: entry)
    d.setDuration("0:14:11")
    XCTAssertEqual(d.stop, "00:09:12")
    XCTAssertEqual(Clock.day(d.endDate), Clock.shift(day, 1))
    let edited = try d.input()
    XCTAssertFalse(edited.billable)
    XCTAssertEqual(edited.tags, entry.tags)
    XCTAssertEqual(edited.description, entry.description)
    let again = Draft(
      choice: entry.recordedChoice, day: day, entry: entry, repeatEntry: true, timer: true)
    XCTAssertFalse(try again.input().billable)
  }

  func testNewDescriptionsMatchCalendarTitlesAndPreserveEdits() throws {
    let task = Choice(workspace_id: 3, project_id: 77, task_id: 21, project: "Product",
      task: "Review", billable: true)
    var projectOnly = task
    projectOnly.task = nil
    projectOnly.task_id = nil
    let day = try Command.date("2026-03-10")
    var draft = Draft(choice: projectOnly, day: day)
    draft.start = "09:00:00"
    draft.setDuration("8:00")
    var local = try draft.entry()
    XCTAssertEqual(local.description, "Product")
    local.id = -1
    var edited = Draft(choice: projectOnly, day: day, entry: local)
    edited.choice = task
    XCTAssertEqual(try edited.input().description, "Review")
    XCTAssertEqual(try Draft(choice: task, day: day, timer: true).input().description, "Review")
    local.description = ""
    XCTAssertEqual(try Draft(choice: task, day: day, entry: local).input().description, "Review")
    local.id = 42
    XCTAssertEqual(try Draft(choice: task, day: day, entry: local).input().description, "")
    local.description = "My own sentence"
    XCTAssertEqual(try Draft(choice: task, day: day, entry: local).input().description, local.description)
  }

  func testRejectedBlankDraftOffersTitleWithoutChangingSavedEntry() throws {
    let project = Choice(workspace_id: 3, project_id: 77, project: "Learning & Development",
      billable: false)
    var training = project
    training.task_id = 21
    training.task = "Trainings"
    var local = try input.validated(running: false)
    local.id = -1
    local.description = ""
    local.project_name = project.project
    local.task_id = nil
    var draft = Draft(choice: project, day: local.begin, entry: local)
    draft.choice = training
    XCTAssertFalse(draft.billable)
    XCTAssertEqual(try draft.input().description, "Trainings")

    local.task_id = training.task_id
    local.task_name = training.task
    local.billable = false
    let rejected = LocalChange(entry: local,
      rejection: "Toggl returned HTTP 400. Check the entry, required fields and task permissions.")
    XCTAssertTrue(try XCTUnwrap(rejected.rejectionMessage).contains("description is empty"))
    var edit = Draft(choice: training, day: local.begin, entry: rejected.entry)
    XCTAssertTrue(edit.includeTitle)
    XCTAssertEqual(edit.original?.description, "")
    let body = try edit.input().payload(running: false, create: true)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(json["description"] as? String, "Trainings")
    XCTAssertEqual(json["task_id"] as? Int, training.task_id)
    XCTAssertEqual(json["billable"] as? Bool, false)
    edit.includeTitle = false
    XCTAssertTrue(edit.emptyCustomDescription)
    edit.notes = "Completed a course"
    XCTAssertFalse(edit.emptyCustomDescription)
    XCTAssertEqual(try edit.input().description, edit.notes)
  }

  func testDescriptionModesKeepTheTaskAndRoundTrip() throws {
    let task = Demo.choices[1]
    var draft = Draft(choice: task, day: Date(), timer: true)
    draft.notes = "Reviewed keyboard navigation"
    let entry = try draft.entry()
    XCTAssertEqual(entry.description, "Map editor – Reviewed keyboard navigation")
    let reopened = Draft(choice: task, day: Date(), entry: entry)
    XCTAssertTrue(reopened.includeTitle)
    XCTAssertEqual(reopened.notes, draft.notes)
    draft.choice = Demo.choices[2]
    XCTAssertEqual(try draft.input().description, "Design review – Reviewed keyboard navigation")
    draft.includeTitle = false
    let custom = try draft.entry()
    XCTAssertEqual(custom.description, "Reviewed keyboard navigation")
    XCTAssertEqual(custom.project_id, draft.choice.project_id)
    XCTAssertEqual(custom.task_id, draft.choice.task_id)
    XCTAssertFalse(Draft(choice: draft.choice, day: Date(), entry: custom).includeTitle)
    draft.choice = task
    XCTAssertEqual(try draft.input().description, custom.description)
    draft.includeTitle = true
    XCTAssertEqual(try draft.input().description, entry.description)
    draft.choice = .none(1)
    XCTAssertEqual(try draft.input().description, draft.notes)
  }

  func testBillingUsesCatalogueDefaultAndPreservesSavedOverride() throws {
    let internalTask = Demo.choices[4]
    let clientTask = Demo.choices[1]
    var draft = Draft(choice: internalTask, day: Date(), timer: true)
    XCTAssertFalse(try draft.input().billable)
    draft.billable = true
    let saved = try draft.entry()
    XCTAssertTrue(LocalChange(entry: saved).input.billable)
    var edited = Draft(choice: internalTask, day: Date(), entry: saved)
    XCTAssertTrue(try edited.input().billable)
    XCTAssertFalse(edited.choice.billable)
    edited.billable = false
    XCTAssertFalse(try edited.input().billable)
    edited.choice = clientTask
    XCTAssertTrue(try edited.input().billable)
    var repeated = Draft(choice: internalTask, day: Date(), entry: saved, repeatEntry: true, timer: true)
    XCTAssertFalse(try repeated.input().billable)
    repeated.choice = clientTask
    XCTAssertTrue(try repeated.input().billable)
    repeated.choice = internalTask
    XCTAssertFalse(try repeated.input().billable)
  }

  func testValidationMessagesSurviveTheHelperAndAreNotReplacedByGuesses() throws {
    var entry = try input.validated(running: false)
    entry.description = "  "
    var change = LocalChange(entry: entry)
    XCTAssertTrue(change.missingDescription)
    for body in [
      #"{"message":"A tag is required"}"#, #"{"error":"A tag is required"}"#,
      #""A tag is required""#, "A tag is required\n",
    ] {
      let error = RequestRejected.response(status: 400, body: Data(body.utf8))
      let helper = try XCTUnwrap(RequestRejected.helperError(error.localizedDescription) as? RequestRejected)
      change.rejected(helper)
      XCTAssertEqual(change.rejectionMessage, "Toggl (HTTP 400) — A tag is required")
    }
    for body in [
      "<html>Gateway error</html>", "Authorization: Basic private", "Private\nresponse",
      #"{"message":"Invalid API token"}"#, String(repeating: "a", count: 301),
    ] {
      let error = RequestRejected.response(status: 422, body: Data(body.utf8))
      change.rejected(try XCTUnwrap(error as? RequestRejected))
      let message = try XCTUnwrap(change.rejectionMessage)
      XCTAssertFalse(message.contains(body))
      XCTAssertTrue(message.contains("description is empty"))
    }
    change.deleted = true
    XCTAssertFalse(change.missingDescription)
    XCTAssertEqual(change.rejectionMessage, change.rejection)
    XCTAssertFalse(RequestRejected.response(status: 500, body: Data("A tag is required".utf8)) is RequestRejected)
  }

  func testRejectedWritesStayEditableAfterRestart() throws {
    let message = "Toggl returned HTTP 400. Check the entry, required fields and task permissions."
    let rejection = try XCTUnwrap(RequestRejected.helperError(message) as? RequestRejected)
    for status in [400, 401, 402, 403, 404, 409, 422, 429] {
      let error = RequestRejected.response(status: status, wait: "25")
      XCTAssertTrue(error is RequestRejected)
      XCTAssertTrue(RequestRejected.helperError(error.localizedDescription) is RequestRejected)
    }
    for status in [408, 500, 503] {
      let error = RequestRejected.response(status: status)
      XCTAssertFalse(error is RequestRejected)
      XCTAssertFalse(RequestRejected.helperError(error.localizedDescription) is RequestRejected)
    }
    XCTAssertFalse(RequestRejected.helperError("The request timed out.") is RequestRejected)
    var entry = try input.validated(running: false)
    entry.id = -1
    entry.task_id = nil
    var change = LocalChange(entry: entry)
    change.beginAttempt()
    change.rejected(rejection)
    let data = try JSONEncoder().encode(ChangeSet(items: [change]))
    var restored = try JSONDecoder().decode(ChangeSet.self, from: data)
    XCTAssertFalse(restored.items[0].uncertain)
    XCTAssertTrue(try XCTUnwrap(restored.items[0].rejectionMessage).contains("project only"))
    try restored.items[0].check([])
    var fixed = entry
    fixed.task_id = 21
    try restored.stage(fixed, replacing: entry)
    XCTAssertNil(restored.items[0].rejection)
    XCTAssertEqual(restored.items[0].entry, fixed)
  }

  func testRecheckProtectsAmbiguousWrites() throws {
    var remote = try input.validated(running: false)
    remote.id = 42
    var local = remote
    local.id = -1
    var add = LocalChange(entry: local)
    add.beginAttempt()
    XCTAssertThrowsError(try add.check([]))
    XCTAssertThrowsError(try add.recheck([remote]))
    var different = remote
    different.task_id = 88
    XCTAssertThrowsError(try add.recheck([different]))
    XCTAssertTrue(add.uncertain)
    try add.recheck([])
    XCTAssertFalse(add.uncertain)
    XCTAssertThrowsError(try add.check([remote]))
    var edit = LocalChange(original: remote, entry: different, uncertain: true)
    XCTAssertThrowsError(try edit.recheck([different]))
    XCTAssertTrue(edit.uncertain)
    try edit.recheck([remote])
    XCTAssertFalse(edit.uncertain)
  }

  func testReviewShowsOriginalForDeletionAndStartsTimerLast() throws {
    var original = try input.validated(running: false)
    original.id = 42
    var edited = original
    edited.task_id = 72
    var timer = original
    timer.id = -1
    timer.duration = -1
    timer.stop = nil
    var changes = ChangeSet()
    try changes.stage(timer, replacing: nil)
    try changes.stage(edited, replacing: original)
    XCTAssertEqual(changes.syncOrder.map(\.reviewedEntry), [edited, timer])
    try changes.stage(edited, replacing: edited, delete: true)
    XCTAssertEqual(changes.syncOrder.map(\.reviewedEntry), [original, timer])
    XCTAssertTrue(changes.syncOrder[0].deleted)
    XCTAssertNil(changes.syncOrder[1].original)
  }

  func testPendingChangesSurviveRefreshRestartAndConflicts() throws {
    var initial = try input.validated(running: false)
    initial.id = 42
    var edited = initial
    edited.description = "Local"
    var changes = ChangeSet()
    try changes.stage(edited, replacing: initial)
    var newer = edited
    newer.description = "Revised locally"
    try changes.stage(newer, replacing: edited)
    XCTAssertEqual(changes.items.count, 1)
    XCTAssertEqual(changes.items.first?.original, initial)
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try changes.save(to: file)
    var restored = try ChangeSet.load(from: file)
    XCTAssertEqual(restored.merged(with: [initial]), [newer])
    var other = initial
    other.description = "Updated elsewhere"
    XCTAssertThrowsError(try restored.items[0].check([other]))
    XCTAssertNoThrow(try restored.items[0].check([initial]))
    try restored.stage(newer, replacing: newer, delete: true)
    XCTAssertTrue(restored.merged(with: [initial]).isEmpty)
    var added = initial
    added.id = -1
    try restored.stage(added, replacing: nil)
    XCTAssertEqual(restored.merged(with: [initial]), [added])
    XCTAssertThrowsError(try restored.items[1].check([initial]))
    restored.items[1].uncertain = true
    XCTAssertThrowsError(try restored.items[1].check([]))
    restored.items[1].uncertain = false
    try restored.stage(added, replacing: added, delete: true)
    XCTAssertEqual(restored.items.count, 1)
  }
}

extension TrackerTests {
  func testCalendarWeekContainsSevenLocalDays() throws {
    for value in ["2026-03-29", "2026-10-25", "2026-12-31"] {
      let day = try Command.date(value)
      let week = Clock.week(containing: day)
      XCTAssertTrue(week.contains(day))
      XCTAssertEqual(week.lowerBound, Clock.day(week.lowerBound))
      XCTAssertEqual(Clock.shift(week.lowerBound, 7), week.upperBound)
      XCTAssertEqual(Clock.week(containing: Clock.shift(day, 7)).lowerBound, week.upperBound)
    }
  }

  func testCalendarClipsOvernightEntriesAndRunningTimers() throws {
    let day = try Command.date("2026-03-10")
    var entry = try input.validated(running: false)
    entry.start = Clock.stamp(day.addingTimeInterval(-1800))
    entry.stop = Clock.stamp(day.addingTimeInterval(3600))
    entry.duration = 5400
    let now = day.addingTimeInterval(1800)
    let yesterday = CalendarBlock.layout([entry], on: Clock.shift(day, -1), now: now, scale: 60)
    XCTAssertEqual(yesterday.first?.top, 1410)
    XCTAssertEqual(yesterday.first?.height, 30)
    let today = CalendarBlock.layout([entry], on: day, now: now, scale: 60)
    XCTAssertEqual(today.first?.top, 0)
    XCTAssertEqual(today.first?.height, 60)
    entry.stop = nil
    entry.duration = -1
    XCTAssertEqual(CalendarBlock.layout([entry], on: day, now: now, scale: 60).first?.height, 30)
    XCTAssertTrue(CalendarBlock.layout([entry], on: Clock.shift(day, 1), now: now, scale: 60).isEmpty)
  }

  func testCalendarOverlapsAndShortEntriesRemainClickable() throws {
    let day = try Command.date("2026-03-10")
    let entries = try [(0, 60), (30, 75), (60, 90), (90, 150), (150, 152), (152, 165)]
      .enumerated().map { index, times in
        var entry = try input.validated(running: false)
        entry.id = index
        entry.start = Clock.stamp(day.addingTimeInterval(Double(times.0 * 60)))
        entry.stop = Clock.stamp(day.addingTimeInterval(Double(times.1 * 60)))
        return entry
      }
    let blocks = CalendarBlock.layout(entries.reversed(), on: day, now: day, scale: 60)
    XCTAssertEqual(blocks.map(\.lanes), [2, 2, 2, 1, 2, 2])
    XCTAssertEqual(blocks.map(\.lane), [0, 1, 0, 0, 0, 1])
    XCTAssertGreaterThanOrEqual(blocks.last!.height, 20)
  }

  @MainActor func testTrackingDraftUsesOnlyStopsOnSelectedDay() throws {
    let store = Store()
    store.workspace = 3
    let today = Clock.day(Date())
    let yesterday = Clock.shift(today, -1)
    var earlier = try input.validated(running: false)
    earlier.stop = Clock.stamp(try Clock.set("14:12:34", on: yesterday))
    store.records = [earlier]
    store.day = today
    let empty = store.draft()
    XCTAssertEqual(empty.date, today)
    XCTAssertTrue(empty.start.isEmpty)
    store.editor = empty
    XCTAssertEqual(store.displayDay, today)

    var midnight = earlier
    midnight.stop = Clock.stamp(today)
    store.records.append(midnight)
    store.day = yesterday
    let draft = store.draft()
    XCTAssertEqual(Clock.day(draft.date), yesterday)
    XCTAssertEqual(draft.start, "14:12:34")
    XCTAssertEqual(Clock.day(draft.endDate), yesterday)
  }

  @MainActor func testCalendarDraftStaysOnRequestedDayAndUsesThatDaysLastStop() throws {
    let today = Clock.day(Date())
    let store = Store()
    store.calendarVisible = true
    store.workspace = 3
    var entry = try input.validated(running: false)
    let yesterday = Clock.shift(today, -1)
    entry.stop = Clock.stamp(try Clock.set("14:12:34", on: yesterday))
    store.records = [entry]
    let draft = store.draft(on: yesterday)
    XCTAssertEqual(Clock.day(draft.date), yesterday)
    XCTAssertEqual(draft.start, "14:12:34")
    XCTAssertEqual(Clock.day(store.draft(on: today).date), today)
    XCTAssertTrue(store.draft(on: today).start.isEmpty)
    let tomorrow = Clock.shift(today, 1)
    XCTAssertEqual(Clock.day(store.draft(on: tomorrow).date), tomorrow)
    XCTAssertTrue(store.draft(on: tomorrow).start.isEmpty)
  }
}
