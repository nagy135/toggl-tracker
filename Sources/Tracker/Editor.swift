import SwiftUI

struct Editor: View {
  @EnvironmentObject var store: Store
  @State var draft: Draft
  var width: CGFloat = 520
  @State private var search = ""
  @State private var searching = false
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
          DateButton(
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
                failure = nil
              }))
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
              Text("Ends").foregroundStyle(.secondary)
              DateButton("End date", selection: binding(\.endDate))
            }
            Spacer()
            let sameDay = Calendar.current.isDate(draft.date, inSameDayAs: draft.endDate)
            Button {
              draft.endDate = sameDay ? Clock.shift(draft.date, 1) : draft.date
              draft.updateDuration()
            } label: {
              Text(sameDay ? "Ends next day" : "Ends same day")
                .font(.caption).foregroundStyle(.tint)
                .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).interactiveHover(.compact)
          }.padding(.top, -9)
        }
      }
      projectAndTask
      descriptionFields
      HStack(spacing: 12) {
        Toggle("Billable", isOn: $draft.billable).toggleStyle(.switch).interactiveHover()
        Spacer()
        Text(draft.choice.billable ? "Default · Billable" : "Default · Non-billable")
          .font(.callout).foregroundStyle(.secondary)
      }
      if let failure {
        Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        if let original = draft.original, !original.running {
          Button("Delete…", role: .destructive) { confirmDelete = true }.interactiveHover()
            .confirmationDialog("Remove this entry locally?", isPresented: $confirmDelete) {
              Button("Remove entry", role: .destructive) {
                do { try store.remove(original) } catch { failure = error.localizedDescription }
              }
            }
        }
        Spacer()
        Button("Cancel") { store.editor = nil }.keyboardShortcut(.cancelAction).interactiveHover()
        Button(draft.timer ? "Start locally" : "Save locally") {
          do { try store.save(draft) } catch { failure = error.localizedDescription }
        }.keyboardShortcut(.defaultAction).interactiveHover()
      }.controlSize(.large)
    }.disabled(store.saving).interactiveDismissDisabled(store.saving).padding(24).frame(width: width)
      .onChange(of: draft) { _, value in store.preview(value) }
      .onChange(of: store.displayDay, initial: true) { _, _ in store.refreshPreviewIfNeeded() }
  }

  private var projectAndTask: some View {
    let choice = draft.choice
    let siblings = store.choices.filter {
      $0.workspace_id == choice.workspace_id && $0.project_id == choice.project_id
    }
    return VStack(alignment: .leading, spacing: 8) {
      Button {
        search = ""
        searching = true
      } label: {
        HStack(spacing: 9) {
          Circle().fill(choice.tint).frame(width: 9, height: 9)
          Text(choice.project).fontWeight(.medium).lineLimit(1)
          Spacer(minLength: 0)
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          Text("Change…").foregroundStyle(.secondary)
        }.padding(10).background(.quaternary.opacity(0.55), in: ControlShape.row)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).interactiveHover(.row)
        .help("Search all projects and tasks")
        .popover(isPresented: $searching) { taskSearch }
      if choice.task_id != nil || siblings.contains(where: { $0.task_id != nil }) {
        Picker("Task", selection: $draft.choice) {
          if !siblings.contains(where: { $0.id == choice.id }) {
            Text(choice.task ?? "No task").tag(choice)
          }
          ForEach(siblings.sorted { ($0.task ?? "") < ($1.task ?? "") }) { option in
            Text(option.task ?? "No task (project only)").tag(option.id == choice.id ? choice : option)
          }
        }.frame(maxWidth: .infinity).interactiveHover()
      }
    }
  }

  private var taskSearch: some View {
    VStack(spacing: 8) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search tasks and projects", text: $search).textFieldStyle(.plain)
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).interactiveHover(.icon)
        }
      }.padding(9).background(.quaternary.opacity(0.55), in: ControlShape.row)
        .interactiveHover(.field)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(
            store.choices.filter {
              $0.workspace_id == draft.choice.workspace_id && $0.matches(search)
            }
          ) { c in
            EditorTaskRow(choice: c, selection: $draft.choice) { searching = false }
          }
        }
      }.frame(height: 264)
    }.padding(12).frame(width: width - 24)
  }

  private var descriptionFields: some View {
    let hasProject = draft.choice.project_id != nil
    let suffix = hasProject && draft.includeTitle
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Description").fontWeight(.medium)
        Spacer()
        if hasProject {
          Picker("Description format", selection: $draft.includeTitle) {
            Text(draft.choice.task_id == nil ? "Project + suffix" : "Task + suffix").tag(true)
            Text("Custom").tag(false)
          }.labelsHidden().pickerStyle(.segmented).fixedSize().interactiveHover()
        }
      }
      TextField(suffix ? "Add a suffix (optional)" : "What did you do?", text: $draft.notes, axis: .vertical)
        .lineLimit(1...3).textFieldStyle(.plain).padding(10)
        .background(.quaternary.opacity(0.55), in: ControlShape.row).interactiveHover(.field)
      if suffix {
        Text(draft.description).foregroundStyle(.secondary).font(.callout)
          .lineLimit(2).help(draft.description)
      } else if draft.emptyCustomDescription {
        Text("The description is empty. Your workspace may require one.")
          .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func field(_ title: String, _ value: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
      TextField(title == "Duration" ? "H:MM:SS" : "HH:MM:SS", text: value)
        .font(.system(size: width < 440 ? 15 : 18, weight: .medium, design: .rounded).monospacedDigit())
        .textFieldStyle(.plain).padding(.vertical, 8).padding(.horizontal, 10)
        .background(
          title == "Duration" ? Color.indigo.opacity(0.18) : Color.secondary.opacity(0.12),
          in: ControlShape.row)
        .interactiveHover(.field)
    }
  }
}

private struct EditorTaskRow: View {
  let choice: Choice
  @Binding var selection: Choice
  var onSelect: () -> Void
  @State private var hovered = false
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    let selected = choice.id == selection.id
    let highlighted = enabled && hovered
    return Button {
      selection = choice
      onSelect()
    } label: {
      HStack {
        TaskLabel(choice: choice)
        if selected {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.indigo).font(.title3)
        }
      }
      .padding(10)
      .background(
        selected ? Color.indigo.opacity(highlighted ? 0.34 : 0.2)
          : Color.primary.opacity(highlighted ? 0.1 : 0),
        in: ControlShape.row
      )
      // Keep the visual gap inside the hit area so adjacent rows meet.
      .padding(.vertical, 1.5)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .onDisappear { hovered = false }
    .modifier(TaskRowPointer())
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// Let SwiftUI own the cursor on the same hit region as the button, including
// when the editor sits above another scroll view.
private struct TaskRowPointer: ViewModifier {
  @Environment(\.isEnabled) private var enabled

  func body(content: Content) -> some View {
    if #available(macOS 15, *) {
      content.pointerStyle(enabled ? .link : nil)
    } else {
      content.interactiveHover(.pointerOnly)
    }
  }
}

struct AccountView: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) private var dismiss
  @State private var workspaceID: Int?
  @State private var token = ""
  @State private var permission: Permission = .off
  @State private var savedPermission: Permission?
  @State private var needsAuthorization = false
  @State private var errorText: String?
  @State private var busy = false
  @State private var remove = false
  private var hasLiveChanges: Bool {
    ((try? ChangeSet.load(from: ChangeSet.file(demo: false)))?.items.isEmpty != true)
  }
  private var workspaceChange: Int? {
    guard let workspaceID, workspaceID != store.workspace,
      store.spaces.contains(where: { $0.id == workspaceID }) else { return nil }
    return workspaceID
  }
  private var credentialsChanged: Bool {
    !store.connected || !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || permission != (savedPermission ?? .off)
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
      ).textFieldStyle(.plain).padding(9)
        .background(.quaternary.opacity(0.55), in: ControlShape.row)
        .interactiveHover(.field)
      Picker("Command-line access", selection: $permission) {
        ForEach(Permission.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
      }.pickerStyle(.segmented).interactiveHover()
      Text(
        "Any local process running as you can request the allowed operations through the installed command. The command never returns the token."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if AccountHelper.executable != nil {
        Text(
          "This build uses the approved CLI for account access. Changing credentials may require Keychain approval. Disabling CLI access also disables live access in this build."
        ).font(.caption)
      }
      if needsAuthorization {
        Button("Authorize task refresh…") {
          busy = true
          Task {
            defer { busy = false }
            do {
              let _: Bool = try await AccountHelper.catalogueCall(["--authorize"])
              let _: Bool = try await AccountHelper.catalogueCall(["--check"])
              needsAuthorization = false
              errorText = nil
              if !store.demo { store.refresh(catalogue: true) }
            } catch { errorText = error.localizedDescription }
          }
        }.interactiveHover()
        Text("Choose Always Allow for Toggl Catalogue. Background refreshes never ask for your password.")
          .font(.caption).fixedSize(horizontal: false, vertical: true)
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
          }.interactiveHover()
          Button("Disconnect…", role: .destructive) { remove = true }
            .interactiveHover().disabled(hasLiveChanges)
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
      if !store.demo && !store.spaces.isEmpty {
        Picker(
          "Workspace",
          selection: Binding(get: { workspaceChange ?? store.workspace }, set: { workspaceID = $0 })
        ) {
          ForEach(store.spaces) { workspace in Text(workspace.name).tag(workspace.id) }
        }.controlSize(.large).interactiveHover()
      }
      Divider()
      HStack {
        if busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).interactiveHover()
        Button(store.connected ? "Save" : "Connect") {
          if !credentialsChanged {
            if let workspaceChange { store.chooseWorkspace(workspaceChange) }
            dismiss()
            return
          }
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
              if let workspaceChange, spaces.contains(where: { $0.id == workspaceChange }) {
                store.chooseWorkspace(workspaceChange)
              }
              store.switchMode(false)
              dismiss()
            } catch { errorText = error.localizedDescription }
          }
        }.keyboardShortcut(.defaultAction).interactiveHover().disabled(
          (!store.connected && token.isEmpty)
            || (hasLiveChanges && (credentialsChanged || workspaceChange == nil)))
      }
    }.disabled(busy).padding(26).frame(width: 470)
      .task {
        guard store.connected else { return }
        if AccountHelper.executable != nil {
          do {
            let info: [String: String] = try await AccountHelper.call(["status"])
            permission = Permission(rawValue: info["access"] ?? "") ?? .off
            savedPermission = permission
            if permission != .off {
              let authorized: Bool? = try? await AccountHelper.catalogueCall(["--check"])
              needsAuthorization = authorized != true
            }
          } catch { errorText = error.localizedDescription }
        } else {
          savedPermission = try? Vault.read().permission
          permission = savedPermission ?? .off
        }
      }
  }
}

// Both views use one editor. Only its placement depends on the underlying view.
struct EditorPlacement {
  let width: CGFloat
  let center: CGFloat

  init(windowWidth: CGFloat, calendarDay: Date?) {
    guard let calendarDay else {
      width = min(520, max(404, windowWidth * 0.43))
      center = width / 2 + 12
      return
    }
    let week = Clock.week(containing: calendarDay)
    let index = Calendar.current.dateComponents(
      [.day], from: week.lowerBound, to: Clock.day(calendarDay)
    ).day ?? 0
    let column = (windowWidth - WeekView.gutter) / 7
    let left = WeekView.gutter + CGFloat(index) * column
    let right = windowWidth - left - column
    width = min(520, max(left, right) - 24)
    let midpoint = windowWidth / 2
    center = left > right
      ? min(midpoint, left - 12 - width / 2)
      : max(midpoint, left + column + 12 + width / 2)
  }
}
