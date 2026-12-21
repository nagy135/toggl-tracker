import SwiftUI

struct Editor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var draft: Draft
  @State private var search = ""
  @State private var failure: String?
  @State private var confirmDelete = false
  @FocusState private var editingDuration: Bool

  private func binding<T>(_ path: WritableKeyPath<Draft, T>) -> Binding<T> {
    Binding(
      get: { draft[keyPath: path] },
      set: { value in
        draft[keyPath: path] = value
        draft.updateDuration()
        failure = nil
      })
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(draft.timer ? "Start timer" : (draft.original == nil ? "New entry" : "Edit entry"))
          .font(.title2.bold())
        Spacer()
        if store.demo { Text("Demo").foregroundStyle(.secondary) }
        if !draft.timer {
          DatePicker(
            "Start date",
            selection: Binding(
              get: { draft.date },
              set: { value in
                let days =
                  Calendar.current.dateComponents(
                    [.day], from: Clock.day(draft.date), to: Clock.day(draft.endDate)
                  ).day ?? 0
                draft.date = value
                draft.endDate = Clock.shift(value, days)
                draft.updateDuration()
              }), displayedComponents: .date
          ).labelsHidden()
        }
      }
      if !draft.timer {
        HStack(alignment: .bottom, spacing: 14) {
          field("Start", binding(\.start))
          if !draft.isRunningEdit {
            Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.bottom, 9)
            field("End", binding(\.stop))
            Divider().frame(height: 32)
            field(
              "Duration",
              Binding(
                get: { draft.duration },
                set: {
                  draft.setDuration($0)
                  failure = nil
                })
            ).focused($editingDuration)
              .onChange(of: editingDuration) { _, focused in
                if !focused && Draft.seconds(draft.duration) != nil { draft.updateDuration() }
              }
              .help("Minutes, hours:minutes, or hours:minutes:seconds")
          }
        }
        if !draft.isRunningEdit {
          HStack {
            if !Calendar.current.isDate(draft.date, inSameDayAs: draft.endDate) {
              DatePicker("Ends", selection: binding(\.endDate), displayedComponents: .date)
            }
            Spacer()
            Button(
              Calendar.current.isDate(draft.date, inSameDayAs: draft.endDate)
                ? "Ends next day" : "Ends same day"
            ) {
              draft.endDate =
                Calendar.current.isDate(draft.date, inSameDayAs: draft.endDate)
                ? Clock.shift(draft.date, 1) : draft.date
              draft.updateDuration()
            }.buttonStyle(.link).font(.caption)
          }.padding(.top, -9)
        }
      }
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search tasks and projects", text: $search).textFieldStyle(.plain)
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain)
        }
      }.padding(9).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
      ScrollView {
        LazyVStack(spacing: 3) {
          ForEach(
            store.choices.filter {
              $0.workspace_id == draft.choice.workspace_id && $0.matches(search)
            }
          ) { c in
            Button {
              draft.choice = c
            } label: {
              HStack {
                TaskLabel(choice: c)
                if c.id == draft.choice.id {
                  Image(systemName: "checkmark.circle.fill").foregroundStyle(.indigo).font(.title3)
                }
              }.padding(10).background(
                c.id == draft.choice.id ? Color.indigo.opacity(0.2) : .clear,
                in: RoundedRectangle(cornerRadius: 8)
              ).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }.frame(height: 216)
      if let failure {
        Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        if let original = draft.original, !original.running {
          Button("Delete…", role: .destructive) { confirmDelete = true }
            .confirmationDialog("Remove this entry locally?", isPresented: $confirmDelete) {
              Button("Remove entry", role: .destructive) {
                do { try store.remove(original) } catch { failure = error.localizedDescription }
              }
            }
        }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(draft.timer ? "Start locally" : "Save locally") {
          do { try store.save(draft) } catch { failure = error.localizedDescription }
        }.keyboardShortcut(.defaultAction)
      }.controlSize(.large)
    }.disabled(store.saving).interactiveDismissDisabled(store.saving).padding(24).frame(width: 520)
  }

  private func field(_ title: String, _ value: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
      TextField(title == "Duration" ? "H:MM:SS" : "HH:MM:SS", text: value)
        .font(.system(size: 18, weight: .medium, design: .rounded).monospacedDigit())
        .textFieldStyle(.plain).padding(.vertical, 8).padding(.horizontal, 10)
        .background(
          title == "Duration" ? Color.indigo.opacity(0.18) : Color.secondary.opacity(0.12),
          in: RoundedRectangle(cornerRadius: 8))
    }
  }
}

struct ReviewChanges: View {
  @EnvironmentObject var store: Store
  @State private var discard: LocalChange?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Local changes").font(.title2.bold())
      ScrollView {
        ForEach(store.changes.items) { item in
          let entry = item.entry
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text(
                item.uncertain
                  ? "Check Toggl before retrying"
                  : (item.deleted ? "Delete" : (item.original == nil ? "Add" : "Edit"))
              ).foregroundStyle(.orange)
              Text(entry.recordedChoice.label).fontWeight(.medium)
              Text(
                entry.begin.formatted(.dateTime.month().day()) + "   " + Clock.time(entry.begin)
                  + " – " + (entry.end.map(Clock.time) ?? "Running")
              ).monospacedDigit()
            }
            Spacer()
            Button("Discard…") { discard = item }
          }.padding(.vertical, 5)
          Divider()
        }
      }.frame(maxHeight: 310)
      HStack {
        Spacer()
        Button("Close") { store.review = false }.keyboardShortcut(.cancelAction)
        Button("Sync all") { Task { await store.sync() } }.buttonStyle(.borderedProminent)
      }
    }.padding(24).frame(width: 470)
      .alert(
        "Discard this local change?",
        isPresented: Binding(get: { discard != nil }, set: { if !$0 { discard = nil } }),
        presenting: discard
      ) { item in
        Button("Discard", role: .destructive) { store.discard(item) }
        Button("Cancel", role: .cancel) {}
      }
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
  private var hasLiveChanges: Bool {
    ((try? ChangeSet.load(from: ChangeSet.file(demo: false)))?.items.isEmpty != true)
  }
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
      if AccountHelper.executable != nil {
        Text(
          "This build uses the approved CLI for account access. Changing credentials may require Keychain approval. Disabling CLI access also disables live access in this build."
        ).font(.caption)
      }
      if hasLiveChanges {
        Text("Sync or discard pending account changes before changing credentials.").font(.caption)
      }
      if let errorText {
        Text(errorText).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      if store.connected {
        HStack {
          Button(store.demo ? "Return to account" : "Open local demo") {
            store.switchMode(!store.demo)
            dismiss()
          }
          Button("Disconnect…", role: .destructive) { remove = true }.disabled(hasLiveChanges)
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
        }.keyboardShortcut(.defaultAction).disabled(
          (!store.connected && token.isEmpty) || hasLiveChanges)
      }
    }.disabled(busy).padding(26).frame(width: 470)
      .task {
        guard store.connected else { return }
        if AccountHelper.executable != nil {
          do {
            let info: [String: String] = try await AccountHelper.call(["status"])
            permission = Permission(rawValue: info["access"] ?? "") ?? .off
          } catch { errorText = error.localizedDescription }
        } else {
          permission = (try? Vault.read().permission) ?? .off
        }
      }
  }
}
