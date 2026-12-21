import SwiftUI

struct Editor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var draft: Draft
  @State private var search = ""
  @State private var failure: String?
  @State private var confirmDelete = false
  @FocusState private var descriptionFocus: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Text(draft.timer ? "Start timer" : (draft.original == nil ? "New entry" : "Edit entry"))
          .font(.title2.bold())
        Spacer()
        if store.demo { Text("Demo").foregroundStyle(.secondary) }
        if !draft.timer, let i = try? draft.input(),
          let value = try? i.validated(running: draft.isRunningEdit), !value.running
        {
          Text(Clock.duration(value.duration)).font(.title2.monospacedDigit()).foregroundStyle(
            .indigo)
        }
      }
      TextField("What are you working on?", text: $draft.description).focused($descriptionFocus)
        .controlSize(.large)
      if !draft.timer {
        HStack(spacing: 16) {
          DatePicker("Date", selection: $draft.date, displayedComponents: .date)
          TextField("Start", text: $draft.start).monospacedDigit().frame(width: 95)
          if !draft.isRunningEdit {
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            TextField("End", text: $draft.stop).monospacedDigit().frame(width: 95)
            Toggle("Next day", isOn: $draft.tomorrow)
          }
        }
        Text("Local time in HH:mm:ss").font(.caption).foregroundStyle(.secondary)
      }
      HStack {
        TextField("Comma-separated tags", text: $draft.tags)
        Toggle("Billable", isOn: $draft.billable)
      }
      Divider()
      HStack {
        TaskLabel(choice: draft.choice)
        TextField("Find a project or task", text: $search).frame(width: 200)
      }
      ScrollView {
        LazyVStack(spacing: 3) {
          ForEach(
            store.choices.filter {
              $0.workspace_id == draft.choice.workspace_id && $0.matches(search)
            }
          ) { c in
            Button {
              draft.choice = c
              draft.billable = c.billable
            } label: {
              HStack {
                TaskLabel(choice: c)
                if c.last_used != nil { Image(systemName: "clock").foregroundStyle(.secondary) }
                if c.id == draft.choice.id {
                  Image(systemName: "checkmark").foregroundStyle(.indigo)
                }
              }.padding(9).background(
                c.id == draft.choice.id ? Color.indigo.opacity(0.12) : .clear,
                in: RoundedRectangle(cornerRadius: 7)
              ).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }.frame(height: 210)
      if let failure {
        Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        if let original = draft.original, !original.running {
          Button("Delete…", role: .destructive) { confirmDelete = true }
            .confirmationDialog("Delete this time entry?", isPresented: $confirmDelete) {
              Button("Delete entry", role: .destructive) {
                Task {
                  do { try await store.remove(original) } catch {
                    failure = error.localizedDescription
                  }
                }
              }
            }
        }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(draft.timer ? "Start timer" : "Save entry") {
          Task { do { try await store.save(draft) } catch { failure = error.localizedDescription } }
        }.keyboardShortcut(.defaultAction)
      }
    }.disabled(store.saving).interactiveDismissDisabled(store.saving).padding(24).frame(width: 580)
      .onAppear { descriptionFocus = true }
  }
}

struct AccountView: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) private var dismiss
  @State private var token = ""
  @State private var permission: Permission = .off
  @State private var errorText: String?
  @State private var busy = false
  @State private var remove = false
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Toggl Track account").font(.title2.bold())
      Text(
        "Enter your personal API token from Profile in Toggl Track. This app saves it in your Mac’s login Keychain."
      )
      .fixedSize(horizontal: false, vertical: true)
      SecureField(
        store.connected ? "Leave blank to keep your current token" : "API token", text: $token
      ).controlSize(.large)
      Picker("Command-line access", selection: $permission) {
        ForEach(Permission.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
      }.pickerStyle(.segmented)
      Text(
        "Any local process running as you can request the allowed operations through the installed command. The command never returns the token."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let errorText {
        Text(errorText).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      if store.connected {
        HStack {
          Button(store.demo ? "Return to account" : "Open local demo") {
            store.switchMode(!store.demo)
            dismiss()
          }
          Button("Disconnect…", role: .destructive) { remove = true }
            .confirmationDialog("Remove this token from the Mac?", isPresented: $remove) {
              Button("Disconnect", role: .destructive) {
                do {
                  try Vault.remove()
                  UserDefaults.standard.set(false, forKey: "connected")
                  store.connected = false
                  store.switchMode(true)
                  dismiss()
                } catch { errorText = error.localizedDescription }
              }
            }
        }
      }
      Divider()
      HStack {
        if busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(store.connected ? "Save" : "Connect") {
          busy = true
          Task {
            defer { busy = false }
            do {
              var value = token.trimmingCharacters(in: .whitespacesAndNewlines)
              if value.isEmpty { value = try Vault.read().token }
              guard !value.contains(":"), !value.contains(where: \.isWhitespace) else {
                throw Problem("Check the API token.")
              }
              let spaces = try await Service(demo: false, token: value).workspaces()
              guard !spaces.isEmpty else { throw Problem("No accessible workspaces.") }
              try Vault.save(Account(token: value, permission: permission))
              token = ""
              UserDefaults.standard.set(true, forKey: "connected")
              store.connected = true
              store.switchMode(false)
              dismiss()
            } catch { errorText = error.localizedDescription }
          }
        }.keyboardShortcut(.defaultAction).disabled(!store.connected && token.isEmpty)
      }
    }.disabled(busy).padding(26).frame(width: 470)
      .onAppear { if store.connected { permission = (try? Vault.read().permission) ?? .off } }
  }
}
