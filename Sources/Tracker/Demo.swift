import Foundation

enum Demo {
  static let workspaces = [Workspace(id: 1, name: "Studio · Demo")]
  static let choices: [Choice] = [
    .none(1),
    Choice(
      workspace_id: 1, project_id: 10, task_id: 101, project: "Field guide", task: "Map editor",
      client: "Trailworks", color: "#476BE5", billable: true),
    Choice(
      workspace_id: 1, project_id: 10, task_id: 102, project: "Field guide", task: "Design review",
      client: "Trailworks", color: "#476BE5", billable: true),
    Choice(
      workspace_id: 1, project_id: 20, task_id: 201, project: "Beacon", task: "Prototype",
      client: "Harbor", color: "#038C81", billable: true),
    Choice(
      workspace_id: 1, project_id: 30, task_id: 301, project: "Studio", task: "Planning",
      color: "#BD6B28", billable: false),
    Choice(
      workspace_id: 1, project_id: 40, task_id: 401, project: "Library", task: "Accessibility",
      client: "Northwind", color: "#995FD0", billable: true),
    Choice(
      workspace_id: 1, project_id: 20, task_id: 202, project: "Beacon", task: "User testing",
      client: "Harbor", color: "#038C81", billable: true),
    Choice(
      workspace_id: 1, project_id: 10, task_id: 103, project: "Field guide", task: "Release notes",
      client: "Trailworks", color: "#476BE5", billable: true),
  ]
  static func fill(_ entry: inout Entry) throws {
    guard let c = choices.first(where: { $0.id == entry.key }) else {
      throw Problem("Select a demo project and task.")
    }
    entry.project_name = c.project
    entry.task_name = c.task
    entry.project_color = c.color
    entry.client_name = c.client
    entry.at = Clock.stamp(Date())
  }
  static func seed() throws -> [Entry] {
    let samples = [
      ("09:02:17", "09:29:31", 4, "Plan the release with the team"),
      ("09:29:31", "11:06:13", 1, "Snap waypoints to nearby trails"),
      ("11:17:23", "12:01:47", 2, "Review the elevation chart"),
      ("13:05:16", "14:03:25", 5, "Check keyboard navigation"),
      ("14:05:49", "15:36:51", 3, "Test the offline prototype"),
    ]
    return try samples.enumerated().map { i, s in
      let a = try Clock.set(s.0, on: Date())
      let b = try Clock.set(s.1, on: Date())
      let c = choices[s.2]
      var e = Entry(
        id: i + 1, workspace_id: 1, start: Clock.stamp(a), stop: Clock.stamp(b),
        duration: Int(b.timeIntervalSince(a)),
        description: s.3, project_id: c.project_id, task_id: c.task_id, billable: c.billable)
      try fill(&e)
      return e
    }
  }
  private static func access<T>(_ write: Bool, _ body: (inout [Entry]) throws -> T) throws -> T {
    let dir = URL.applicationSupportDirectory.appending(path: "TogglTracker")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let lock = open(dir.appending(path: "demo.lock").path, O_CREAT | O_RDWR, 0o600)
    guard lock >= 0 else { throw Problem("Could not open demo storage.") }
    defer { close(lock) }
    guard flock(lock, LOCK_EX) == 0 else { throw Problem("Demo file busy.") }
    let file = dir.appending(path: "demo.json")
    let exists = FileManager.default.fileExists(atPath: file.path)
    var entries =
      try exists ? JSONDecoder().decode([Entry].self, from: Data(contentsOf: file)) : seed()
    let value = try body(&entries)
    if write || !exists { try JSONEncoder().encode(entries).write(to: file, options: .atomic) }
    return value
  }
  static func read() throws -> [Entry] { try access(false) { $0 } }
  static func save(_ input: LogInput, id: Int?, running: Bool) throws -> Entry {
    try access(true) { list in
      var e = try input.validated(running: running)
      if let id {
        guard let old = list.first(where: { $0.id == id && $0.workspace_id == e.workspace_id })
        else { throw Problem("Entry not found.") }
        e.tags = input.tags ?? old.tags
        list.removeAll { $0.id == id }
      }
      if running && list.contains(where: \.running) {
        throw Problem("Stop your running timer first.")
      }
      e.id = id ?? ((list.map(\.id).max() ?? 0) + 1)
      try fill(&e)
      list.append(e)
      return e
    }
  }
  static func stop(_ w: Int, _ id: Int) throws -> Entry {
    try access(true) { list in
      guard let i = list.firstIndex(where: { $0.id == id && $0.workspace_id == w && $0.running })
      else { throw Problem("No matching timer.") }
      list[i].duration = max(1, Int(Date().timeIntervalSince(list[i].begin)))
      list[i].stop = Clock.stamp(list[i].begin.addingTimeInterval(Double(list[i].duration)))
      return list[i]
    }
  }
  static func delete(_ w: Int, _ id: Int) throws {
    try access(true) { list in
      guard let i = list.firstIndex(where: { $0.id == id && $0.workspace_id == w }) else {
        throw Problem("No matching entry.")
      }
      list.remove(at: i)
    }
  }
}
