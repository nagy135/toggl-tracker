import SwiftUI

struct CalendarBlock: Identifiable {
  let entry: Entry
  var id: Int { entry.id }
  let top: CGFloat
  let height: CGFloat
  var lane = 0
  var lanes = 1

  static func hour(_ date: Date) -> Double {
    let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
    return Double(parts.hour!) + Double(parts.minute!) / 60 + Double(parts.second!) / 3600
  }

  static func layout(_ entries: [Entry], on day: Date, now: Date, scale: CGFloat) -> [CalendarBlock]
  {
    let tomorrow = Clock.shift(day, 1)
    let minimum: CGFloat = 22
    var blocks = entries.compactMap { entry -> CalendarBlock? in
      let start = max(day, entry.begin)
      let end = min(tomorrow, entry.end ?? now)
      guard start < end else { return nil }
      let top = min(hour(start) * scale, 24 * scale - minimum)
      let bottom = (end == tomorrow ? 24 : hour(end)) * scale
      return CalendarBlock(entry: entry, top: top, height: max(minimum, bottom - top))
    }.sorted { $0.top == $1.top ? $0.id < $1.id : $0.top < $1.top }

    // Only overlapping groups share the column. Include short entries' minimum hit area.
    var ends = [CGFloat]()
    var group = 0
    for i in blocks.indices {
      let top = blocks[i].top
      if ends.allSatisfy({ $0 <= top }) {
        for j in group..<i { blocks[j].lanes = ends.count }
        ends.removeAll(keepingCapacity: true)
        group = i
      }
      let lane = ends.firstIndex(where: { $0 <= top }) ?? ends.count
      if lane == ends.count { ends.append(0) }
      blocks[i].lane = lane
      ends[lane] = top + blocks[i].height - 1
    }
    for j in group..<blocks.count { blocks[j].lanes = ends.count }
    return blocks
  }
}

struct WeekView: View {
  @EnvironmentObject var store: Store
  private let gutter: CGFloat = 66
  @State private var displayedWeek: Date?

  var body: some View {
    let week = Clock.week(containing: store.day)
    let start = week.lowerBound
    let dates = (0..<7).map { Clock.shift(start, $0) }
    let entries = store.records.filter {
      $0.workspace_id == store.workspace && $0.begin < week.upperBound
        && ($0.end ?? .distantFuture) > start
    }
    TimelineView(.periodic(from: .now, by: store.active == nil ? 60 : 1)) { context in
      let now = context.date
      let totals = dates.map { day in
        entries.reduce(0) { $0 + $1.seconds(on: day, now: now) }
      }
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          VStack(spacing: 6) {
            Text("Week").font(.callout.weight(.medium))
            Text(Clock.duration(totals.reduce(0, +))).font(.caption.monospacedDigit())
          }.foregroundStyle(.secondary).frame(width: gutter)
          ForEach(dates.indices, id: \.self) { i in
            heading(dates[i], total: totals[i])
          }
        }.padding(.bottom, 12)
        Divider()
        GeometryReader { geo in
          let scale = max(48, geo.size.height / 10)
          let width = (geo.size.width - gutter) / 7
          ScrollViewReader { proxy in
            ScrollView {
              ZStack(alignment: .topLeading) {
                hourLines(scale: scale)
                HStack(spacing: 0) {
                  ForEach(dates, id: \.self) { day in
                    column(day, entries: entries, now: now, width: width, scale: scale)
                  }
                }.padding(.leading, gutter)
              }
            }
            .onChange(of: store.loading ? nil : start, initial: true) { _, week in
              guard let week, displayedWeek != week else { return }
              displayedWeek = week
              let first = entries.map { max(week, $0.begin) }.map(CalendarBlock.hour).min() ?? 9
              proxy.scrollTo(max(0, Int(first - 0.25)), anchor: .top)
            }
            .onChange(of: store.focusedEntry) { _, id in
              guard let entry = entries.first(where: { $0.id == id }) else { return }
              proxy.scrollTo(Int(CalendarBlock.hour(entry.begin)), anchor: .center)
            }
          }
        }
      }
    }
  }

  private func heading(_ day: Date, total: Int) -> some View {
    let today = Calendar.current.isDateInToday(day)
    let label = day.formatted(.dateTime.weekday(.abbreviated).day())
    return VStack(spacing: 5) {
      HStack(spacing: 6) {
        Button {
          store.showTracking(on: day)
        } label: {
          Text(label).font(.headline).padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(today ? Color.white : .primary)
            .background(today ? Color.indigo : .clear, in: Capsule())
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open tracking for \(label)")
        Button {
          store.editor = store.draft(on: day)
        } label: {
          Image(systemName: "plus").frame(width: 20, height: 20).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.secondary)
          .disabled(store.choices.isEmpty).help("Add entry on \(label)")
      }
      Text(total == 0 ? "—" : Clock.duration(total)).font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity)
  }

  private func hourLines(scale: CGFloat) -> some View {
    VStack(spacing: 0) {
      ForEach(0..<24, id: \.self) { hour in
        HStack(alignment: .top, spacing: 0) {
          Text(String(format: "%02d:00", hour))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .frame(width: gutter).padding(.top, 3)
          VStack(spacing: 0) {
            Divider()
            Spacer()
            Divider().opacity(0.35)
            Spacer()
          }
        }.frame(height: scale).id(hour)
      }
    }
  }

  private func column(_ day: Date, entries: [Entry], now: Date, width: CGFloat, scale: CGFloat)
    -> some View
  {
    let today = Calendar.current.isDate(day, inSameDayAs: now)
    let blocks = CalendarBlock.layout(entries, on: day, now: now, scale: scale)
    return ZStack(alignment: .topLeading) {
      Rectangle().fill(today ? Color.indigo.opacity(0.05) : Color.clear)
      Rectangle().fill(.primary.opacity(0.08)).frame(width: 1)
      ForEach(blocks) { block in
        let lane = width / CGFloat(block.lanes)
        event(block, day: day, width: lane)
          .offset(x: CGFloat(block.lane) * lane + 2, y: block.top + 1)
      }
      if today {
        Rectangle().fill(.red).frame(height: 1)
          .overlay(alignment: .leading) { Circle().fill(.red).frame(width: 6, height: 6) }
          .offset(y: CalendarBlock.hour(now) * scale).allowsHitTesting(false)
      }
    }.frame(width: width, height: 24 * scale)
  }

  private func event(_ block: CalendarBlock, day: Date, width: CGFloat) -> some View {
    let entry = block.entry
    let choice = store.resolve(entry)
    let title = entry.description.flatMap { $0.isEmpty ? nil : $0 } ?? choice.title
    let end = entry.end.map { String(Clock.time($0).prefix(5)) } ?? "Running"
    let start = String(Clock.time(entry.begin).prefix(5))
    let times = "\(start) – \(end)"
    let local = store.isLocal(entry)
    return Button {
      store.editor = Draft(choice: choice, day: day, entry: entry)
    } label: {
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.callout.weight(.semibold)).lineLimit(block.height > 78 ? 2 : 1)
        if block.height >= 62 {
          Text(title == choice.title ? choice.project : choice.title)
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        if block.height >= 43 {
          ViewThatFits(in: .horizontal) {
            Text(times)
            Text(start)
          }.font(.caption.monospacedDigit()).lineLimit(1)
        }
      }.multilineTextAlignment(.leading)
        .padding(.leading, 9).padding(.trailing, 4).padding(.top, block.height >= 43 ? 5 : 2)
        .frame(width: max(1, width - 4), height: block.height - 2, alignment: .topLeading)
        .background(choice.tint.opacity(0.18))
        .overlay(alignment: .leading) { Rectangle().fill(choice.tint).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay {
          if local {
            RoundedRectangle(cornerRadius: 5).strokeBorder(
              .orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
          }
        }.contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel("Edit \(title), \(times)")
      .help(
        "\(title) · \(choice.label)\n\(Clock.time(entry.begin)) – \(entry.end.map(Clock.time) ?? "Running")"
      )
  }
}
