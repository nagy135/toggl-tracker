import SwiftUI

struct Draft: Identifiable {
  let id = UUID()
  var choice: Choice
  var description = ""
  var tags = ""
  var billable: Bool
  var date: Date
  var start: String
  var stop: String
  var tomorrow = false
  var original: Entry?
  var timer = false
  var isRunningEdit: Bool { original?.running == true }

  init(
    choice: Choice, day: Date, entry: Entry? = nil, repeatEntry: Bool = false, timer: Bool = false
  ) {
    self.choice = choice
    self.timer = timer
    billable = entry?.billable ?? choice.billable
    description = entry?.description ?? ""
    tags = entry?.tags?.joined(separator: ", ") ?? ""
    original = repeatEntry ? nil : entry
    let now = Date()
    let today = Calendar.current.isDateInToday(day)
    let end = today ? now : (try? Clock.set("10:00:00", on: day)) ?? day
    let a = original?.begin ?? max(Clock.day(day), end.addingTimeInterval(-3600))
    let b = original?.end ?? end
    date = a
    start = Clock.time(a)
    stop = Clock.time(b)
    tomorrow = !Calendar.current.isDate(a, inSameDayAs: b)
  }
  func input() throws -> LogInput {
    let a = timer ? Date() : try Clock.set(start, on: date)
    let b =
      timer || isRunningEdit ? nil : try Clock.set(stop, on: Clock.shift(date, tomorrow ? 1 : 0))
    let tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter {
      !$0.isEmpty
    }
    let result = LogInput(
      workspace_id: choice.workspace_id, description: description, start: Clock.stamp(a),
      stop: b.map(Clock.stamp),
      project_id: choice.project_id, task_id: choice.task_id, billable: billable, tags: tags)
    _ = try result.validated(running: timer || isRunningEdit)
    return result
  }
}

@MainActor
final class Store: ObservableObject {
  @Published var connected = UserDefaults.standard.bool(forKey: "connected")
  @Published var demo = !UserDefaults.standard.bool(forKey: "connected")
  @Published var spaces = [Workspace]()
  @Published var workspace = UserDefaults.standard.integer(forKey: "workspace")
  @Published var day = Clock.day(Date())
  @Published var choices = [Choice]()
  @Published var records = [Entry]()
  @Published var active: Entry?
  @Published var issue: String?
  @Published var editor: Draft?
  @Published var showAccount = false
  @Published var loading = false
  @Published var saving = false
  @Published var selected: String?
  @Published var focusedEntry: Int?
  @Published var updated: Date?
  private var catalogueChoices = [Choice]()
  private var generation = 0
  private var observer: NSObjectProtocol?
  private var pending: Task<Void, Never>?
  private var service: Service { Service(demo: demo) }
  var available: [Choice] { choices.filter { $0.workspace_id == workspace } }
  var currentChoice: Choice {
    available.first { $0.id == selected } ?? available.first ?? Choice.none(workspace)
  }
  var history: [Entry] {
    let range = Clock.historyRange(today: Date())
    return records.filter { $0.workspace_id == workspace && range.contains($0.begin) }
      .sorted { $0.begin > $1.begin }
  }
  private func rankChoices() {
    let range = Clock.historyRange(today: Date())
    choices = Choice.ranked(catalogueChoices, history: records.filter { range.contains($0.begin) })
  }
  var shown: [Entry] {
    let end = Clock.shift(day, 1)
    return records.filter {
      $0.workspace_id == workspace && $0.begin < end && ($0.end ?? Date()) > day
    }
    .sorted { $0.begin > $1.begin }
  }

  func boot() {
    guard observer == nil else { return }
    observe()
    refresh(catalogue: true)
  }
  private func observe() {
    let center = DistributedNotificationCenter.default()
    if let observer { center.removeObserver(observer) }
    observer = center.addObserver(forName: Change.name(demo: demo), object: nil, queue: .main) {
      [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        self.pending?.cancel()
        self.pending = Task {
          do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
          self.refresh()
        }
      }
    }
  }

  func switchMode(_ isDemo: Bool) {
    demo = isDemo
    workspace = isDemo ? 1 : UserDefaults.standard.integer(forKey: "workspace")
    focusedEntry = nil
    selected = nil
    catalogueChoices = []
    choices = []
    spaces = []
    records = []
    active = nil
    updated = nil
    editor = nil
    day = Clock.day(Date())
    observe()
    refresh(catalogue: true)
  }

  func chooseWorkspace(_ id: Int) {
    workspace = id
    focusedEntry = nil
    selected = nil
    if !demo { UserDefaults.standard.set(id, forKey: "workspace") }
  }
  func navigate(_ date: Date) {
    focusedEntry = nil
    day = Clock.day(date)
    refresh()
  }
  func refresh(catalogue: Bool = false) {
    generation += 1
    let revision = generation
    let api = service
    let today = Clock.day(Date())
    let requested = day
    loading = true
    issue = nil
    Task {
      defer { if revision == generation { loading = false } }
      do {
        var spaces = self.spaces
        var options = catalogueChoices
        if catalogue || spaces.isEmpty || options.isEmpty {
          spaces = try await api.workspaces()
          guard let first = spaces.first else { throw Problem("No accessible workspaces.") }
          guard revision == generation else { return }
          self.spaces = spaces
          if !spaces.contains(where: { $0.id == workspace }) { chooseWorkspace(first.id) }
          options = try await api.catalogue(spaces)
        }
        guard revision == generation else { return }
        let range = Clock.historyRange(today: today)
        // Include one extra day for entries spanning the first midnight.
        var entries = try await api.entries(
          from: Clock.shift(range.lowerBound, -1), until: range.upperBound)
        if !range.contains(requested) {
          let others = try await api.entries(
            from: Clock.shift(requested, -1), until: Clock.shift(requested, 1))
          let seen = Set(entries.map(\.id))
          entries += others.filter { !seen.contains($0.id) }
        }
        let timer = try await api.current()
        guard revision == generation else { return }
        entries.removeAll { $0.running || $0.id == timer?.id }
        if let timer { entries.append(timer) }
        active = timer
        catalogueChoices = options
        records = entries
        rankChoices()
        updated = Date()
      } catch {
        if revision == generation { issue = error.localizedDescription }
      }
    }
  }
  func resolve(_ e: Entry) -> Choice {
    choices.first { $0.id == e.key } ?? e.recordedChoice
  }
  func save(_ draft: Draft) async throws {
    let value = try draft.input()
    guard !saving else { throw Problem("Please wait for the previous change.") }
    saving = true
    defer { saving = false }
    if let old = draft.original, !records.contains(old) {
      throw Problem("This entry changed. Reopen it before saving.")
    }
    if draft.timer, try await service.current() != nil {
      refresh()
      throw Problem("Stop your running timer first.")
    }
    let entry = try await service.save(
      value, id: draft.original?.id, running: draft.timer || draft.isRunningEdit)
    editor = nil
    selected = entry.key
    day = Clock.day(entry.begin)
    apply(entry)
  }
  func apply(_ entry: Entry) {
    records.removeAll { $0.id == entry.id }
    records.append(entry)
    if entry.running { active = entry } else if active?.id == entry.id { active = nil }
    rankChoices()
    refresh()
  }
  func stop() {
    guard let active, !saving else { return }
    saving = true
    Task {
      defer { saving = false }
      do { apply(try await service.stop(active.workspace_id, active.id)) } catch {
        issue = error.localizedDescription
      }
    }
  }
  func remove(_ e: Entry) async throws {
    guard records.contains(e), !saving else { throw Problem("Refresh before deleting this entry.") }
    saving = true
    defer { saving = false }
    try await service.delete(e.workspace_id, e.id)
    records.removeAll { $0.id == e.id }
    rankChoices()
    editor = nil
    refresh()
  }
}
