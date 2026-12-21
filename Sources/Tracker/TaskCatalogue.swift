import Foundation

struct TaskCatalogue: Codable {
  var spaces: [Workspace] = []
  var choices: [Choice] = []
  var refreshed: Date?
  private var lastUsed: [String: String] = [:]

  static let file = URL.applicationSupportDirectory.appending(path: "TogglTracker/catalogue.json")

  static func load(from url: URL = file) -> Self {
    (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))) ?? Self()
  }

  func save(to url: URL = file) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(self).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  static func clear() throws {
    if FileManager.default.fileExists(atPath: file.path) {
      try FileManager.default.removeItem(at: file)
    }
  }

  mutating func setWorkspaces(_ available: [Workspace]) {
    let ids = Set(available.map(\.id))
    if ids != Set(spaces.map(\.id)) { refreshed = nil }
    spaces = available
    choices.removeAll { !ids.contains($0.workspace_id) }
    for id in ids where !choices.contains(where: { $0.workspace_id == id }) {
      choices.append(.none(id))
    }
  }

  var needsRefresh: Bool {
    guard let refreshed else { return true }
    return Date().timeIntervalSince(refreshed) >= 6 * 3600
  }

  // Keep only the most recent use, never time descriptions or pending edits.
  mutating func remember(_ entries: [Entry], replacing range: Range<Date>) {
    let lower = Clock.stamp(range.lowerBound)
    let upper = Clock.stamp(range.upperBound)
    lastUsed = lastUsed.filter { $0.value < lower || $0.value >= upper }
    for entry in entries where entry.activeTask {
      lastUsed[entry.key] = max(lastUsed[entry.key] ?? "", Clock.stamp(entry.begin))
    }
  }

  func ranked(history: [Entry], changes: ChangeSet = ChangeSet()) -> [Choice] {
    var usage = lastUsed
    for original in changes.items.compactMap(\.original) where usage[original.key] == Clock.stamp(original.begin) {
      usage[original.key] = nil
    }
    let options = choices.map { choice in
      var option = choice
      option.last_used = usage[choice.id]
      return option
    }
    return Choice.ranked(options, history: history)
  }
}

// Workspace task pages carry a top-level count. Projects may carry it on each item.
enum CataloguePages {
  static func all<Item: Identifiable & Decodable>(
    _ type: Item.Type, load: (Int, Int) async throws -> Data
  ) async throws -> [Item] {
    let size = 200
    var items = [Item]()
    var seen = Set<Item.ID>()
    var page = 1
    while true {
      let bytes = try await load(page, size)
      let response = try JSONDecoder().decode(CollectionResponse<Item>.self, from: bytes)
      let total = response.total ?? (response.items.first as? Project)?.total_count
      let fresh = response.items.filter { seen.insert($0.id).inserted }
      items += fresh
      if let total {
        if items.count >= total { return items }
      } else if response.items.count < (response.pageSize ?? size) {
        return items
      }
      guard !fresh.isEmpty else { throw Problem("Toggl returned an incomplete task catalog.") }
      page += 1
    }
  }
}
