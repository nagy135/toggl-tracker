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

  static func layout(
    _ entries: [Entry], on day: Date, now: Date, scale: CGFloat, previewID: Int? = nil
  ) -> [CalendarBlock] {
    let tomorrow = Clock.shift(day, 1)
    var blocks = entries.compactMap { entry -> CalendarBlock? in
      // Only clickable records need a minimum hit area. Show the draft's actual length.
      let minimum: CGFloat = entry.id == previewID ? 4 : 22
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

struct CalendarZoom: Equatable {
  private static let defaultHours: CGFloat = 10
  private static let limits: ClosedRange<CGFloat> = (defaultHours / 24)...4
  private static let steps: [CGFloat] = [
    limits.lowerBound, 0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3, limits.upperBound,
  ]
  private(set) var factor: CGFloat = 1
  var smaller: CGFloat? { Self.steps.last { $0 < factor } }
  var larger: CGFloat? { Self.steps.first { $0 > factor } }

  mutating func set(_ value: CGFloat) {
    factor = min(Self.limits.upperBound, max(Self.limits.lowerBound, value))
  }

  func hourHeight(in viewport: CGFloat) -> CGFloat {
    max(48, viewport / Self.defaultHours) * factor
  }

  // ScrollViewReader aligns the same fractional point in the grid and viewport.
  // Choose that fraction so the hour under the pinch stays at the same screen Y.
  static func scrollAnchor(
    offset: CGFloat, focus: CGFloat, viewport: CGFloat, oldScale: CGFloat, newScale: CGFloat
  ) -> UnitPoint {
    let scrollable = 24 * newScale - viewport
    guard scrollable > 0 else { return .top }
    let hour = (offset + focus) / oldScale
    let target = hour * newScale - focus
    return UnitPoint(x: 0.5, y: min(1, max(0, target / scrollable)))
  }
}

struct CalendarZoomControls: View {
  @Binding var zoom: CalendarZoom

  var body: some View {
    HStack(spacing: 0) {
      Button { if let smaller = zoom.smaller { zoom.set(smaller) } } label: {
        Image(systemName: "minus").frame(width: 28, height: 26).contentShape(Rectangle())
      }.accessibilityLabel("Zoom out").help("Zoom out").interactiveHover(.row)
        .disabled(zoom.smaller == nil)
      Button { zoom.set(1) } label: {
        Text("\(Int((zoom.factor * 100).rounded()))%")
          .font(.callout.monospacedDigit()).frame(width: 44, height: 26).contentShape(Rectangle())
      }.help("Reset zoom to 100%").accessibilityHint("Reset calendar zoom").interactiveHover(.row)
      Button { if let larger = zoom.larger { zoom.set(larger) } } label: {
        Image(systemName: "plus").frame(width: 28, height: 26).contentShape(Rectangle())
      }.accessibilityLabel("Zoom in").help("Zoom in").interactiveHover(.row)
        .disabled(zoom.larger == nil)
    }.buttonStyle(.plain).fixedSize()
      .background(.quaternary.opacity(0.55), in: ControlShape.row)
  }
}

struct WeekView: View {
  @Binding var zoom: CalendarZoom
  @State private var scrollOffset: CGFloat = 0
  @State private var pinchStart: (zoom: CalendarZoom, offset: CGFloat, focus: CGFloat)?
  @GestureState private var pinching = false
  @EnvironmentObject var store: Store
  static let gutter: CGFloat = 66
  @State private var displayedWeek: Date?

  var body: some View {
    let week = Clock.week(containing: store.displayDay)
    let start = week.lowerBound
    let dates = (0..<7).map { Clock.shift(start, $0) }
    let entries = store.calendarEntries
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
          }.foregroundStyle(.secondary).frame(width: Self.gutter)
          ForEach(dates.indices, id: \.self) { i in
            heading(dates[i], total: totals[i])
          }
        }.padding(.bottom, 12)
        Divider()
        GeometryReader { geo in
          let height = geo.size.height
          let scale = zoom.hourHeight(in: height)
          let width = (geo.size.width - Self.gutter) / 7
          ScrollViewReader { proxy in
            ScrollView {
              ZStack(alignment: .topLeading) {
                hourLines(scale: scale)
                HStack(spacing: 0) {
                  ForEach(dates, id: \.self) { day in
                    column(day, entries: entries, now: now, width: width, scale: scale)
                  }
                }.padding(.leading, Self.gutter)
              }
              .id("weekGrid")
              .onGeometryChange(for: CGFloat.self) { grid in
                -grid.frame(in: .scrollView).minY
              } action: { scrollOffset = $0 }
            }
            .simultaneousGesture(
              MagnifyGesture()
                .updating($pinching) { _, active, _ in active = true }
                .onChanged { value in
                  if pinchStart == nil {
                    pinchStart = (zoom, scrollOffset, value.startAnchor.y * height)
                  }
                  if let pinchStart { zoom.set(pinchStart.zoom.factor * value.magnification) }
                }
            )
            .onChange(of: pinching) { _, active in
              if !active { pinchStart = nil }
            }
            .onChange(of: zoom) { old, new in
              let anchor = CalendarZoom.scrollAnchor(
                offset: pinchStart?.offset ?? scrollOffset, focus: pinchStart?.focus ?? height / 2,
                viewport: height, oldScale: (pinchStart?.zoom ?? old).hourHeight(in: height),
                newScale: new.hourHeight(in: height))
              proxy.scrollTo("weekGrid", anchor: anchor)
            }
            .onChange(of: store.loading ? nil : start, initial: true) { _, week in
              guard let week, displayedWeek != week, store.previewEntry == nil else { return }
              displayedWeek = week
              let first = entries.map { max(week, $0.begin) }.map(CalendarBlock.hour).min() ?? 9
              proxy.scrollTo(max(0, Int(first - 0.25)), anchor: .top)
            }
            .onChange(of: store.previewEntry) { _, preview in
              guard let preview else { return }
              let top = CalendarBlock.hour(preview.begin) * scale
              let end = preview.end ?? now
              let bottom = Calendar.current.isDate(preview.begin, inSameDayAs: end)
                ? CalendarBlock.hour(end) * scale : 24 * scale
              let overflow = 24 * scale - height
              guard overflow > 0 else { return }
              let fits = bottom - top <= height
              if top < scrollOffset || (fits ? bottom : top) > scrollOffset + height {
                let target = fits ? (top + bottom - height) / 2 : top - 8
                proxy.scrollTo("weekGrid", anchor: UnitPoint(x: 0.5, y: min(1, max(0, target / overflow))))
              }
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
        }.buttonStyle(.plain).interactiveHover(.capsule).help("Open tracking for \(label)")
        Button {
          store.editor = store.draft(on: day)
        } label: {
          Image(systemName: "plus").frame(width: 20, height: 20).contentShape(Rectangle())
        }.buttonStyle(.plain).interactiveHover(.icon).foregroundStyle(.secondary)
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
            .frame(width: Self.gutter).padding(.top, 3)
          VStack(spacing: 0) {
            Divider()
            Spacer()
            if scale >= 36 {
              Divider().opacity(0.35)
              Spacer()
            }
          }
        }.frame(height: scale).id(hour)
      }
    }
  }

  private func column(_ day: Date, entries: [Entry], now: Date, width: CGFloat, scale: CGFloat)
    -> some View
  {
    let today = Calendar.current.isDate(day, inSameDayAs: now)
    let blocks = CalendarBlock.layout(
      entries, on: day, now: now, scale: scale, previewID: store.previewEntry?.id)
    return CalendarDayGrid(
      scale: scale, canAdd: !store.saving && !store.choices.isEmpty && !pinching,
      add: { store.editor = $0.draft(on: day, choice: store.currentChoice) }
    ) {
      Rectangle().fill(.primary.opacity(0.08)).frame(width: 1).allowsHitTesting(false)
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
      .background(today ? Color.indigo.opacity(0.05) : Color.clear)
  }

  @ViewBuilder
  private func event(_ block: CalendarBlock, day: Date, width: CGFloat) -> some View {
    let entry = block.entry
    let choice = store.resolve(entry)
    let title = entry.description.flatMap { $0.isEmpty ? nil : $0 } ?? choice.title
    let end = entry.end.map { String(Clock.time($0).prefix(5)) } ?? "Running"
    let start = String(Clock.time(entry.begin).prefix(5))
    let times = "\(start) – \(end)"
    let preview = entry.id == store.previewEntry?.id
    let local = store.isLocal(entry)
    let card = VStack(alignment: .leading, spacing: 3) {
      if preview && block.height < 43 {
        if block.height >= 20 {
          Text(times).font(.caption.monospacedDigit()).lineLimit(1)
        }
      } else {
        Text(title).font(.callout.weight(.semibold)).lineLimit(block.height > 78 ? 2 : 1)
      }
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
      .background(choice.tint.opacity(preview ? 0.32 : 0.18))
      .overlay(alignment: .leading) { Rectangle().fill(choice.tint).frame(width: 3) }
      .clipShape(ControlShape.record)
      .overlay {
        if preview {
          ControlShape.record.strokeBorder(choice.tint, lineWidth: 2)
        } else if local {
          ControlShape.record.strokeBorder(
            .orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        }
      }.contentShape(Rectangle())
    if preview {
      card
    } else {
      Button {
        store.editor = Draft(choice: choice, day: day, entry: entry)
      } label: {
        card
      }.buttonStyle(.plain).interactiveHover(.record(choice.tint))
        .accessibilityLabel("Edit \(title), \(times)")
        .help(
          "\(title) · \(choice.label)\n\(Clock.time(entry.begin)) – \(entry.end.map(Clock.time) ?? "Running")"
        )
    }
  }
}
