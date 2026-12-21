import AppKit
import Foundation
import Security

enum Permission: String, Codable, CaseIterable {
  case off = "Disabled"
  case read = "Read only"
  case write = "Read and write"
}
struct Account: Codable {
  let token: String
  let permission: Permission
}
enum Vault {
  private static let key: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "app.toggl-tracker.mac.track-v9",
    kSecAttrAccount as String: "personal-token",
  ]
  static func read() throws -> Account {
    var query = key
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let d = item as? Data,
      let value = try? JSONDecoder().decode(Account.self, from: d), !value.token.isEmpty
    else {
      throw Problem(
        "Open Toggl Tracker and connect your account in Settings. Keychain status \(status).")
    }
    return value
  }
  static func save(_ value: Account) throws {
    try TaskCatalogue.clear()
    let encoded = try JSONEncoder().encode(value)
    let data = [kSecValueData as String: encoded]
    var add = key
    add[kSecValueData as String] = encoded
    add[kSecAttrLabel as String] = "Toggl Tracker"
    var status = SecItemAdd(add as CFDictionary, nil)
    if status == errSecDuplicateItem {
      status = SecItemUpdate(key as CFDictionary, data as CFDictionary)
    }
    guard status == errSecSuccess else {
      throw Problem("Keychain could not save the token (\(status)).")
    }
  }
  static func remove() throws {
    try TaskCatalogue.clear()
    let result = SecItemDelete(key as CFDictionary)
    guard result == errSecSuccess || result == errSecItemNotFound else {
      throw Problem("Keychain could not remove this account.")
    }
  }
}

final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

enum Change {
  static func name(demo: Bool) -> Notification.Name {
    Notification.Name("app.toggl-tracker.mac.changed." + (demo ? "demo" : "live"))
  }
  static func send(demo: Bool) {
    DistributedNotificationCenter.default().postNotificationName(
      name(demo: demo), object: nil, userInfo: nil, deliverImmediately: true)
  }
}

struct Service {
  let demo: Bool
  private let token: String?
  private var useHelper: Bool { !demo && token == nil && AccountHelper.executable != nil }
  init(demo: Bool, token: String? = nil) {
    self.demo = demo
    self.token = token
  }
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 25
    return URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
  }()
  private func request(
    _ path: String, query: [String: String] = [:], method: String = "GET", data: Data? = nil
  ) async throws -> Data {
    guard !demo else { throw Problem("Network disabled in demo mode.") }
    let secret = try token ?? Vault.read().token
    var url = URLComponents(string: "https://api.track.toggl.com/api/v9/" + path)!
    if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
    var req = URLRequest(url: url.url!)
    req.httpMethod = method
    req.httpBody = data
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(
      "Basic " + Data((secret + ":api_token").utf8).base64EncodedString(),
      forHTTPHeaderField: "Authorization")
    let (bytes, result) = try await Self.session.data(for: req)
    guard let http = result as? HTTPURLResponse else {
      throw Problem("No HTTP response from Toggl.")
    }
    switch http.statusCode {
    case 200...299: return bytes
    case 401, 403: throw Problem("Access denied. Check the token and workspace permissions.")
    case 402, 429:
      let wait =
        http.value(forHTTPHeaderField: "X-Toggl-Quota-Resets-In")
        ?? http.value(forHTTPHeaderField: "Retry-After")
      throw Problem(
        "Toggl limit reached. "
          + (wait.map { "Try again in \($0) seconds." } ?? "Check your plan or retry later."))
    case 409: throw Problem("This entry changed. Refresh and try again.")
    default:
      throw Problem(
        "Toggl returned HTTP \(http.statusCode). Check the entry, required fields and task permissions."
      )
    }
  }

  private func list<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws
    -> [T]
  {
    let bytes = try await request(path, query: query)
    do { return try JSONDecoder().decode(CollectionResponse<T>.self, from: bytes).items } catch {
      throw Problem("Unexpected \(path) response. Refresh or check the API version.")
    }
  }
  func workspaces() async throws -> [Workspace] {
    if demo { return Demo.workspaces }
    if useHelper { return try await AccountHelper.call(["workspaces"]) }
    return try await list("me/workspaces")
  }
  func catalogue(_ spaces: [Workspace]) async throws -> [Choice] {
    if demo { return Demo.choices }
    if useHelper {
      guard !spaces.isEmpty else { return [] }
      return try await AccountHelper.catalogueCall(spaces.map { String($0.id) })
    }
    if token == nil {
      let account = try Vault.read()
      return try await Service(demo: false, token: account.token).catalogue(spaces)
    }
    var options = [Choice]()
    for space in spaces {
      let root = "workspaces/\(space.id)"
      let projects = try await CataloguePages.all(Project.self) { page, size in
        try await request("\(root)/projects", query: [
          "active": "true", "page": String(page), "per_page": String(size), "meta": "true",
        ])
      }
      let jobs = try await CataloguePages.all(Job.self) { page, size in
        try await request("\(root)/tasks", query: [
          "active": "true", "page": String(page), "per_page": String(size),
        ])
      }
      options += Choice.catalogue(projects: projects, jobs: jobs, workspaces: [space])
    }
    return options
  }
  func entries(from: Date, until: Date) async throws -> [Entry] {
    guard until > from, until.timeIntervalSince(from) < 93 * 86400 else {
      throw Problem("Choose a positive time range of at most 92 days.")
    }
    if useHelper {
      return try await AccountHelper.call([
        "entries", "--from", Clock.stamp(from), "--until", Clock.stamp(until),
      ])
    }
    let items: [Entry]
    if demo {
      items = try Demo.read()
    } else {
      items = try await list(
        "me/time_entries",
        ["start_date": Clock.stamp(from), "end_date": Clock.stamp(until), "meta": "true"])
      if items.count >= 1000 {
        guard until.timeIntervalSince(from) > 2 else {
          throw Problem("Too many entries in this range.")
        }
        let mid = from.addingTimeInterval(floor(until.timeIntervalSince(from) / 2))
        let first = try await entries(from: from, until: mid)
        return try await first + entries(from: mid, until: until)
      }
    }
    return items.filter { $0.begin >= from && $0.begin < until }
  }
  func current() async throws -> Entry? {
    if demo { return try Demo.read().first(where: \.running) }
    if useHelper { return try await AccountHelper.call(["current"]) }
    let data = try await request("me/time_entries/current", query: ["meta": "true"])
    if data.isEmpty { return nil }
    struct Box: Decodable { let data: Entry? }
    if let obj = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
      as? [String: Any], obj.keys.contains("data")
    {
      return try JSONDecoder().decode(Box.self, from: data).data
    }
    return try JSONDecoder().decode(Entry?.self, from: data)
  }
  func save(_ value: LogInput, id: Int? = nil, running: Bool = false) async throws -> Entry {
    let data = try value.payload(running: running, create: id == nil)
    if demo { return try Demo.save(value, id: id, running: running) }
    if useHelper {
      guard !running || id == nil else {
        throw Problem("Stop this timer before syncing its edits.")
      }
      let args = id.map { ["update", String($0)] } ?? [running ? "start" : "create"]
      return try await AccountHelper.call(args + ["--apply"], input: value)
    }
    let suffix = id.map { "/\($0)" } ?? ""
    let result = try await request(
      "workspaces/\(value.workspace_id)/time_entries" + suffix,
      method: id == nil ? "POST" : "PUT", data: data)
    return try JSONDecoder().decode(Entry.self, from: result)
  }
  func stop(_ workspace: Int, _ id: Int) async throws -> Entry {
    if demo { return try Demo.stop(workspace, id) }
    if useHelper {
      return try await AccountHelper.call(["stop", String(workspace), String(id), "--apply"])
    }
    let result = try await request(
      "workspaces/\(workspace)/time_entries/\(id)/stop", method: "PATCH")
    return try JSONDecoder().decode(Entry.self, from: result)
  }
  func delete(_ workspace: Int, _ id: Int) async throws {
    if demo {
      try Demo.delete(workspace, id)
      return
    }
    if useHelper {
      let _: [String: Int] = try await AccountHelper.call([
        "delete", String(workspace), String(id), "--apply",
      ])
      return
    }
    _ = try await request("workspaces/\(workspace)/time_entries/\(id)", method: "DELETE")
  }
}
