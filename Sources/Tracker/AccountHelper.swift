import Foundation

// Optional local upgrade path for ad hoc builds. Keep the approved binary intact.
// Only the CLI's typed commands cross this boundary, never the API token.
enum AccountHelper {
  static let executable: URL? = {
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
    let helper = contents.appending(path: "Helpers/Account.app/Contents/MacOS/toggl-tracker")
    return FileManager.default.isExecutableFile(atPath: helper.path) ? helper : nil
  }()

  static func call<T: Decodable>(_ args: [String], input: LogInput? = nil) async throws -> T {
    guard let executable else { throw Problem("Account helper is missing.") }
    return try await Task.detached {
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
        throw Problem(String(decoding: result, as: UTF8.self).trimmingCharacters(in: .newlines))
      }
      return try JSONDecoder().decode(T.self, from: result)
    }.value
  }
}
