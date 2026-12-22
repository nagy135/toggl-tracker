import Foundation

struct Draft: Identifiable, Equatable {
  let id = UUID()
  var choice: Choice {
    didSet {
      guard choice.id != oldValue.id else { return }
      billable = choice.id == original?.key ? original?.billable ?? choice.billable : choice.billable
    }
  }
  var billable: Bool
  var includeTitle = true
  var notes = ""
  private static let separator = " – "

  var emptyCustomDescription: Bool {
    !includeTitle && choice.project_id != nil && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var description: String {
    guard includeTitle, choice.project_id != nil else { return notes }
    return notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? choice.title : choice.title + Self.separator + notes
  }

  var original: Entry?
  var timer: Bool
  var date: Date
  var endDate: Date
  var start: String
  var stop: String
  var duration: String
  private var repeated: Entry?
  var isRunningEdit: Bool { original?.running == true }
  var running: Bool { timer || isRunningEdit }

  init(
    choice: Choice, day: Date, entry: Entry? = nil, repeatEntry: Bool = false,
    timer: Bool = false, records: [Entry] = [], now: Date = Date()
  ) {
    self.choice = choice
    self.timer = timer
    original = repeatEntry ? nil : entry
    repeated = repeatEntry ? entry : nil
    billable = original?.billable ?? choice.billable
    if let entry {
      let text = entry.description ?? ""
      let prefix = choice.title + Self.separator
      // Older local entries displayed the title but stored an empty description.
      // Offer that title on edit, without rewriting the journal or synced entries.
      if (entry.id < 0 || repeatEntry) && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        includeTitle = true
      } else if choice.project_id != nil && text.hasPrefix(prefix) && text.count > prefix.count {
        notes = String(text.dropFirst(prefix.count))
      } else if choice.project_id == nil || text != choice.title {
        includeTitle = false
        notes = text
      }
    }
    let midnight = Clock.day(day)
    let selectedDay = midnight..<Clock.shift(midnight, 1)
    let today = selectedDay.contains(now)
    let latest = records.filter { $0.workspace_id == choice.workspace_id }
      .compactMap(\.end).filter { selectedDay.contains($0) && (!today || $0 <= now) }.max()
    let a = original?.begin ?? latest
    let b = original?.end ?? (today ? now : nil)
    date = a ?? day
    endDate = b ?? day
    start = a.map(Clock.time) ?? ""
    stop = b.map(Clock.time) ?? ""
    duration = ""
    updateDuration()
  }

  static func seconds(_ text: String) -> Int? {
    let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
      .split(separator: ":", omittingEmptySubsequences: false)
    guard (1...3).contains(parts.count),
      parts.allSatisfy({ !$0.isEmpty && $0.count <= 5 && $0.allSatisfy(\.isNumber) })
    else { return nil }
    let v = parts.compactMap { Int($0) }
    guard v.count == parts.count, v.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
    let result = v.count == 1 ? v[0] * 60 : v[0] * 3600 + v[1] * 60 + (v.count == 3 ? v[2] : 0)
    return result > 0 && result <= 92 * 86400 ? result : nil
  }

  mutating func updateDuration() {
    guard let a = try? Clock.set(start, on: date), let b = try? Clock.set(stop, on: endDate), b > a
    else {
      duration = ""
      return
    }
    duration = Clock.duration(Int(b.timeIntervalSince(a)))
  }

  mutating func setDuration(_ text: String) {
    duration = text
    guard let seconds = Self.seconds(text), let a = try? Clock.set(start, on: date) else { return }
    endDate = a.addingTimeInterval(Double(seconds))
    stop = Clock.time(endDate)
  }

  func entry() throws -> Entry {
    var entry = try input().validated(running: running)
    entry.id = original?.id ?? 0
    entry.user_id = original?.user_id
    entry.project_name = choice.project
    entry.task_name = choice.task
    entry.client_name = choice.client
    entry.project_color = choice.color
    entry.at = original?.at
    entry.task_active = original?.key == entry.key ? original?.task_active : true
    return entry
  }

  func input(now: Date = Date()) throws -> LogInput {
    let a = timer ? now : try Clock.set(start, on: date)
    let b = running ? nil : try Clock.set(stop, on: endDate)
    if let b, Self.seconds(duration) != Int(b.timeIntervalSince(a)) {
      throw Problem("Check the duration and end time.")
    }
    let source = original ?? repeated
    let result = LogInput(
      workspace_id: choice.workspace_id, description: description,
      start: Clock.stamp(a),
      stop: b.map(Clock.stamp), project_id: choice.project_id, task_id: choice.task_id,
      billable: billable, tags: source?.tags ?? [])
    _ = try result.validated(running: running)
    return result
  }
}
