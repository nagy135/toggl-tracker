import SwiftUI

struct ReviewChanges: View {
  @EnvironmentObject var store: Store
  @State private var pendingDiscard: [LocalChange]?

  var body: some View {
    let items = store.changes.syncOrder
    let ids = Set(items.map { $0.entry.workspace_id })
    let multiple = ids.count > 1
    let count = items.count == 1 ? "1 change" : "\(items.count) changes"
    let scope = multiple ? "across \(ids.count) workspaces" : "in \(workspace(ids.first ?? store.workspace))"
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Review changes").font(.title.bold())
        Text("\(count) \(scope)").foregroundStyle(.secondary)
      }.padding(24)
      Divider()
      ViewThatFits(in: .vertical) {
        rows(items, multiple: multiple).fixedSize(horizontal: false, vertical: true)
        ScrollView { rows(items, multiple: multiple) }
      }.frame(maxHeight: 386)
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
    }.frame(width: 640)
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

  private func rows(_ items: [LocalChange], multiple: Bool) -> some View {
    VStack(spacing: 0) {
      ForEach(items) { item in
        if item.id != items.first?.id { Divider() }
        HStack(alignment: .top, spacing: 14) {
          badge(item).fixedSize().frame(width: 86, alignment: .leading)
          VStack(alignment: .leading, spacing: 6) {
            let entry = item.reviewedEntry
            if multiple {
              Text(workspace(entry.workspace_id)).font(.callout).foregroundStyle(.secondary)
            }
            Text(entry.recordedChoice.label).font(.headline)
            if let description = entry.description, !description.isEmpty {
              Text(description).foregroundStyle(.secondary)
            }
            if let original = item.original, !item.deleted {
              if original.key != entry.key {
                Text("Previously \(original.recordedChoice.label)").foregroundStyle(.secondary)
              }
              times(original, label: "Before").foregroundStyle(.secondary)
              times(entry, label: "After")
            } else {
              times(entry)
            }
            if item.uncertain {
              Label(
                "Sync result unknown. Check Toggl before discarding.",
                systemImage: "exclamationmark.triangle"
              )
              .foregroundStyle(.orange)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
          Button { pendingDiscard = [item] } label: {
            Text("Discard…").font(.callout.weight(.medium)).foregroundStyle(.secondary)
              .padding(.horizontal, 8).padding(.vertical, 4)
              .contentShape(Rectangle())
          }.buttonStyle(.plain).fixedSize().interactiveHover(.compact)
            .disabled(store.saving).help("Discard this local change")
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

  private func times(_ entry: Entry, label: String? = nil) -> some View {
    let date = entry.begin.formatted(.dateTime.month().day().year())
    let end =
      entry.end.map { time in
        Calendar.current.isDate(time, inSameDayAs: entry.begin)
          ? Clock.time(time)
          : time.formatted(.dateTime.month().day().year()) + "  " + Clock.time(time)
      } ?? "Running"
    return HStack(alignment: .firstTextBaseline, spacing: 10) {
      if let label { Text(label).frame(width: 44, alignment: .leading) }
      Text("\(date)   \(Clock.time(entry.begin)) – \(end)")
      Spacer(minLength: 0)
      if !entry.running { Text(Clock.duration(entry.duration)).fontWeight(.medium).fixedSize() }
    }.monospacedDigit().font(.callout)
  }
}
