import Foundation

enum Command {
  static let help = """
    toggl-tracker [--demo] COMMAND
      status | workspaces | current
      tasks [--workspace ID] [--search TEXT]
      entries [--workspace ID] [--from DATE] [--until DATE]
      create --apply              completed entry, JSON on stdin
      start --apply               timer, JSON without stop on stdin
      update ID --apply           replace writable fields, JSON on stdin
      stop WORKSPACE ID --apply   stop that timer
      delete WORKSPACE ID --apply remove that entry

    Dates are local YYYY-MM-DD or ISO 8601 instants. Until is exclusive.
    JSON fields: workspace_id, description, start, stop, project_id, task_id,
    billable, tags. Use ISO 8601 times with seconds and an explicit zone.
    Connect and manage command-line access in Toggl Tracker settings.
    """
  static func output<T: Encodable>(_ value: T) throws {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let bytes = try enc.encode(value)
    FileHandle.standardOutput.write(bytes + Data([10]))
  }

  static func number(_ s: String) throws -> Int {
    guard let n = Int(s), n > 0 else { throw Problem("Expected a positive numeric ID.") }
    return n
  }
  static func date(_ s: String) throws -> Date {
    if s.count == 10 {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "yyyy-MM-dd"
      if let d = f.date(from: s), f.string(from: d) == s { return d }
    }
    return try Clock.parse(s)
  }
  static func run(_ arguments: [String]) async throws {
    var args = arguments
    let demo = args.first == "--demo"
    if demo { args.removeFirst() }
    guard let op = args.first, !["help", "--help", "-h"].contains(op) else {
      print(help)
      return
    }
    args.removeFirst()
    let write = ["start", "create", "update", "stop", "delete"].contains(op)
    guard write || ["tasks", "entries", "current", "workspaces", "status"].contains(op) else {
      throw Problem(help)
    }
    if write {
      guard args.last == "--apply" else { throw Problem("Writes require --apply.") }
      args.removeLast()
    }
    func expect(_ count: Int) throws {
      if args.count != count { throw Problem(help) }
    }
    func option(_ flag: String) throws -> String? {
      guard let idx = args.firstIndex(of: flag) else { return nil }
      guard idx + 1 < args.count else { throw Problem(help) }
      let val = args[idx + 1]
      args.removeSubrange(idx...idx + 1)
      return val
    }
    if !demo, op != "tasks", let helper = AccountHelper.executable {
      let argv = ([helper.path] + arguments).map { strdup($0) } + [nil]
      defer { argv.forEach { free($0) } }
      execv(helper.path, argv)
      throw Problem("Could not launch the account helper.")
    }
    // Helper-backed task search still authorizes reads via workspaces and entries.
    let account = demo || AccountHelper.executable != nil ? nil : try Vault.read()
    if op == "status" {
      try expect(0)
      try output([
        "mode": demo ? "demo" : "live", "access": account?.permission.rawValue ?? "Demo only",
      ])
      return
    }
    if let account, account.permission == .off || (write && account.permission != .write) {
      throw Problem("This operation is disabled in Toggl Tracker settings.")
    }
    let service = Service(demo: demo, token: account?.token)
    let now = Clock.day(Date())
    switch op {
    case "workspaces":
      try expect(0)
      try output(try await service.workspaces())
    case "entries", "tasks":
      let wid = try option("--workspace").map(number)
      if op == "entries" {
        let from = try option("--from").map(date) ?? now
        let until = try option("--until").map(date) ?? Clock.shift(now, 1)
        try expect(0)
        let items = try await service.entries(from: from, until: until)
        try output(
          items.filter { wid == nil || $0.workspace_id == wid }.sorted { $0.begin < $1.begin })
      } else {
        let search = try option("--search") ?? ""
        try expect(0)
        let spaces = try await service.workspaces()
        var catalogue = demo ? TaskCatalogue() : TaskCatalogue.load()
        catalogue.setWorkspaces(spaces)
        if catalogue.needsRefresh {
          catalogue.choices = try await service.catalogue(spaces)
        }
        let range = Clock.historyRange(today: now)
        let history = try await service.entries(from: range.lowerBound, until: range.upperBound)
        catalogue.remember(history, replacing: range)
        try output(
          catalogue.ranked(history: history).filter {
            (wid == nil || $0.workspace_id == wid) && $0.matches(search)
          })
      }
    case "current":
      try expect(0)
      try output(try await service.current())
    case "stop", "delete":
      try expect(2)
      let wid = try number(args[0])
      let id = try number(args[1])
      if op == "stop" {
        let entry = try await service.stop(wid, id)
        Change.send(demo: demo)
        try output(entry)
      } else {
        try await service.delete(wid, id)
        Change.send(demo: demo)
        try output(["deleted": id])
      }
    default:
      try expect(op == "update" ? 1 : 0)
      let id = try args.first.map(number)
      let data = FileHandle.standardInput.readDataToEndOfFile()
      guard let input = try? JSONDecoder().decode(LogInput.self, from: data) else {
        throw Problem("Invalid entry. Supply JSON on stdin. See --help.")
      }
      if op == "start", try await service.current() != nil {
        throw Problem("Stop your running timer first.")
      }
      let result = try await service.save(input, id: id, running: op == "start")
      Change.send(demo: demo)
      try output(result)
    }
  }
}
