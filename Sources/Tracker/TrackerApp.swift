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
        .sheet(isPresented: $store.review) { ReviewChanges().environmentObject(store) }
        .sheet(isPresented: $store.showAccount) { AccountView().environmentObject(store) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
          installDialogCursors($0)
        }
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
          store.saving || store.editor != nil)
      }
      CommandGroup(replacing: .newItem) {
        Button("New Entry…") { store.editor = store.draft() }
          .keyboardShortcut("n").disabled(store.choices.isEmpty || store.editor != nil)
        Button("Refresh Tasks and Entries") { store.refresh(catalogue: true) }.keyboardShortcut("r")
          .disabled(store.refreshing || store.saving)
        Button("Today") { store.navigate(Date()) }.keyboardShortcut("t").disabled(store.editor != nil)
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
    }.disabled(store.choices.isEmpty || store.editor != nil)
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
                ControlShape.compact
                  .fill(store.focusedEntry == entry.id ? Color.accentColor.opacity(0.14) : .clear)
                  .interactiveHover(.compact))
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
      Picker("Show", selection: $history) {
        Text("Tasks").tag(false)
        Text("History").tag(true)
      }.pickerStyle(.segmented).labelsHidden().interactiveHover()
        .padding([.horizontal, .top], 14)
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(history ? "Search last 30 days" : "Search tasks and projects", text: $search)
          .textFieldStyle(.plain)
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).interactiveHover(.icon)
        }
      }.padding(8).background(.quaternary.opacity(0.55), in: ControlShape.row)
        .interactiveHover(.field).padding(14)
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
              Section(recent ? "Previously tracked" : "All other tasks & projects") {
                ForEach(group) { c in
                  TaskLabel(choice: c).padding(.vertical, 4).tag(c.id)
                    .listRowBackground(Color.clear.interactiveHover(.compact))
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
          Label("Settings", systemImage: "gearshape")
            .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).interactiveHover(.compact)
        Spacer()
        Text(history ? "\(entries.count) entries · 30 days" : "\(options.count) choices").font(
          .caption
        ).foregroundStyle(.secondary)
      }.padding(.leading, 8).padding(.trailing, 16).padding(.vertical, 12)
    }.frame(width: 264).background(.bar)
  }
}

struct DayView: View {
  @EnvironmentObject var store: Store
  @Environment(\.scenePhase) var phase
  @State private var calendarZoom = CalendarZoom()
  @State private var entryHover: EntryHover?
  var body: some View {
    GeometryReader { geo in
      let placement = EditorPlacement(
        windowWidth: geo.size.width,
        calendarDay: store.calendarVisible && store.editor != nil ? store.displayDay : nil)
      HStack(spacing: 0) {
        if !store.calendarVisible {
          Sidebar()
            .disabled(store.saving || store.editor != nil)
            .opacity(store.editor == nil ? 1 : 0)
            .accessibilityHidden(store.editor != nil)
            .frame(width: store.editor == nil ? 264 : placement.width + 24)
          if store.editor == nil { Divider() }
        }
        mainContent
          .disabled(store.calendarVisible && store.editor != nil)
          .allowsHitTesting(!store.calendarVisible || store.editor == nil)
      }
      .overlay {
        if let draft = store.editor {
          if store.calendarVisible {
            Color.black.opacity(0.13).contentShape(Rectangle())
          }
          Editor(draft: draft, width: placement.width)
            .id(draft.id)
            .background {
              RoundedRectangle(cornerRadius: 14)
                .fill(.background)
                .shadow(color: .black.opacity(0.30), radius: 22, y: 8)
            }
            .overlay {
              RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.16))
                .allowsHitTesting(false)
            }
            .position(x: placement.center, y: geo.size.height / 2)
        }
      }
    }
    .toolbar {
      if #available(macOS 26, *) {
        viewSwitcher.sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .primaryAction)
      } else {
        viewSwitcher
        ToolbarItem(placement: .primaryAction) { Spacer() }
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          store.refresh(catalogue: true)
        } label: {
          RefreshIcon(spinning: store.refreshing)
        }
        .buttonStyle(.plain).interactiveHover(.icon)
        .disabled(store.refreshing || store.saving)
        .accessibilityLabel(store.refreshing ? "Refreshing tasks and entries" : "Refresh tasks and entries")
        .help("Reload tasks and entries (⌘R)")
      }
    }
    .onChange(of: phase) { _, state in
      if state == .active, let last = store.updated,
        Date().timeIntervalSince(last) > 90 && !store.loading
      {
        store.refresh()
      }
    }
  }

  private var mainContent: some View {
    VStack(spacing: 0) {
      if store.demo && (store.calendarVisible || store.editor == nil) { demoBanner }
      if store.editor == nil, let issue = store.issue {
        HStack {
          Image(systemName: "exclamationmark.triangle")
          Text(issue).textSelection(.enabled)
          Spacer()
          Button("Refresh") { store.refresh(catalogue: true) }.interactiveHover()
        }.padding(12).background(.orange.opacity(0.12))
      } else if store.editor == nil, !store.review,
        let failed = store.changes.items.first(where: { $0.rejection != nil }),
        let message = failed.rejectionMessage
      {
        HStack {
          Image(systemName: "exclamationmark.triangle")
          Text("\(failed.reviewedEntry.recordedChoice.title) · \(message)").textSelection(.enabled)
          Spacer()
          Button("Review…") { store.review = true }.interactiveHover()
        }.padding(12).background(.orange.opacity(0.12))
      }
      if store.calendarVisible || store.editor == nil { header.disabled(store.saving) }
      if store.calendarVisible {
        WeekView(zoom: $calendarZoom).disabled(store.saving)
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
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  private var viewSwitcher: some ToolbarContent {
    ToolbarItem(placement: .principal) {
      HStack(spacing: 0) {
        viewButton("Tracking", calendar: false)
        viewButton("Calendar", calendar: true)
      }
      .padding(3)
      .background(.quaternary, in: Capsule())
      .fixedSize()
      .disabled(store.saving || store.editor != nil)
    }
  }

  private func viewButton(_ title: LocalizedStringKey, calendar: Bool) -> some View {
    let selected = store.calendarVisible == calendar
    return Button {
      guard !selected else { return }
      if calendar {
        store.calendarVisible = true
        store.refresh()
      } else {
        store.showTracking(on: store.day)
      }
    } label: {
      Text(title)
        .frame(width: 78, height: 30)
        .background(selected ? Color(nsColor: .controlBackgroundColor) : .clear, in: Capsule())
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .interactiveHover(.pointerOnly)
  }

  var tracking: some View {
    TimelineView(.periodic(from: Date(), by: 1)) { context in
      let rows = store.shown
      let overlaps = store.previewOverlaps(now: context.date)
      let editing = store.editor != nil
      VStack(spacing: 0) {
        if editing {
          HStack {
            Text(store.displayDay.formatted(.dateTime.weekday(.abbreviated).month().day().year()))
              .font(.title2.bold())
            Spacer()
            if !overlaps.isEmpty {
              Label("Overlaps \(overlaps.count) \(overlaps.count == 1 ? "entry" : "entries")",
                    systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red).font(.callout.weight(.medium))
            } else if store.previewEntry != nil {
              Label("Preview", systemImage: "eye").foregroundStyle(.secondary)
            }
          }.padding(.top, 24)
        } else {
          controls(now: context.date)
        }
        DayStrip(entries: rows, now: context.date, overlaps: overlaps, hover: $entryHover)
        HStack(alignment: .firstTextBaseline) {
          Text("\(rows.count) \(rows.count == 1 ? "entry":"entries")").fontWeight(.medium)
            .foregroundStyle(.secondary)
          Spacer()
          Text("Total").foregroundStyle(.secondary)
          Text(
            Clock.duration(rows.reduce(0) { $0 + $1.seconds(on: store.displayDay, now: context.date) })
          )
          .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
        }.padding(.vertical, 14)
        Divider()
        if rows.isEmpty {
          ContentUnavailableView(
            "No time tracked", systemImage: "clock",
            description: Text("Select a task to start a timer or add a past entry."))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(spacing: 0) {
                ForEach(rows) { e in
                  Group {
                    if editing {
                      PreviewRow(entry: e, now: context.date, overlap: overlaps[e.id])
                    } else {
                      EntryRow(entry: e, now: context.date)
                        .entryHover(.row(e.id), active: $entryHover)
                        .background(
                          entryHover?.id == e.id
                            ? store.resolve(e).tint.opacity(0.18)
                            : store.focusedEntry == e.id ? Color.accentColor.opacity(0.1) : Color.clear,
                          in: ControlShape.row
                        )
                    }
                  }.id(e.id)
                  Divider()
                }
              }
            }.onChange(of: entryHover) { _, hover in
              // Reveal an offscreen match without repositioning an already visible row.
              if case .segment(let id) = hover { proxy.scrollTo(id) }
            }.onChange(of: store.focusedEntry, initial: true) { _, id in
              if let id, !editing { proxy.scrollTo(id, anchor: .center) }
            }.onChange(of: store.previewEntry, initial: true) { _, preview in
              if let preview { proxy.scrollTo(preview.id, anchor: .center) }
            }
          }.id(store.displayDay)
        }
      }
    }.padding(.horizontal, store.editor == nil ? 26 : 16)
  }

  var demoBanner: some View {
    HStack {
      Image(systemName: "flask")
      Text("Demo workspace").fontWeight(.semibold)
      Text("Changes stay on this Mac.").foregroundStyle(.secondary)
      Spacer()
      Button(store.connected ? "Return to account" : "Connect Toggl Track…") {
        if store.connected { store.switchMode(false) } else { store.showAccount = true }
      }.interactiveHover()
    }.padding(.horizontal, 26).padding(.vertical, 10).background(Color.indigo.opacity(0.09))
  }
  var header: some View {
    HStack(spacing: 10) {
      if store.calendarVisible {
        let start = Clock.week(containing: store.displayDay).lowerBound
        Text((start..<Clock.shift(start, 6)).formatted(.interval.month(.abbreviated).day().year()))
          .font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
        CalendarZoomControls(zoom: $calendarZoom)
      } else {
        ViewThatFits(in: .horizontal) {
          Text(store.day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
          Text(store.day.formatted(.dateTime.weekday(.abbreviated).month().day()))
          Text(store.day.formatted(.dateTime.month().day()))
        }.font(.system(size: 24, weight: .bold)).lineLimit(1)
      }
      Spacer()
      if store.saving {
        ProgressView().controlSize(.small)
      } else if !store.changes.items.isEmpty {
        Button {
          store.review = true
        } label: {
          Label("\(store.changes.items.count) unsynced", systemImage: "icloud.slash")
            .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }.foregroundStyle(.orange).buttonStyle(.plain).interactiveHover(.compact)
          .help("Review or discard local changes")
        Button("Sync…") { store.review = true }
          .buttonStyle(.borderedProminent).tint(.indigo).interactiveHover()
          .help("Review changes before syncing")
      }
      DateButton("Go to date", selection: Binding(get: { store.displayDay }, set: store.navigate))
      HStack(spacing: 0) {
        dateStepButton(-1)
        Button { store.navigate(Date()) } label: {
          Text("Today").fontWeight(.medium)
            .padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
        }.interactiveHover(.row)
        dateStepButton(1)
      }.buttonStyle(.plain).fixedSize()
        .background(.quaternary.opacity(0.65), in: ControlShape.row)
    }.padding(.horizontal, 26).padding(.vertical, 22)
  }

  private func dateStepButton(_ direction: Int) -> some View {
    let title = store.calendarVisible
      ? (direction < 0 ? "Previous week" : "Next week")
      : (direction < 0 ? "Previous day" : "Next day")
    return Button {
      store.navigate(Clock.shift(store.day, direction * (store.calendarVisible ? 7 : 1)))
    } label: {
      Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
        .frame(width: 30, height: 30).contentShape(Rectangle())
    }.accessibilityLabel(title).help(title).interactiveHover(.row)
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
        }.buttonStyle(.borderedProminent).tint(.red).interactiveHover()
      } else {
        TaskLabel(choice: store.currentChoice)
        Button {
          store.editor = Draft(choice: store.currentChoice, day: Date(), timer: true)
        } label: {
          Label("Start timer", systemImage: "play.fill")
        }
        .buttonStyle(.borderedProminent).tint(.indigo).interactiveHover()
      }
      Button {
        store.editor = store.draft()
      } label: {
        Label("Add entry", systemImage: "plus")
      }
      .interactiveHover().help("Add entry (⌘N)")
    }.controlSize(.large).padding(14).background(
      .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)
    )
    .disabled(store.saving || store.choices.isEmpty)
  }
}

private struct RefreshIcon: View {
  let spinning: Bool

  var body: some View {
    TimelineView(.animation(paused: !spinning)) { context in
      let turns = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
      // Keep the arc centered on the rotation axis even with the protruding arrowhead.
      Path { path in
        path.addArc(
          center: CGPoint(x: 12, y: 12), radius: 8,
          startAngle: .zero, endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: 15, y: 4))
        path.move(to: CGPoint(x: 11.5, y: 0.5))
        path.addLine(to: CGPoint(x: 15, y: 4))
        path.addLine(to: CGPoint(x: 11.5, y: 7.5))
      }
      .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      .frame(width: 24, height: 24)
      .rotationEffect(.degrees(spinning ? turns * 360 : 0))
    }
    .frame(width: 36, height: 36)
    .background(.quaternary, in: Circle())
    .contentShape(Circle())
  }
}

enum EntryHover: Equatable {
  case row(Int), segment(Int)

  var id: Int {
    switch self {
    case .row(let id), .segment(let id): return id
    }
  }

  func update(_ active: inout EntryHover?, inside: Bool) {
    // An exit from the previous target can arrive after the next enter.
    if inside { active = self } else if active == self { active = nil }
  }
}

private extension View {
  func entryHover(_ target: EntryHover, active: Binding<EntryHover?>) -> some View {
    contentShape(Rectangle())
      .onHover { target.update(&active.wrappedValue, inside: $0) }
      .onDisappear { target.update(&active.wrappedValue, inside: false) }
  }
}

struct EntryRow: View {
  @EnvironmentObject var store: Store
  let entry: Entry
  let now: Date
  var body: some View {
    let c = store.resolve(entry)
    HStack(spacing: 4) {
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
        }.padding(12).contentShape(Rectangle())
      }.buttonStyle(.plain).interactiveHover(.pointerOnly).help("Edit entry")
      Button {
        if entry.running {
          store.stop()
        } else {
          store.editor = Draft(choice: c, day: Date(), entry: entry, repeatEntry: true, timer: true)
        }
      } label: {
        Image(systemName: entry.running ? "stop.fill" : "play.fill")
          .foregroundStyle(entry.running ? Color.red : Color.indigo)
          .frame(width: 30, height: 30).contentShape(Rectangle())
      }
      .buttonStyle(.plain).interactiveHover(.icon).disabled(
        !entry.running && (store.active != nil || !entry.activeTask)
      ).help(
        entry.running ? "Stop timer" : "Continue in a new timer")
    }.padding(.vertical, 2).padding(.trailing, 6)
      .overlay {
        if store.isLocal(entry) {
          ControlShape.row.strokeBorder(
            .orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])
          ).allowsHitTesting(false)
        }
      }
  }
}

private struct PreviewRow: View {
  @EnvironmentObject var store: Store
  let entry: Entry
  let now: Date
  let overlap: Range<Date>?

  var body: some View {
    let choice = store.resolve(entry)
    let draft = entry.id == store.previewEntry?.id
    let tint = overlap == nil ? choice.tint : Color.red
    HStack(spacing: 10) {
      RoundedRectangle(cornerRadius: 2).fill(choice.tint).frame(width: 4, height: 35)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          if draft {
            Text("Draft").foregroundStyle(.indigo).font(.caption.bold())
          }
          Text(entry.description.flatMap { $0.isEmpty ? nil : $0 } ?? choice.title)
            .font(.headline)
        }
        Text(choice.label).foregroundStyle(.secondary).font(.callout)
        if let overlap {
          Label("Overlap  \(Clock.time(overlap.lowerBound)) – \(Clock.time(overlap.upperBound))",
                systemImage: "exclamationmark.triangle.fill")
            .font(.caption.monospacedDigit()).foregroundStyle(.red)
        }
      }.lineLimit(1)
      Spacer(minLength: 0)
      VStack(alignment: .trailing, spacing: 4) {
        Text(Clock.duration(entry.seconds(on: store.displayDay, now: now))).font(.headline)
        Text("\(Clock.time(entry.begin)) – \(entry.end.map(Clock.time) ?? "Running")")
          .font(.caption).foregroundStyle(.secondary)
      }.monospacedDigit().fixedSize()
    }
    .padding(12)
    .background(tint.opacity(draft ? 0.16 : overlap == nil ? 0 : 0.08), in: ControlShape.row)
    .overlay {
      if draft { ControlShape.row.strokeBorder(choice.tint, lineWidth: 2) }
    }
  }
}

struct DayStrip: View {
  @EnvironmentObject var store: Store
  let entries: [Entry]
  let now: Date
  let overlaps: [Int: Range<Date>]
  @Binding var hover: EntryHover?

  var body: some View {
    let low = store.displayDay
    let high = Clock.shift(low, 1)
    let earliest = entries.map(\.begin).min() ?? low.addingTimeInterval(9 * 3600)
    let latest = entries.map { $0.end ?? now }.max() ?? low.addingTimeInterval(17 * 3600)
    let a = max(low, Calendar.current.dateInterval(of: .hour, for: earliest)?.start ?? low)
    let b = min(high, Calendar.current.dateInterval(of: .hour, for: latest)?.end ?? high)
    let span = max(b.timeIntervalSince(a), 1)
    let editing = store.editor != nil
    VStack(spacing: 6) {
      GeometryReader { geo in
        let scale = geo.size.width / span
        ZStack(alignment: .leading) {
          Rectangle().fill(.quaternary).frame(height: 22)
          ForEach(entries) { e in
            let draft = e.id == store.previewEntry?.id
            let highlighted = editing ? draft : hover?.id == e.id
            let segment = Rectangle().fill(store.resolve(e).tint)
              .frame(
                width: max(draft ? 3 : 1, Double(e.seconds(on: low, now: now)) * scale - 1),
                height: 22
              )
              .overlay {
                if highlighted {
                  Rectangle().fill(.white.opacity(0.22))
                  Rectangle().strokeBorder(.white.opacity(0.9), lineWidth: 2)
                }
                if !draft && store.isLocal(e) {
                  Rectangle().strokeBorder(
                    .orange, style: StrokeStyle(lineWidth: 3, dash: [5, 3])
                  )
                  .background(.black.opacity(0.24))
                }
              }
            Group {
              if editing {
                segment
              } else {
                Button {
                  store.editor = Draft(choice: store.resolve(e), day: store.day, entry: e)
                } label: { segment }
                  .buttonStyle(.plain).interactiveHover(.pointerOnly)
                  .entryHover(.segment(e.id), active: $hover)
                  .help(e.description ?? store.resolve(e).title)
              }
            }
            .opacity(highlighted || (editing ? store.previewEntry == nil : hover == nil) ? 1 : 0.6)
            .zIndex(highlighted ? 1 : 0)
            .offset(x: max(0, e.begin.timeIntervalSince(a)) * scale)
          }
          ForEach(Array(overlaps.keys), id: \.self) { id in
            if let range = overlaps[id] {
              let start = max(a, range.lowerBound)
              let end = min(b, range.upperBound)
              if start < end {
                OverlapBand()
                  .frame(width: max(2, end.timeIntervalSince(start) * scale), height: 18)
                  .offset(x: start.timeIntervalSince(a) * scale)
                  .zIndex(2)
              }
            }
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

private struct OverlapBand: View {
  var body: some View {
    Canvas { context, size in
      context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.red))
      var stripes = Path()
      for x in stride(from: CGFloat.zero, to: size.width + size.height, by: 7) {
        stripes.move(to: CGPoint(x: x, y: 0))
        stripes.addLine(to: CGPoint(x: x - size.height, y: size.height))
      }
      context.stroke(stripes, with: .color(.white.opacity(0.5)), lineWidth: 2)
    }.clipped()
  }
}
