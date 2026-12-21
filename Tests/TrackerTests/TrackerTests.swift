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
