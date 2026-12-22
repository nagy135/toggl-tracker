import Foundation

enum EntryField: String {
  case description = "Description"
  case project = "Project"
  case task = "Task"
  case billing = "Billing"
  case start = "Start"
  case end = "End"
  case duration = "Duration"
  case tags = "Tags"
}

extension Entry {
  // Compare the values being saved, independent of server metadata and timestamp formatting.
  func changes(from original: Entry) -> [EntryField] {
    var fields = [EntryField]()
    if (description ?? "") != (original.description ?? "") { fields.append(.description) }
    if project_id != original.project_id { fields.append(.project) }
    if task_id != original.task_id { fields.append(.task) }
    if billable != original.billable { fields.append(.billing) }
    if begin != original.begin { fields.append(.start) }
    if end != original.end { fields.append(.end) }
    if !running && !original.running && duration != original.duration { fields.append(.duration) }
    if Set(tags ?? []) != Set(original.tags ?? []) { fields.append(.tags) }
    return fields
  }
}

struct LocalChange: Codable, Identifiable {
  var original: Entry?
  var entry: Entry
  var deleted = false
  var uncertain = false
  var rejection: String?
  var id: Int { entry.id }

  // A deletion removes the remote version, even if a local edit preceded it.
  var reviewedEntry: Entry { deleted ? (original ?? entry) : entry }

  // Keep moved entries on their original day in both the review order and the row header.
  var reviewContext: Entry { original ?? entry }

  mutating func beginAttempt() {
    uncertain = true
    rejection = nil
  }

  mutating func rejected(_ error: RequestRejected) {
    uncertain = false
    rejection = error.localizedDescription
  }

  var missingDescription: Bool {
    !deleted && (entry.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  // Older helpers only return the HTTP status. Keep any more specific server message intact.
  var rejectionMessage: String? {
    guard let rejection, !deleted, let status = RequestRejected.genericValidationStatus(rejection)
    else { return rejection }
    if missingDescription {
      let suggestion = entry.project_id == nil ? "Enter a description."
        : "Choose Edit to use “\(entry.recordedChoice.title)” or write a custom description."
      return "Toggl rejected this entry (HTTP \(status)). Its description is empty. " + suggestion
    }
    if entry.project_id == nil {
      return "Toggl rejected this entry (HTTP \(status)). No project is selected. Check whether your workspace requires one."
    }
    if entry.task_id == nil {
      return "Toggl rejected this entry (HTTP \(status)). This entry has a project only. Check whether it requires a task."
    }
    return "Toggl rejected this entry (HTTP \(status)) without a specific reason. Check task access, billing and required tags."
  }

  // Only release the journal lock after a fresh read. Never send a write from this step.
  mutating func recheck(_ fresh: [Entry]) throws {
    guard uncertain else { return }
    if original == nil && fresh.contains(where: {
      $0.workspace_id == entry.workspace_id && $0.begin == entry.begin
    }) {
      throw Problem("An entry already starts at this time in Toggl. Compare it before discarding the local copy.")
    }
    var pending = self
    pending.uncertain = false
    try pending.check(fresh)
    self = pending
  }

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
  var reviewOrder: [LocalChange] {
    items.sorted { $0.reviewContext.begin < $1.reviewContext.begin }
  }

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
      let reverted = items[index].original.map { entry.changes(from: $0).isEmpty } ?? false
      if (delete && items[index].original == nil) || (!delete && reverted) {
        items.remove(at: index)
      } else {
        items[index].entry = entry
        items[index].deleted = delete
        items[index].rejection = nil
      }
    } else {
      if !delete, let old, entry.changes(from: old).isEmpty { return }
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
