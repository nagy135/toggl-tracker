import Foundation

// Optional local upgrade path for ad hoc builds. Keep the approved binary intact.
// Only the CLI's typed commands cross this boundary, never the API token.
enum AccountHelper {
  static let directory: URL? = {
    // Bundle.main can refer to the bin directory when invoked through a symlink.
    // Resolve the running executable before looking for the nested signed copy.
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var path = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&path, &size) == 0 else { return nil }
    let binary = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
    let contents = binary.deletingLastPathComponent().deletingLastPathComponent()
    guard contents.lastPathComponent == "Contents",
          contents.deletingLastPathComponent().pathExtension == "app" else { return nil }
    return contents.appending(path: "Helpers")
  }()

  static let executable = helper("Account.app/Contents/MacOS/toggl-tracker")
  static let catalogue = helper("Toggl Catalogue.app/Contents/MacOS/toggl-catalogue")

  private static func helper(_ path: String) -> URL? {
    guard let url = directory?.appending(path: path),
      FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
    return url
  }

  static func catalogueCall<T: Decodable>(_ args: [String]) async throws -> T {
    guard let catalogue else { throw Problem("Task catalog helper is missing. Reinstall Toggl Tracker.") }
    return try await run(catalogue, args, input: nil)
  }

  static func call<T: Decodable>(_ args: [String], input: LogInput? = nil) async throws -> T {
    guard let executable else { throw Problem("Account helper is missing.") }
    return try await run(executable, args, input: input)
  }

  private static func run<T: Decodable>(_ executable: URL, _ args: [String], input: LogInput?) async throws -> T {
    try await Task.detached {
      let process = Process()
      process.executableURL = executable
      process.arguments = args
      let output = Pipe()
      let stdin = Pipe()
      process.standardOutput = output
      process.standardError = output
      process.standardInput = stdin
      let data = try input.map { try JSONEncoder().encode($0) }
      try process.run()
      if let data { try stdin.fileHandleForWriting.write(contentsOf: data) }
      try stdin.fileHandleForWriting.close()
      let result = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else {
        throw RequestRejected.helperError(
          String(decoding: result, as: UTF8.self).trimmingCharacters(in: .newlines))
      }
      return try JSONDecoder().decode(T.self, from: result)
    }.value
  }
}
