import SwiftUI

@MainActor
final class Store: ObservableObject {
  @Published var connected = UserDefaults.standard.bool(forKey: "connected")
  @Published var demo = !UserDefaults.standard.bool(forKey: "connected")
  @Published var spaces = [Workspace]()
  @Published var workspace = UserDefaults.standard.integer(forKey: "workspace")
  @Published var calendarVisible = false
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
  @Published var review = false
  @Published private(set) var changes = ChangeSet()
  private var remote = [Entry]()
  private var localError: String?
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
    loadMode()
  }
  private func loadMode() {
    remote = []
    changes = ChangeSet()
    localError = nil
    do { changes = try ChangeSet.load(from: ChangeSet.file(demo: demo)) } catch {
      localError = "Could not read local changes. Saving is disabled to protect them."
    }
    rebuild()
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
    guard !saving else { return }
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
    loadMode()
  }

  func chooseWorkspace(_ id: Int) {
    workspace = id
    focusedEntry = nil
    selected = nil
    if !demo { UserDefaults.standard.set(id, forKey: "workspace") }
  }
  func showTracking(on date: Date) {
    calendarVisible = false
    navigate(date)
  }

  func navigate(_ date: Date) {
    focusedEntry = nil
    day = Clock.day(date)
    refresh()
  }
  func refresh(catalogue: Bool = false) {
    guard !saving else { return }
    generation += 1
    let revision = generation
    let api = service
    let today = Clock.day(Date())
    let requested = calendarVisible ? Clock.week(containing: day) : day..<Clock.shift(day, 1)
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
        if requested.lowerBound < range.lowerBound || requested.upperBound > range.upperBound {
          let others = try await api.entries(
            from: Clock.shift(requested.lowerBound, -1), until: requested.upperBound)
          let seen = Set(entries.map(\.id))
          entries += others.filter { !seen.contains($0.id) }
        }
        let timer = try await api.current()
        guard revision == generation else { return }
        entries.removeAll { $0.running || $0.id == timer?.id }
        if let timer { entries.append(timer) }
        catalogueChoices = options
        remote = entries
        rebuild()
        issue = localError
        updated = Date()
      } catch {
        if revision == generation { issue = error.localizedDescription }
      }
    }
  }
  func resolve(_ e: Entry) -> Choice {
    choices.first { $0.id == e.key } ?? e.recordedChoice
  }
  func draft(_ choice: Choice? = nil, on date: Date? = nil) -> Draft {
    let target = date ?? day
    // A previous day's last stop must never move a calendar draft off its chosen date.
    let candidates =
      calendarVisible
      ? records.filter { $0.end.map { Calendar.current.isDate($0, inSameDayAs: target) } == true }
      : records
    return Draft(choice: choice ?? currentChoice, day: target, records: candidates)
  }

  func isLocal(_ entry: Entry) -> Bool { changes.items.contains { $0.id == entry.id } }

  private func rebuild() {
    records = changes.merged(with: remote)
    active = records.first(where: \.running)
    rankChoices()
  }

  private func persist(_ next: ChangeSet) throws {
    if let localError { throw Problem(localError) }
    try next.save(to: ChangeSet.file(demo: demo))
    changes = next
    rebuild()
  }

  private func stage(_ entry: Entry, replacing old: Entry?, delete: Bool = false) throws {
    guard !saving else { throw Problem("Please wait for sync to finish.") }
    if let old, !records.contains(old) {
      throw Problem("This entry changed. Reopen it before saving.")
    }
    var next = changes
    try next.stage(entry, replacing: old, delete: delete)
    try persist(next)
    editor = nil
  }

  func save(_ draft: Draft) throws {
    if draft.timer && active != nil { throw Problem("Stop your running timer first.") }
    let input = try draft.input()
    var entry = try input.validated(running: draft.running)
    entry.id = draft.original?.id ?? -(Int.random(in: 1...Int.max))
    entry.user_id = draft.original?.user_id ?? remote.compactMap(\.user_id).first
    entry.project_name = draft.choice.project
    entry.task_name = draft.choice.task
    entry.client_name = draft.choice.client
    entry.project_color = draft.choice.color
    entry.at = draft.original?.at
    entry.task_active = draft.original?.key == entry.key ? draft.original?.task_active : true
    try stage(entry, replacing: draft.original)
    selected = entry.key
    let destination = Clock.day(entry.begin)
    let needsRefresh =
      calendarVisible ? !Clock.week(containing: day).contains(destination) : destination != day
    day = destination
    focusedEntry = entry.id
    if needsRefresh { refresh() }
  }

  func stop() {
    guard let active else { return }
    var finished = active
    finished.duration = max(1, Int(Date().timeIntervalSince(active.begin)))
    finished.stop = Clock.stamp(active.begin.addingTimeInterval(Double(finished.duration)))
    do { try stage(finished, replacing: active) } catch { issue = error.localizedDescription }
  }

  func remove(_ entry: Entry) throws {
    try stage(entry, replacing: entry, delete: true)
  }

  func discard(_ item: LocalChange) {
    guard !saving else { return }
    var next = changes
    next.items.removeAll { $0.id == item.id }
    do {
      try persist(next)
      issue = nil
      if next.items.isEmpty { review = false }
      refresh()
    } catch { issue = error.localizedDescription }
  }

  func sync() async {
    guard !saving, !changes.items.isEmpty else { return }
    saving = true
    generation += 1
    loading = false
    issue = nil
    review = false
    let api = service
    defer { saving = false }
    do {
      // Check the original versions before sending any changes, including edits moved to other days.
      if !demo && AccountHelper.executable != nil {
        let status: [String: String] = try await AccountHelper.call(["status"])
        guard status["access"] == Permission.write.rawValue else {
          throw Problem("The account helper needs Read and write access to sync.")
        }
      }
      let days = Set(changes.items.map { Clock.day(($0.original ?? $0.entry).begin) })
      var fresh = [Entry]()
      for day in days {
        fresh += try await api.entries(from: day, until: Clock.shift(day, 1))
      }
      fresh.removeAll(where: \.running)
      if let current = try await api.current() { fresh.append(current) }
      let batch = changes.syncOrder
      for item in batch {
        guard spaces.contains(where: { $0.id == item.entry.workspace_id }) else {
          throw Problem("Workspace unavailable. Check your account.")
        }
        if let owner = item.entry.user_id, let current = remote.compactMap(\.user_id).first,
          current != owner
        {
          throw Problem("Local changes belong to another account.")
        }
        var snapshot = fresh
        if let running = fresh.first(where: \.running),
          batch.contains(where: { $0.id == running.id && !$0.entry.running })
            && item.id != running.id
        {
          snapshot.removeAll { $0.id == running.id }
        }
        try item.check(snapshot)
        if item.original != nil && item.entry.running && AccountHelper.executable != nil && !demo {
          throw Problem("Stop the running timer to sync its edits.")
        }
        if !item.deleted { _ = try item.input.validated(running: item.entry.running) }
      }
      for item in batch {
        // Journal the attempt first, so an ambiguous response cannot duplicate an entry on retry.
        var next = changes
        guard let index = next.items.firstIndex(where: { $0.id == item.id }) else { continue }
        next.items[index].uncertain = true
        try persist(next)
        let result: Entry?
        if item.deleted {
          try await api.delete(item.entry.workspace_id, item.id)
          result = nil
        } else {
          result = try await api.save(
            item.input, id: item.original?.id, running: item.entry.running)
        }
        remote.removeAll { $0.id == item.id }
        if let result { remote.append(result) }
        next.items.remove(at: index)
        try persist(next)
      }
      saving = false
      refresh()
    } catch {
      issue = error.localizedDescription
    }
  }
}
