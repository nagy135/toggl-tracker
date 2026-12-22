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
  @Published var editor: Draft? {
    didSet {
      previewDay = nil
      previewEntry = nil
      if let editor { preview(editor) }
    }
  }
  @Published private var previewDay: Date?
  @Published private(set) var previewEntry: Entry?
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
  private var catalogue = TaskCatalogue()
  @Published private var catalogueRefresh: Task<Void, Never>?
  var refreshing: Bool { loading || catalogueRefresh != nil }
  private var catalogueError: String?
  private var lastAttempt: Date?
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
    choices = catalogue.ranked(history: records, changes: changes)
  }
  func boot() {
    guard observer == nil else { return }
    loadMode()
  }
  private func loadMode() {
    catalogueRefresh?.cancel()
    catalogueRefresh = nil
    catalogueError = nil
    lastAttempt = nil
    catalogue = demo ? TaskCatalogue() : TaskCatalogue.load()
    spaces = catalogue.spaces
    if let first = spaces.first, !spaces.contains(where: { $0.id == workspace }) {
      chooseWorkspace(first.id)
    }
    remote = []
    changes = ChangeSet()
    localError = nil
    do { changes = try ChangeSet.load(from: ChangeSet.file(demo: demo)) } catch {
      localError = "Could not read local changes. Saving is disabled to protect them."
    }
    rebuild()
    observe()
    refresh()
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
  private func cacheCatalogue() {
    guard !demo else { return }
    do { try catalogue.save() } catch {
      catalogueError = "Could not save the local task catalog. \(error.localizedDescription)"
    }
  }

  // Navigating to another date must not cancel an in-progress catalog download.
  private func refreshCatalogue(_ available: [Workspace]) {
    guard catalogueRefresh == nil else { return }
    let api = service
    lastAttempt = Date()
    catalogueRefresh = Task {
      do {
        let options = try await api.catalogue(available)
        guard !Task.isCancelled else { return }
        catalogue.choices = options
        catalogue.refreshed = Date()
        catalogueError = nil
        cacheCatalogue()
        rankChoices()
      } catch {
        guard !Task.isCancelled else { return }
        catalogueError = "Task catalog refresh failed. \(error.localizedDescription)"
      }
      catalogueRefresh = nil
      if let catalogueError { issue = catalogueError }
    }
  }

  private func visibleRange(on date: Date) -> Range<Date> {
    calendarVisible ? Clock.week(containing: date) : date..<Clock.shift(date, 1)
  }

  func refreshPreviewIfNeeded() {
    let range = visibleRange(on: displayDay)
    let history = Clock.historyRange(today: Date())
    guard range != visibleRange(on: day),
      range.lowerBound < history.lowerBound || range.upperBound > history.upperBound else { return }
    refresh()
  }

  func refresh(catalogue forceCatalogue: Bool = false) {
    guard !saving else { return }
    generation += 1
    let revision = generation
    let api = service
    let today = Clock.day(Date())
    // Keep the original day available for Cancel and for validating a moved entry.
    let requested = Set([visibleRange(on: day), visibleRange(on: displayDay)])
    let retryDue = lastAttempt.map { Date().timeIntervalSince($0) > 300 } ?? true
    let fetchTasks = forceCatalogue || (catalogue.needsRefresh && retryDue)
    loading = true
    issue = nil
    Task {
      defer { if revision == generation { loading = false } }
      do {
        if spaces.isEmpty || fetchTasks || updated == nil {
          let available = try await api.workspaces()
          guard revision == generation else { return }
          guard let first = available.first else { throw Problem("No accessible workspaces.") }
          spaces = available
          catalogue.setWorkspaces(available)
          if !spaces.contains(where: { $0.id == workspace }) { chooseWorkspace(first.id) }
          if fetchTasks || (catalogue.needsRefresh && retryDue) { refreshCatalogue(available) }
          rankChoices()
        }
        let range = Clock.historyRange(today: today)
        // Seed older usage once, then keep the last use when it leaves the History tab.
        let start = Clock.shift(today, updated == nil && catalogue.refreshed == nil ? -89 : -30)
        var entries = try await api.entries(from: start, until: range.upperBound)
        for window in requested where window.lowerBound < start || window.upperBound > range.upperBound {
          let others = try await api.entries(
            from: Clock.shift(window.lowerBound, -1), until: window.upperBound)
          let seen = Set(entries.map(\.id))
          entries += others.filter { !seen.contains($0.id) }
        }
        let timer = try await api.current()
        guard revision == generation else { return }
        entries.removeAll { $0.running || $0.id == timer?.id }
        if let timer { entries.append(timer) }
        catalogue.remember(entries, replacing: start..<range.upperBound)
        cacheCatalogue()
        remote = entries
        rebuild()
        issue = localError ?? catalogueError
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
    Draft(choice: choice ?? currentChoice, day: date ?? day, records: records)
  }

  // Keep the last valid time preview only while editing the same day.
  func preview(_ draft: Draft) {
    guard editor?.id == draft.id, !draft.timer else { return }
    let date = Clock.day(draft.date)
    if previewDay != date {
      previewDay = date
      previewEntry = nil
    }
    guard let entry = try? draft.entry(), entry != previewEntry else { return }
    previewEntry = entry
  }

  var displayDay: Date { previewDay ?? day }

  private func displayedEntries(in range: Range<Date>) -> [Entry] {
    var entries = records.filter {
      $0.workspace_id == workspace && $0.id != previewEntry?.id
        && $0.begin < range.upperBound && ($0.end ?? .distantFuture) > range.lowerBound
    }
    if let previewEntry { entries.append(previewEntry) }
    return entries
  }

  var calendarEntries: [Entry] {
    displayedEntries(in: Clock.week(containing: displayDay))
  }

  var shown: [Entry] {
    let start = displayDay
    return displayedEntries(in: start..<Clock.shift(start, 1))
      .sorted { $0.begin == $1.begin ? $0.id < $1.id : $0.begin < $1.begin }
  }

  // A touching end and start are consecutive, not an overlap.
  func previewOverlaps(now: Date) -> [Int: Range<Date>] {
    guard let draft = previewEntry else { return [:] }
    let start = draft.begin
    let end = draft.end ?? now
    var overlaps = [Int: Range<Date>]()
    for entry in records where entry.workspace_id == draft.workspace_id && entry.id != draft.id {
      let lower = max(start, entry.begin)
      let upper = min(end, entry.end ?? now)
      if lower < upper { overlaps[entry.id] = lower..<upper }
    }
    return overlaps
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
    var entry = try draft.entry()
    if draft.original == nil { entry.id = -(Int.random(in: 1...Int.max)) }
    if entry.user_id == nil { entry.user_id = remote.compactMap(\.user_id).first }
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

  func discard(_ items: [LocalChange]) {
    guard !saving, !items.isEmpty else { return }
    let ids = Set(items.map(\.id))
    var next = changes
    next.items.removeAll { ids.contains($0.id) }
    do {
      try persist(next)
      issue = nil
      if next.items.isEmpty { review = false }
      refresh()
    } catch { issue = error.localizedDescription }
  }

  private func freshEntries(for items: [LocalChange]) async throws -> [Entry] {
    let api = service
    let days = Set(items.map { Clock.day(($0.original ?? $0.entry).begin) })
    var fresh = [Entry]()
    for day in days {
      fresh += try await api.entries(from: day, until: Clock.shift(day, 1))
    }
    fresh.removeAll(where: \.running)
    if let current = try await api.current() { fresh.append(current) }
    return fresh
  }

  func recheck(_ item: LocalChange) async throws {
    guard !saving, !loading,
      let index = changes.items.firstIndex(where: { $0.id == item.id && $0.uncertain })
    else { return }
    saving = true
    defer { saving = false }
    let fresh = try await freshEntries(for: [item])
    var next = changes
    try next.items[index].recheck(fresh)
    try persist(next)
    issue = nil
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
      let fresh = try await freshEntries(for: changes.items)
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
        next.items[index].beginAttempt()
        try persist(next)
        let result: Entry?
        do {
          if item.deleted {
            try await api.delete(item.entry.workspace_id, item.id)
            result = nil
          } else {
            result = try await api.save(
              item.input, id: item.original?.id, running: item.entry.running)
          }
        } catch let error as RequestRejected {
          next.items[index].rejected(error)
          try persist(next)
          review = true
          return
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
