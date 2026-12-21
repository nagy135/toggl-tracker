import Foundation
import Security

// Signed and installed once alongside the existing account helper. Only an
// explicit authorization can display Keychain UI, never a catalog refresh.
@main
struct CatalogueHelper {
  static func main() async {
    do {
      let args = Array(CommandLine.arguments.dropFirst())
      let authorize = args == ["--authorize"]
      let check = args == ["--check"]
      let ids = args.compactMap(Int.init)
      guard authorize || check || (!ids.isEmpty && ids.count == args.count && ids.allSatisfy({ $0 > 0 })) else {
        throw Problem("Expected workspace IDs, --check or --authorize.")
      }
      if !authorize {
        // This account lives in the file-based login keychain. Interaction
        // is disabled only in this short-lived helper process.
        guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else {
          throw Problem("Could not disable Keychain prompts for task refresh.")
        }
      }
      let account: Account
      do { account = try Vault.read() } catch {
        throw Problem("Open Settings and choose Authorize task refresh to access the saved account.")
      }
      guard account.permission != .off else {
        throw Problem("Account helper access is disabled in Settings.")
      }
      if authorize || check {
        print("true")
        return
      }
      let spaces = ids.map { Workspace(id: $0, name: "") }
      let choices = try await Service(demo: false, token: account.token).catalogue(spaces)
      FileHandle.standardOutput.write(try JSONEncoder().encode(choices))
    } catch {
      FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
      exit(1)
    }
  }
}
