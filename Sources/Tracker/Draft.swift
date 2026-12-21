import Foundation

struct Draft: Identifiable, Equatable {
  let id = UUID()
  var choice: Choice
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
    let today = Calendar.current.isDate(day, inSameDayAs: now)
    let upper = today ? now : Clock.shift(Clock.day(day), 1)
    let latest = records.filter { $0.workspace_id == choice.workspace_id }
      .compactMap(\.end).filter { $0 <= upper && (today || $0 >= Clock.day(day)) }.max()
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
      workspace_id: choice.workspace_id, description: source?.description ?? "",
      start: Clock.stamp(a),
      stop: b.map(Clock.stamp), project_id: choice.project_id, task_id: choice.task_id,
      billable: original?.billable ?? true, tags: source?.tags ?? [])
    _ = try result.validated(running: running)
    return result
  }
}
