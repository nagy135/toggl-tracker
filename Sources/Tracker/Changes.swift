import Foundation

struct LocalChange: Codable, Identifiable {
  var original: Entry?
  var entry: Entry
  var deleted = false
  var uncertain = false
  var id: Int { entry.id }

  // A deletion removes the remote version, even if a local edit preceded it.
  var reviewedEntry: Entry { deleted ? (original ?? entry) : entry }

  func check(_ fresh: [Entry]) throws {
    guard !uncertain else {
      throw Problem(
        "Previous sync outcome unknown. Check Toggl before discarding the local change.")
    }
    if let original {
      guard fresh.contains(original) else {
        throw Problem("This entry changed in Toggl. Review it before discarding your local edit.")
      }
    }
    if original == nil
      && fresh.contains(where: {
        $0.key == entry.key && $0.begin == entry.begin && $0.end == entry.end
      })
    {
      throw Problem(
        "This time is already logged for this task. Review the local entry before syncing.")
    }
    if entry.running && fresh.contains(where: { $0.running && $0.id != id }) {
      throw Problem("There is another running timer in Toggl.")
    }
  }

  var input: LogInput {
    LogInput(
      workspace_id: entry.workspace_id, description: entry.description ?? "",
      start: entry.start, stop: entry.stop, project_id: entry.project_id, task_id: entry.task_id,
      billable: entry.billable ?? true, tags: entry.tags)
  }
}

struct ChangeSet: Codable {
  var items = [LocalChange]()
  var syncOrder: [LocalChange] {
    items.sorted { !$0.entry.running && $1.entry.running }
  }

  func merged(with remote: [Entry]) -> [Entry] {
    let ids = Set(items.map(\.id))
    return remote.filter { !ids.contains($0.id) } + items.filter { !$0.deleted }.map(\.entry)
  }

  mutating func stage(_ entry: Entry, replacing old: Entry?, delete: Bool = false) throws {
    if let index = items.firstIndex(where: { $0.id == entry.id }) {
      guard !items[index].uncertain else {
        throw Problem("Review the last sync before changing this entry.")
      }
      if (delete && items[index].original == nil) || (!delete && items[index].original == entry) {
        items.remove(at: index)
      } else {
        items[index].entry = entry
        items[index].deleted = delete
      }
    } else {
      items.append(LocalChange(original: old, entry: entry, deleted: delete))
    }
  }
  static func file(demo: Bool) -> URL {
    URL.applicationSupportDirectory.appending(path: "TogglTracker")
      .appending(path: demo ? "demo-changes.json" : "changes.json")
  }
  static func load(from file: URL) throws -> Self {
    guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
  }
  func save(to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(self)
    try data.write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
}
