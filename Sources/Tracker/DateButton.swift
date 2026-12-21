import SwiftUI

struct DateButton: View {
  let title: String
  @Binding var selection: Date
  @State private var showingCalendar = false

  init(_ title: String, selection: Binding<Date>) {
    self.title = title
    _selection = selection
  }

  var body: some View {
    Button {
      showingCalendar.toggle()
    } label: {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 7) {
          Image(systemName: "calendar").foregroundStyle(.secondary)
          Text(selection, format: .dateTime.day().month(.abbreviated).year())
            .fontWeight(.medium).monospacedDigit()
          Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        Image(systemName: "calendar")
      }
      .padding(.horizontal, 10).frame(height: 30)
      .background(.quaternary.opacity(0.65), in: ControlShape.row)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).interactiveHover(.row)
    .help(selection.formatted(date: .complete, time: .omitted))
    .accessibilityLabel(title)
    .accessibilityValue(selection.formatted(date: .complete, time: .omitted))
    .popover(isPresented: $showingCalendar, arrowEdge: .bottom) {
      MonthPicker(selection: selection) { date in
        showingCalendar = false
        if !Calendar.current.isDate(selection, inSameDayAs: date) { selection = date }
      }
    }
  }
}

private struct MonthPicker: View {
  let selection: Date
  let choose: (Date) -> Void
  @State private var cursor: Date
  @FocusState private var focused: Bool
  private let calendar = Calendar.current

  init(selection: Date, choose: @escaping (Date) -> Void) {
    self.selection = selection
    self.choose = choose
    _cursor = State(initialValue: selection)
  }

  var body: some View {
    let month = calendar.dateInterval(of: .month, for: cursor)!
    let first = Clock.week(containing: month.start).lowerBound
    VStack(spacing: 10) {
      HStack(spacing: 2) {
        Text(cursor, format: .dateTime.month(.wide).year())
          .font(.headline).padding(.leading, 6)
        Spacer()
        monthButton(-1)
        Button { choose(Date()) } label: {
          Text("Today").font(.callout.weight(.medium)).frame(width: 50, height: 28)
            .contentShape(Rectangle())
        }.interactiveHover(.row)
        monthButton(1)
      }
      Grid(horizontalSpacing: 4, verticalSpacing: 4) {
        GridRow {
          ForEach(0..<7, id: \.self) { column in
            Text(Clock.shift(first, column), format: .dateTime.weekday(.short))
              .font(.caption.weight(.medium)).foregroundStyle(.secondary)
              .frame(height: 22).accessibilityHidden(true)
          }
        }
        ForEach(0..<6, id: \.self) { row in
          GridRow {
            ForEach(0..<7, id: \.self) { column in
              let day = Clock.shift(first, 7 * row + column)
              dayButton(day, inMonth: month.contains(day))
            }
          }
        }
      }
      .focusable().focusEffectDisabled().focused($focused)
      .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
        switch press.key {
        case .leftArrow: cursor = Clock.shift(cursor, -1)
        case .rightArrow: cursor = Clock.shift(cursor, 1)
        case .upArrow: cursor = Clock.shift(cursor, -7)
        case .downArrow: cursor = Clock.shift(cursor, 7)
        case .return: choose(cursor)
        default: return .ignored
        }
        return .handled
      }
    }
    .buttonStyle(.plain).padding(14).frame(width: 290)
    .onAppear {
      cursor = selection
      focused = true
    }
  }

  private func monthButton(_ offset: Int) -> some View {
    let title = offset < 0 ? "Previous month" : "Next month"
    return Button {
      if let date = calendar.date(byAdding: .month, value: offset, to: cursor) { cursor = date }
    } label: {
      Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
        .font(.callout.weight(.semibold)).frame(width: 28, height: 28).contentShape(Rectangle())
    }.accessibilityLabel(title).help(title).interactiveHover(.row)
  }

  private func dayButton(_ day: Date, inMonth: Bool) -> some View {
    let selected = calendar.isDate(day, inSameDayAs: selection)
    let today = calendar.isDateInToday(day)
    let outlined = focused && calendar.isDate(day, inSameDayAs: cursor) && !selected
    return Button { choose(day) } label: {
      Text(day, format: .dateTime.day())
        .fontWeight(selected || today ? .semibold : .regular)
        .foregroundStyle(selected ? Color.white : today ? .indigo : inMonth ? .primary : .secondary)
        .frame(width: 34, height: 32)
        .background(selected ? Color.indigo : .clear, in: ControlShape.row)
        .overlay {
          if outlined { ControlShape.row.strokeBorder(.indigo) }
        }
        .contentShape(Rectangle())
    }
    .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
    .accessibilityAddTraits(selected ? .isSelected : [])
    .interactiveHover(.row)
  }
}
