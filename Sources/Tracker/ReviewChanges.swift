import SwiftUI

// Measure at the natural width first, then account for wrapping before limiting height.
struct ReviewSheetLayout: Layout {
  let screenSize: CGSize

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let width = min(ceil(content.sizeThatFits(.unspecified).width), floor(screenSize.width * 0.8))
    let height = content.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
    return CGSize(width: width, height: min(ceil(height), floor(screenSize.height * 0.8)))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
  }
}

struct ReviewChanges: View {
  @EnvironmentObject var store: Store
  @State private var pendingDiscard: [LocalChange]?
  @State private var checkErrors = [Int: String]()
  @State private var screenSize = NSScreen.main?.visibleFrame.size ?? CGSize(width: 900, height: 720)

  var body: some View {
    let sheet = ReviewSheetLayout(screenSize: screenSize) { content }
    if #available(macOS 15, *) {
      sheet.presentationSizing(.fitted)
    } else {
      sheet
    }
  }

  private var content: some View {
    let items = store.changes.reviewOrder
    let wide = items.count > 1 && screenSize.width * 0.8 >= 1000
    let ids = Set(items.map { $0.entry.workspace_id })
    let multiple = ids.count > 1
    let count = items.count == 1 ? "1 change" : "\(items.count) changes"
    let scope = multiple ? "across \(ids.count) workspaces" : "in \(workspace(ids.first ?? store.workspace))"
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Review changes").font(.title.bold())
        Text("\(count) \(scope)").foregroundStyle(.secondary)
      }.padding(24)
      Divider()
      ViewThatFits(in: .vertical) {
        rows(items, multiple: multiple, wide: wide).fixedSize(horizontal: false, vertical: true)
        ScrollView { rows(items, multiple: multiple, wide: wide) }
      }
      Divider()
      HStack(spacing: 12) {
        Button("Discard all…", role: .destructive) { pendingDiscard = items }
          .interactiveHover()
          .disabled(store.saving || items.isEmpty)
        if store.demo {
          Label("Local demo", systemImage: "internaldrive")
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("Cancel") { store.review = false }.keyboardShortcut(.cancelAction).interactiveHover()
        Button("Sync all (\(items.count))") { Task { await store.sync() } }
          .buttonStyle(.borderedProminent).tint(.indigo).interactiveHover()
          .disabled(
            store.loading || store.saving || items.isEmpty || items.contains(where: \.uncertain))
      }.controlSize(.large).padding(.horizontal, 24).padding(.vertical, 18)
    }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { _ in
        if let screen = NSScreen.main { screenSize = screen.visibleFrame.size }
      }
      .alert(
        (pendingDiscard?.count ?? 0) > 1 ? "Discard all local changes?" : "Discard this local change?",
        isPresented: Binding(
          get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
        presenting: pendingDiscard
      ) { changes in
        Button(changes.count > 1 ? "Discard all" : "Discard", role: .destructive) {
          store.discard(changes)
        }
        Button("Cancel", role: .cancel) {}
      } message: { changes in
        let target = changes.count > 1 ? "\(changes.count) changes \(scope)" : "This change"
        let warning = changes.contains(where: \.uncertain)
          ? " A previous sync may have succeeded. Check Toggl before discarding." : ""
        Text("\(target) will be removed from this Mac. This cannot be undone.\(warning)")
      }
  }

  private func workspace(_ id: Int) -> String {
    store.spaces.first { $0.id == id }?.name ?? "Workspace #\(id)"
  }

  private func rows(_ items: [LocalChange], multiple: Bool, wide: Bool) -> some View {
    VStack(spacing: 0) {
      ForEach(items) { item in
        if item.id != items.first?.id { Divider() }
        HStack(alignment: .top, spacing: 14) {
          badge(item).fixedSize().frame(width: 86, alignment: .leading)
          VStack(alignment: .leading, spacing: 6) {
            let entry = item.reviewedEntry
            Text(item.reviewContext.recordedChoice.label)
              .font(.system(size: 15, weight: .semibold))
            EntryTimes(entry: item.reviewContext)
            Text(EntryField.description.value(in: item.reviewContext))
              .foregroundStyle(.secondary)
            if multiple {
              Text(workspace(entry.workspace_id)).font(.callout).foregroundStyle(.secondary)
            }
            if let original = item.original, !item.deleted {
              EditComparison(original: original, entry: entry, wide: wide)
            } else if let billable = entry.billable {
              Text(billable ? "Billable" : "Non-billable").font(.callout)
            }
            if item.uncertain {
              Label(
                checkErrors[item.id] ?? "Sync result unknown. Check Toggl before discarding.",
                systemImage: "exclamationmark.triangle"
              )
              .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
              Button("Check Toggl") {
                Task {
                  do { try await store.recheck(item) }
                  catch { checkErrors[item.id] = error.localizedDescription }
                }
              }.disabled(store.loading || store.saving).interactiveHover()
                .help("Check whether this change can be retried without sending it.")
            } else if let rejection = item.rejectionMessage {
              Label(rejection, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            } else if item.missingDescription {
              Label("Your workspace may require a description. Choose Edit to add one.",
                systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
          VStack {
            if !item.deleted && !item.uncertain {
              Button("Edit…") {
                store.review = false
                store.chooseWorkspace(item.entry.workspace_id)
                store.navigate(item.entry.begin)
                store.editor = Draft(
                  choice: store.resolve(item.entry), day: store.day, entry: item.entry)
              }.interactiveHover()
            }
            Button { pendingDiscard = [item] } label: {
              Text("Discard…").font(.callout.weight(.semibold)).foregroundStyle(.red)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.red.opacity(0.12), in: ControlShape.compact)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).fixedSize().interactiveHover(.compact)
              .help("Discard this local change")
          }.disabled(store.saving)
        }.padding(.vertical, 18)
      }
    }.padding(.horizontal, 24)
  }

  private func badge(_ item: LocalChange) -> some View {
    let adding = item.original == nil
    let color: Color = item.deleted ? .red : (adding ? .green : .blue)
    return Label(
      item.deleted ? "Delete" : (adding ? "Add" : "Edit"),
      systemImage: item.deleted ? "trash" : (adding ? "plus" : "pencil")
    )
    .font(.callout.weight(.semibold)).foregroundStyle(color)
    .padding(.horizontal, 8).padding(.vertical, 4)
    .background(color.opacity(0.13), in: ControlShape.compact)
  }
}

private struct EntryTimes: View {
  let entry: Entry

  var body: some View {
    let date = entry.begin.formatted(.dateTime.weekday(.wide).month().day().year())
    let end =
      entry.end.map { time in
        Calendar.current.isDate(time, inSameDayAs: entry.begin)
          ? Clock.time(time)
          : time.formatted(.dateTime.weekday().month().day().year()) + "  " + Clock.time(time)
      } ?? "Running"
    let day = Text(date).fontWeight(.medium)
    let range = HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text("\(Clock.time(entry.begin)) – \(end)")
      Spacer(minLength: 0)
      if !entry.running { Text(Clock.duration(entry.duration)).fixedSize() }
    }
    return ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        day
        range
      }
      VStack(alignment: .leading, spacing: 3) {
        day
        range
      }
    }.monospacedDigit().font(.callout).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

struct EditComparison: View {
  let original: Entry
  let entry: Entry
  let wide: Bool

  var body: some View {
    let fields = entry.changes(from: original)
    VStack(alignment: .leading, spacing: 6) {
      if wide {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
          ForEach(fields, id: \.self) { field in
            GridRow(alignment: .firstTextBaseline) {
              Text(field.rawValue).font(.callout.weight(.semibold)).fixedSize()
              comparisonRow(field, before: true)
              comparisonRow(field, before: false)
            }
          }
        }.padding(.top, 5)
      } else {
        ForEach(fields, id: \.self) { field in
          VStack(alignment: .leading, spacing: 3) {
            Text(field.rawValue).font(.callout.weight(.semibold)).padding(.bottom, 2)
            comparisonRow(field, before: true)
            comparisonRow(field, before: false)
          }.padding(.top, 5)
        }
      }
      if fields.isEmpty {
        Text("No entry fields changed.").foregroundStyle(.secondary)
      }
    }.fixedSize(horizontal: false, vertical: true)
  }

  private func comparisonRow(_ field: EntryField, before: Bool) -> some View {
    let color: Color = before ? .red : .green
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: before ? "minus" : "plus")
        .font(.caption.weight(.bold)).foregroundStyle(color)
        .accessibilityLabel(before ? "Before" : "After")
      Text(field.value(in: before ? original : entry))
        .monospacedDigit()
        .minimumScaleFactor(field == .start || field == .end ? 0.94 : 1)
        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .background(color.opacity(0.10), in: ControlShape.compact)
  }
}

extension EntryField {
  func value(in entry: Entry) -> String {
    func stamp(_ date: Date) -> String {
      date.formatted(.dateTime.weekday().month().day().year()) + " " + Clock.time(date)
    }
    switch self {
    case .description: return entry.description.flatMap { $0.isEmpty ? nil : $0 } ?? "No description"
    case .project: return entry.project_id == nil ? "No project" : entry.recordedChoice.project
    case .task: return entry.task_id == nil ? "No task" : entry.recordedChoice.title
    case .billing: return entry.billable.map { $0 ? "Billable" : "Non-billable" } ?? "Unspecified"
    case .start: return stamp(entry.begin)
    case .end: return entry.end.map(stamp) ?? "Running"
    case .duration: return Clock.duration(entry.duration)
    case .tags: return entry.tags.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") } ?? "No tags"
    }
  }
}
