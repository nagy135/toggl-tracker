import Foundation

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

enum Clock {
  static func parse(_ s: String) throws -> Date {
    if let d = try? Date(s, strategy: .iso8601) { return d }
    if let d = try? Date(s, strategy: .iso8601.time(includingFractionalSeconds: true)) { return d }
    throw Problem("Use an ISO 8601 timestamp with a time zone.")
  }
  static func stamp(_ d: Date) -> String { d.ISO8601Format() }
  static func day(_ d: Date) -> Date { Calendar.current.startOfDay(for: d) }
  static func shift(_ d: Date, _ n: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: n, to: d)!
  }
  static func week(containing date: Date) -> Range<Date> {
    let start = Calendar.current.dateInterval(of: .weekOfYear, for: date)!.start
    return start..<shift(start, 7)
  }

  // Today and the preceding 29 local calendar days, including DST changes.
  static func historyRange(today: Date) -> Range<Date> {
    let midnight = day(today)
    return shift(midnight, -29)..<shift(midnight, 1)
  }
  static func time(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: d)
    return String(format: "%02d:%02d:%02d", c.hour!, c.minute!, c.second!)
  }
  static func set(_ text: String, on day: Date) throws -> Date {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 3, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }),
      let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]),
      h < 24, m < 60, s < 60,
      let d = Calendar.current.date(bySettingHour: h, minute: m, second: s, of: day),
      time(d) == text, Calendar.current.isDate(d, inSameDayAs: day)
    else { throw Problem("Enter a valid local time in HH:mm:ss.") }
    return d
  }
  static func duration(_ seconds: Int) -> String {
    let n = max(0, seconds)
    return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
  }
}

struct Workspace: Codable, Identifiable, Hashable {
  var id: Int
  var name: String
}

struct Project: Codable, Identifiable {
  var id: Int
  var name: String
  var workspace_id: Int
  var active: Bool?
  var can_track_time: Bool?
  var billable: Bool?
  var client_name: String?
  var color: String?
  var template: Bool?
  var total_count: Int?
}

struct Job: Codable, Identifiable {
  var id: Int
  var name: String
  var project_id: Int
  var workspace_id: Int?
  var active: Bool?
  var client_name: String?
  var project_name: String?
  var project_color: String?
  var project_billable: Bool?
}

struct Entry: Codable, Identifiable, Equatable {
  var id: Int
  var workspace_id: Int
  var start: String
  var stop: String?
  var duration: Int
  var description: String?
  var project_id: Int?
  var task_id: Int?
  var project_name: String?
  var task_name: String?
  var client_name: String?
  var project_color: String?
  var billable: Bool?
  var tags: [String]?
  var at: String?
  var user_id: Int?
  var project_active: Bool?
  var task_active: Bool?
  var locked: Bool?
  var begin: Date { (try? Clock.parse(start)) ?? .distantPast }
  var end: Date? { stop.flatMap { try? Clock.parse($0) } }
  var running: Bool { duration < 0 && stop == nil }
  func seconds(on day: Date, now: Date) -> Int {
    let low = Clock.day(day)
    let high = min(
      Clock.shift(low, 1), end ?? (running ? now : begin.addingTimeInterval(Double(duration))))
    return max(0, Int(high.timeIntervalSince(max(low, begin))))
  }
  var key: String { Choice.key(workspace_id, project_id, task_id) }
  var activeTask: Bool { project_active != false && task_active != false }
  var recordedChoice: Choice {
    Choice(
      workspace_id: workspace_id, project_id: project_id, task_id: task_id,
      project: project_name ?? project_id.map { "Project #\($0)" } ?? "No project",
      task: task_name ?? task_id.map { "Task #\($0)" }, client: client_name,
      color: project_color, billable: billable ?? false)
  }
  func matches(_ text: String) -> Bool {
    let line = [description ?? "", recordedChoice.label, client_name ?? ""].joined(separator: " ")
    return text.split(whereSeparator: \.isWhitespace).allSatisfy {
      line.localizedStandardContains(String($0))
    }
  }
}

struct Choice: Codable, Identifiable, Hashable {
  var workspace_id: Int
  var project_id: Int?
  var task_id: Int?
  var project: String
  var task: String?
  var client: String?
  var color: String?
  var billable: Bool
  var last_used: String?
  var id: String { Self.key(workspace_id, project_id, task_id) }
  static func key(_ w: Int, _ p: Int?, _ t: Int?) -> String { "\(w)/\(p ?? 0)/\(t ?? 0)" }
  var title: String { task ?? project }
  var detail: String {
    [task == nil ? nil : project, client].compactMap { $0 }.joined(separator: " · ")
  }
  var label: String { [project, task].compactMap { $0 }.joined(separator: "  ›  ") }
  func matches(_ text: String) -> Bool {
    let line = "\(title) \(detail)"
    return text.split(whereSeparator: \.isWhitespace).allSatisfy {
      line.localizedStandardContains(String($0))
    }
  }
  static func none(_ wid: Int) -> Self {
    Choice(workspace_id: wid, project: "No project", billable: false)
  }
  static func catalogue(projects: [Project], jobs: [Job], workspaces: [Workspace]) -> [Choice] {
    let byID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var choices = workspaces.map { Self.none($0.id) }
    for p in byID.values where p.active != false && p.can_track_time != false && p.template != true
    {
      choices.append(
        Choice(
          workspace_id: p.workspace_id, project_id: p.id, project: p.name, client: p.client_name,
          color: p.color, billable: p.billable ?? false))
    }
    var seen = Set<Int>()
    for t in jobs where t.active != false && seen.insert(t.id).inserted {
      let p = byID[t.project_id]
      guard p?.active != false, p?.can_track_time != false, p?.template != true,
        let w = p?.workspace_id ?? t.workspace_id, let name = p?.name ?? t.project_name
      else { continue }
      choices.append(
        Choice(
          workspace_id: w, project_id: t.project_id, task_id: t.id, project: name, task: t.name,
          client: t.client_name ?? p?.client_name, color: p?.color ?? t.project_color,
          billable: p?.billable ?? t.project_billable ?? false))
    }
    return choices
  }
  static func ranked(_ choices: [Choice], history: [Entry]) -> [Choice] {
    // Time entries can contain active tasks missing from the user's project/task lists.
    let spaces = Set(choices.map(\.workspace_id))
    var options = Dictionary(choices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var latest = [String: Entry]()
    for entry in history where spaces.contains(entry.workspace_id) {
      if let previous = latest[entry.key], previous.begin >= entry.begin { continue }
      latest[entry.key] = entry
    }
    for (key, entry) in latest {
      guard entry.activeTask else { continue }
      var choice = options[key] ?? entry.recordedChoice
      choice.last_used = max(choice.last_used ?? "", Clock.stamp(entry.begin))
      options[key] = choice
    }
    return options.values.sorted { a, b in
      if a.last_used != b.last_used { return (a.last_used ?? "") > (b.last_used ?? "") }
      if a.label == b.label { return a.id < b.id }
      return a.label.localizedStandardCompare(b.label) == .orderedAscending
    }
  }
}

// Complete writable fields only. An explicit null clears the old project or task.
struct LogInput: Codable {
  var workspace_id: Int
  var description: String
  var start: String
  var stop: String?
  var project_id: Int?
  var task_id: Int?
  var billable: Bool
  var tags: [String]?
  var key: String { Choice.key(workspace_id, project_id, task_id) }

  func validated(running: Bool) throws -> Entry {
    let a = try Clock.parse(start)
    let b = try stop.map(Clock.parse)
    guard workspace_id > 0, (project_id ?? 1) > 0, (task_id ?? 1) > 0,
      task_id == nil || project_id != nil
    else { throw Problem("Choose the project that owns this task.") }
    guard running == (b == nil) else {
      throw Problem(running ? "A timer cannot have an end time." : "An end time is required.")
    }
    let seconds = b.map { Int($0.timeIntervalSince(a)) } ?? -1
    guard running ? a <= Date() : seconds > 0 else {
      throw Problem("Check the start and end times. End must be after start.")
    }
    return Entry(
      id: 0, workspace_id: workspace_id, start: Clock.stamp(a), stop: b.map(Clock.stamp),
      duration: seconds,
      description: description, project_id: project_id, task_id: task_id, billable: billable,
      tags: tags)
  }
  func payload(running: Bool, create: Bool) throws -> Data {
    let e = try validated(running: running)
    var object: [String: Any] = [
      "description": description, "start": e.start, "duration": e.duration,
      "billable": billable, "project_id": project_id as Any, "task_id": task_id as Any,
    ]
    if let tags { object["tags"] = tags }
    if let stop = e.stop { object["stop"] = stop }
    if create {
      object["workspace_id"] = workspace_id
      object["created_with"] = "Toggl Tracker macOS"
    }
    return try JSONSerialization.data(withJSONObject: object)
  }
}

struct CollectionResponse<T: Decodable>: Decodable {
  let items: [T]
  var total: Int?
  var pageSize: Int?
  enum Key: String, CodingKey { case items, data, total_count, per_page }
  init(from decoder: Decoder) throws {
    if let c = try? decoder.container(keyedBy: Key.self) {
      items = try c.decode([T].self, forKey: c.contains(.items) ? .items : .data)
      total = try c.decodeIfPresent(Int.self, forKey: .total_count)
      pageSize = try c.decodeIfPresent(Int.self, forKey: .per_page)
    } else {
      items = try decoder.singleValueContainer().decode([T].self)
    }
  }
}
