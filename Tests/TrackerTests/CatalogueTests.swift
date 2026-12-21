import Foundation
import XCTest

@testable import Tracker

extension TrackerTests {
  func testCatalogueLoadsAllPagesAndKeepsUntrackedTasks() async throws {
    let projects = try await CataloguePages.all(Project.self) { page, _ in
      XCTAssertLessThanOrEqual(page, 2)
      return Data("""
        [{"id":\(page + 76),"workspace_id":3,"name":"Product \(page)","total_count":2}]
        """.utf8)
    }
    let tasks = try await CataloguePages.all(Job.self) { page, _ in
      XCTAssertLessThanOrEqual(page, 2)
      return Data("""
        {"total_count":2,"per_page":1,"data":[
          {"id":\(page + 20),"project_id":\(page + 76),"name":"Design \(page)","active":true}
        ]}
        """.utf8)
    }
    let all = Choice.catalogue(projects: projects, jobs: tasks, workspaces: spaces)
    let choices = Choice.ranked(all, history: [try input.validated(running: false)])
    XCTAssertEqual(choices.first?.task_id, 21)
    let matches = choices.filter { $0.matches("design 2 product") }
    XCTAssertEqual(matches.map(\.task_id), [22])
    XCTAssertNil(matches.first?.last_used)
  }

  func testIncompleteCatalogueDoesNotReplaceLastCompleteCopy() async throws {
    do {
      _ = try await CataloguePages.all(Job.self) { _, _ in
        Data(#"{"total_count":2,"data":[{"id":21,"project_id":77,"name":"Review"}]}"#.utf8)
      }
      XCTFail("Repeated pages should not count as complete")
    } catch is Problem {}
  }

  func testCatalogueRestoresOlderUsesAndIsolatesChanges() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "catalogue.json")
    var catalogue = TaskCatalogue()
    catalogue.setWorkspaces(spaces)
    catalogue.choices = Choice.catalogue(
      projects: [project], jobs: [
        job, Job(id: 22, name: "Build", project_id: 77), Job(id: 23, name: "Audit", project_id: 77),
      ], workspaces: spaces)
    catalogue.refreshed = Date()
    var old = try input.validated(running: false)
    old.id = 1
    catalogue.remember([old], replacing: Clock.historyRange(today: old.begin))
    try catalogue.save(to: file)
    var restored = TaskCatalogue.load(from: file)
    XCTAssertFalse(restored.needsRefresh)
    var recent = old
    recent.id = 2
    recent.task_id = 22
    recent.start = Clock.stamp(Clock.shift(old.begin, 50))
    restored.remember([recent], replacing: Clock.historyRange(today: recent.begin))
    let ranked = restored.ranked(history: [])
    XCTAssertEqual(ranked.compactMap(\.task_id), [22, 21, 23])
    XCTAssertEqual(ranked[1].last_used, old.start)
    XCTAssertTrue(ranked.contains { $0.matches("Atlas Audit") && $0.last_used == nil })
    var pending = ChangeSet()
    try pending.stage(recent, replacing: recent, delete: true)
    XCTAssertEqual(restored.ranked(history: [], changes: pending).first?.task_id, 21)
    XCTAssertEqual(restored.ranked(history: []).first?.task_id, 22)
    restored.setWorkspaces([Workspace(id: 4, name: "Another workspace")])
    XCTAssertTrue(restored.needsRefresh)
    XCTAssertEqual(restored.ranked(history: [recent]), [.none(4)])
  }
}
