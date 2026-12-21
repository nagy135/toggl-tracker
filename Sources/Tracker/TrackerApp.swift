import SwiftUI

@main
struct Launcher {
  @MainActor static func main() {
    let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
    if args.isEmpty || args.first?.hasPrefix("-NS") == true {
      TrackerApp.main()
    } else {
      Task.detached {
        do {
          try await Command.run(Array(args))
          exit(0)
        } catch {
          FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
          exit(1)
        }
      }
      dispatchMain()
    }
  }
}

extension ColorScheme {
  static func systemAppearance(_ appearance: NSAppearance?) -> ColorScheme {
    appearance?.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? .light : .dark
  }
}

struct TrackerApp: App {
  @StateObject private var store = Store()
  @State private var scheme = ColorScheme.systemAppearance(NSApplication.shared.effectiveAppearance)

  var body: some Scene {
    Window("Toggl Tracker", id: "tracker") {
      DayView().environmentObject(store)
        .frame(minWidth: 900, minHeight: 580)
        .onAppear {
          store.boot()
          NSApplication.shared.activate(ignoringOtherApps: true)
        }
        .sheet(item: $store.editor) { draft in Editor(draft: draft).environmentObject(store) }
        .sheet(isPresented: $store.review) { ReviewChanges().environmentObject(store) }
        .sheet(isPresented: $store.showAccount) { AccountView().environmentObject(store) }
        .preferredColorScheme(scheme)
        // Observe the application so the window's own preference cannot mask a system change.
        .onReceive(NSApplication.shared.publisher(for: \.effectiveAppearance)) { appearance in
          scheme = .systemAppearance(appearance)
        }
    }
    .defaultSize(width: 1120, height: 740)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") { store.showAccount = true }.keyboardShortcut(",").disabled(
          store.saving)
      }
      CommandGroup(replacing: .newItem) {
        Button("New Entry…") { store.editor = store.draft() }
          .keyboardShortcut("n").disabled(store.choices.isEmpty)
        Button("Refresh Tasks and Entries") { store.refresh(catalogue: true) }.keyboardShortcut("r")
        Button("Today") { store.navigate(Date()) }.keyboardShortcut("t")
      }
    }
    MenuBarExtra("Toggl Tracker", systemImage: store.active == nil ? "timer" : "record.circle.fill")
    {
      MenuContent().environmentObject(store)
    }
  }
}

struct MenuContent: View {
  @EnvironmentObject var store: Store
  @Environment(\.openWindow) private var open
  func show() {
    open(id: "tracker")
    NSApp.activate(ignoringOtherApps: true)
  }
  var body: some View {
    if store.demo { Text("Demo mode") }
    if let e = store.active {
      Text(e.description.flatMap { $0.isEmpty ? nil : $0 } ?? store.resolve(e).title)
      Button("Stop timer") { store.stop() }
    }
    Button("Open Toggl Tracker") { show() }
    Button("New entry…") {
      show()
      store.editor = store.draft()
    }.disabled(store.choices.isEmpty)
    Divider()
    Button("Quit Toggl Tracker") { NSApp.terminate(nil) }.keyboardShortcut("q")
  }
}

extension Choice {
  var tint: Color {
    if let color,
      let rgb = UInt64(color.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16)
    {
      return Color(
        red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
        blue: Double(rgb & 255) / 255)
    }
    return .secondary
  }
}
struct TaskLabel: View {
  let choice: Choice
  var body: some View {
    HStack(spacing: 10) {
      Circle().fill(choice.tint).frame(width: 9, height: 9)
      VStack(alignment: .leading, spacing: 3) {
        Text(choice.title).fontWeight(.medium)
        if !choice.detail.isEmpty { Text(choice.detail).font(.caption).foregroundStyle(.secondary) }
      }.lineLimit(1)
      Spacer(minLength: 0)
    }.help(choice.label)
  }
}

struct HistoryList: View {
  @EnvironmentObject var store: Store
  let entries: [Entry]

  var body: some View {
    let days = Dictionary(grouping: entries) { Clock.day($0.begin) }
    List {
      ForEach(days.keys.sorted(by: >), id: \.self) { date in
        Section(date.formatted(.dateTime.weekday(.abbreviated).month().day())) {
          ForEach(days[date] ?? []) { entry in
            let choice = store.resolve(entry)
            let title = entry.description.flatMap { $0.isEmpty ? nil : $0 } ?? choice.title
            Button {
              store.day = date
              store.selected = entry.activeTask ? choice.id : nil
              store.focusedEntry = entry.id
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  Circle().fill(choice.tint).frame(width: 8, height: 8)
                  Text(Clock.time(entry.begin)).monospacedDigit()
                  Spacer()
                  if !entry.activeTask { Text("Inactive") }
                  Text(entry.running ? "Running" : Clock.duration(entry.duration)).monospacedDigit()
                }.font(.caption).foregroundStyle(.secondary)
                Text(title).fontWeight(.medium).lineLimit(2)
                Text(choice.label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
              }.multilineTextAlignment(.leading).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(title + " · " + choice.label)
              .listRowBackground(
                store.focusedEntry == entry.id ? Color.accentColor.opacity(0.14) : Color.clear)
          }
        }
      }
    }.listStyle(.sidebar).scrollContentBackground(.hidden)
  }
}

struct Sidebar: View {
  @EnvironmentObject var store: Store
  @State private var search = ""
  @State private var history = false
  var body: some View {
    VStack(spacing: 0) {
      Picker("Workspace", selection: Binding(get: { store.workspace }, set: store.chooseWorkspace))
      {
        ForEach(store.spaces) { w in Text(w.name).tag(w.id) }
        if store.spaces.isEmpty { Text("Workspace").tag(store.workspace) }
      }.labelsHidden().padding([.horizontal, .top], 15).controlSize(.large)
      Picker("Show", selection: $history) {
        Text("Tasks").tag(false)
        Text("History").tag(true)
      }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).padding(.top, 12)
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(history ? "Search last 30 days" : "Search tasks and projects", text: $search)
          .textFieldStyle(.plain)
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain)
        }
      }.padding(8).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .padding(14)
      let options = store.available.filter { $0.matches(search) }
      let entries = history ? store.history.filter { $0.matches(search) } : []
      if history {
        HistoryList(entries: entries)
          .overlay {
            if entries.isEmpty && !store.loading {
              Text(search.isEmpty ? "No entries in the last 30 days" : "No matches")
                .foregroundStyle(.secondary)
            }
          }
      } else {
        List(selection: $store.selected) {
          ForEach([true, false], id: \.self) { recent in
            let group = options.filter { ($0.last_used != nil) == recent }
            if !group.isEmpty {
              Section(recent ? "Tracked in the last 30 days" : "All other tasks & projects") {
                ForEach(group) { c in
                  TaskLabel(choice: c).padding(.vertical, 4).tag(c.id)
                    .contextMenu {
                      Button("Track now…") {
                        store.editor = Draft(choice: c, day: Date(), timer: true)
                      }.disabled(store.active != nil)
                      Button("Add entry…") { store.editor = store.draft(c) }
                    }
                }
              }
            }
          }
        }.listStyle(.sidebar).scrollContentBackground(.hidden)
          .overlay {
            if options.isEmpty && !store.loading { Text("No matches").foregroundStyle(.secondary) }
          }
      }
      Divider()
      HStack {
        Button {
          store.showAccount = true
        } label: {
          Image(systemName: "gearshape")
          Text("Settings")
        }.buttonStyle(.plain)
        Spacer()
        Text(history ? "\(entries.count) entries · 30 days" : "\(options.count) choices").font(
          .caption
        ).foregroundStyle(.secondary)
      }.padding(16)
    }.frame(width: 264).background(.bar)
  }
}

struct DayView: View {
  @EnvironmentObject var store: Store
  @Environment(\.scenePhase) var phase
  var body: some View {
    HStack(spacing: 0) {
      if !store.calendarVisible {
        Sidebar().disabled(store.saving)
        Divider()
      }
      VStack(spacing: 0) {
        if store.demo { demoBanner }
        if let issue = store.issue {
          HStack {
            Image(systemName: "exclamationmark.triangle")
            Text(issue).textSelection(.enabled)
            Spacer()
            Button("Retry") { store.refresh(catalogue: true) }
          }.padding(12).background(.orange.opacity(0.12))
        }
        header.disabled(store.saving)
        if store.calendarVisible {
          WeekView().disabled(store.saving)
        } else {
          tracking
        }
        Divider()
        HStack {
          Image(systemName: store.demo ? "internaldrive" : "arrow.triangle.2.circlepath")
          Text(store.demo ? "Local demo" : "Toggl Track")
          Spacer()
          if let updated = store.updated {
            Text("Updated \(Clock.time(updated))").monospacedDigit()
          }
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 26).padding(.vertical, 10)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onChange(of: phase) { _, state in
      if state == .active, let last = store.updated,
        Date().timeIntervalSince(last) > 90 && !store.loading
      {
        store.refresh()
      }
    }
  }
  var tracking: some View {
    TimelineView(.periodic(from: Date(), by: 1)) { context in
      let rows = store.shown
      VStack(spacing: 0) {
        controls(now: context.date)
        DayStrip(entries: rows, now: context.date)
        HStack(alignment: .firstTextBaseline) {
          Text("\(rows.count) \(rows.count == 1 ? "entry":"entries")").fontWeight(.medium)
            .foregroundStyle(.secondary)
          Spacer()
          Text("Total").foregroundStyle(.secondary)
          Text(
            Clock.duration(rows.reduce(0) { $0 + $1.seconds(on: store.day, now: context.date) })
          )
          .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
        }.padding(.vertical, 14)
        Divider()
        if rows.isEmpty {
          ContentUnavailableView(
            "No time tracked", systemImage: "clock",
            description: Text("Select a task to start a timer or add a past entry."))
        } else {
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(spacing: 0) {
                ForEach(rows) { e in
                  EntryRow(entry: e, now: context.date)
                    .background(
                      store.focusedEntry == e.id ? Color.accentColor.opacity(0.1) : Color.clear,
                      in: RoundedRectangle(cornerRadius: 8)
                    )
                    .id(e.id)
                  Divider()
                }
              }
            }.onChange(of: store.focusedEntry, initial: true) { _, id in
              if let id { proxy.scrollTo(id, anchor: .center) }
            }
          }.id(store.day)
        }
      }
    }.padding(.horizontal, 26)
  }

  var demoBanner: some View {
    HStack {
      Image(systemName: "flask")
      Text("Demo workspace").fontWeight(.semibold)
      Text("Changes stay on this Mac.").foregroundStyle(.secondary)
      Spacer()
      Button(store.connected ? "Return to account" : "Connect Toggl Track…") {
        if store.connected { store.switchMode(false) } else { store.showAccount = true }
      }
    }.padding(.horizontal, 26).padding(.vertical, 10).background(Color.indigo.opacity(0.09))
  }
  var header: some View {
    HStack(spacing: 10) {
      if store.calendarVisible {
        let start = Clock.week(containing: store.day).lowerBound
        Button {
          store.showTracking(on: store.day)
        } label: {
          Label("Tracking", systemImage: "list.bullet")
        }
        Text((start..<Clock.shift(start, 6)).formatted(.interval.month(.abbreviated).day().year()))
          .font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
      } else {
        ViewThatFits(in: .horizontal) {
          Text(store.day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
          Text(store.day.formatted(.dateTime.weekday(.abbreviated).month().day()))
          Text(store.day.formatted(.dateTime.month().day()))
        }.font(.system(size: 24, weight: .bold)).lineLimit(1)
        Button {
          store.calendarVisible = true
          store.refresh()
        } label: {
          Label("Calendar", systemImage: "calendar")
        }.fixedSize()
      }
      Spacer()
      if store.saving {
        ProgressView().controlSize(.small)
      } else if !store.changes.items.isEmpty {
        Button {
          store.review = true
        } label: {
          Label("\(store.changes.items.count) unsynced", systemImage: "icloud.slash")
        }.foregroundStyle(.orange).buttonStyle(.plain).help("Review or discard local changes")
        Button("Sync…") { store.review = true }
          .buttonStyle(.borderedProminent).tint(.indigo).help("Review changes before syncing")
      }
      DatePicker(
        "Date", selection: Binding(get: { store.day }, set: store.navigate),
        displayedComponents: .date
      ).labelsHidden()
      ControlGroup {
        Button {
          store.navigate(Clock.shift(store.day, store.calendarVisible ? -7 : -1))
        } label: {
          Image(systemName: "chevron.left")
        }.help(store.calendarVisible ? "Previous week" : "Previous day")
        Button("Today") { store.navigate(Date()) }
        Button {
          store.navigate(Clock.shift(store.day, store.calendarVisible ? 7 : 1))
        } label: {
          Image(systemName: "chevron.right")
        }.help(store.calendarVisible ? "Next week" : "Next day")
      }.fixedSize()
      if store.loading {
        ProgressView().controlSize(.small).frame(width: 24)
      } else {
        Button {
          store.refresh(catalogue: true)
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help("Reload tasks and entries (⌘R)")
      }
      if store.calendarVisible {
        Button {
          store.editor = store.draft()
        } label: {
          Label("Add entry", systemImage: "plus")
        }.buttonStyle(.borderedProminent).tint(.indigo).disabled(store.choices.isEmpty)
      }
    }.padding(.horizontal, 26).padding(.vertical, 22)
  }
  func controls(now: Date) -> some View {
    HStack(spacing: 12) {
      if let e = store.active {
        VStack(alignment: .leading, spacing: 4) {
          Text((e.description?.isEmpty == false ? e.description : nil) ?? "Timer running").font(
            .headline)
          Text(store.resolve(e).label).font(.caption).foregroundStyle(.secondary)
        }.lineLimit(1)
        Spacer()
        Text(Clock.duration(Int(now.timeIntervalSince(e.begin)))).font(.title2.monospacedDigit())
        Button {
          store.stop()
        } label: {
          Label("Stop", systemImage: "stop.fill")
        }.buttonStyle(.borderedProminent).tint(.red)
      } else {
        TaskLabel(choice: store.currentChoice)
        Button {
          store.editor = Draft(choice: store.currentChoice, day: Date(), timer: true)
        } label: {
          Label("Start timer", systemImage: "play.fill")
        }
        .buttonStyle(.borderedProminent).tint(.indigo)
      }
      Button {
        store.editor = store.draft()
      } label: {
        Label("Add entry", systemImage: "plus")
      }
      .help("Add entry (⌘N)")
    }.controlSize(.large).padding(14).background(
      .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)
    )
    .disabled(store.saving || store.choices.isEmpty)
  }
}

struct EntryRow: View {
  @EnvironmentObject var store: Store
  let entry: Entry
  let now: Date
  var body: some View {
    let c = store.resolve(entry)
    HStack(spacing: 13) {
      Button {
        store.editor = Draft(choice: c, day: store.day, entry: entry)
      } label: {
        HStack(spacing: 12) {
          RoundedRectangle(cornerRadius: 2).fill(c.tint).frame(width: 4, height: 35)
          VStack(alignment: .leading, spacing: 5) {
            Text(entry.description?.isEmpty == false ? entry.description! : c.title).font(
              .system(size: 14, weight: .medium))
            Text(c.label).foregroundStyle(.secondary).font(.callout)
          }.lineLimit(1)
          Spacer()
          if store.isLocal(entry) {
            Image(systemName: "icloud.slash").foregroundStyle(.orange).help(
              "Saved locally · waiting for Sync all")
          } else if entry.billable == true {
            Image(systemName: "dollarsign.circle").foregroundStyle(.secondary).help("Billable")
          }
          Text("\(Clock.time(entry.begin)) – \(entry.end.map(Clock.time) ?? "Running")")
            .foregroundStyle(.secondary).font(.callout).monospacedDigit()
          Text(Clock.duration(entry.seconds(on: store.day, now: now))).font(
            .system(size: 15, weight: .semibold, design: .rounded)
          ).monospacedDigit().frame(width: 75, alignment: .trailing)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).help("Edit entry")
      Button {
        if entry.running {
          store.stop()
        } else {
          store.editor = Draft(choice: c, day: Date(), entry: entry, repeatEntry: true, timer: true)
        }
      } label: {
        Image(systemName: entry.running ? "stop.fill" : "play.fill").foregroundStyle(
          entry.running ? Color.red : Color.indigo)
      }
      .buttonStyle(.borderless).disabled(
        !entry.running && (store.active != nil || !entry.activeTask)
      ).help(
        entry.running ? "Stop timer" : "Continue in a new timer")
    }.padding(.vertical, 14)
      .padding(.horizontal, store.isLocal(entry) ? 10 : 0)
      .overlay {
        if store.isLocal(entry) {
          RoundedRectangle(cornerRadius: 9).strokeBorder(
            .orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])
          ).allowsHitTesting(false)
        }
      }
  }
}

struct DayStrip: View {
  @EnvironmentObject var store: Store
  let entries: [Entry]
  let now: Date
  var body: some View {
    let low = Clock.day(store.day)
    let high = Clock.shift(low, 1)
    let earliest = entries.map(\.begin).min() ?? low.addingTimeInterval(9 * 3600)
    let latest = entries.map { $0.end ?? now }.max() ?? low.addingTimeInterval(17 * 3600)
    let a = max(low, Calendar.current.dateInterval(of: .hour, for: earliest)?.start ?? low)
    let b = min(high, Calendar.current.dateInterval(of: .hour, for: latest)?.end ?? high)
    let span = max(b.timeIntervalSince(a), 1)
    VStack(spacing: 6) {
      GeometryReader { geo in
        let scale = geo.size.width / span
        ZStack(alignment: .leading) {
          Rectangle().fill(.quaternary).frame(height: 22)
          ForEach(entries) { e in
            Button {
              store.editor = Draft(choice: store.resolve(e), day: store.day, entry: e)
            } label: {
              Rectangle().fill(store.resolve(e).tint)
                .frame(
                  width: max(1, Double(e.seconds(on: store.day, now: now)) * scale - 1), height: 22
                )
                .overlay {
                  if store.isLocal(e) {
                    Rectangle().strokeBorder(
                      .orange, style: StrokeStyle(lineWidth: 3, dash: [5, 3])
                    )
                    .background(.black.opacity(0.24))
                  }
                }
            }.buttonStyle(.plain).offset(x: max(0, e.begin.timeIntervalSince(a)) * scale)
              .help(e.description ?? store.resolve(e).title)
          }
        }.clipShape(RoundedRectangle(cornerRadius: 6))
      }.frame(height: 22)
      HStack {
        ForEach(0..<5) { i in
          if i != 0 { Spacer() }
          Text(String(Clock.time(a.addingTimeInterval(span * Double(i) / 4)).prefix(5)))
        }
      }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }.padding(.top, 23)
  }
}
