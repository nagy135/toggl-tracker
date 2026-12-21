import SwiftUI

// The grid shows local wall time, so map its rows to minutes, even on days with a clock change.
struct CalendarSelection: Equatable {
  private static let step = 5
  private static let dayEnd = 24 * 60
  let start: Int
  let end: Int

  static func minute(at y: CGFloat, scale: CGFloat) -> Int {
    let fraction = min(24, max(0, y / scale))
    return Int((fraction * 60 / CGFloat(step)).rounded()) * step
  }

  init?(from anchor: CGFloat, to current: CGFloat, scale: CGFloat) {
    guard abs(current - anchor) >= 3 else { return nil }
    let a = Self.minute(at: anchor, scale: scale)
    let b = Self.minute(at: current, scale: scale)
    if a == b {
      let lower = current < anchor ? a - Self.step : a
      start = max(0, min(lower, Self.dayEnd - Self.step))
      end = start + Self.step
    } else {
      start = min(a, b)
      end = max(a, b)
    }
  }

  private func time(_ minute: Int) -> String {
    String(format: "%02d:%02d", minute / 60, minute % 60)
  }

  var label: String { "\(time(start)) – \(time(end))" }

  func draft(on day: Date, choice: Choice) -> Draft {
    var draft = Draft(choice: choice, day: day)
    draft.start = time(start) + ":00"
    draft.endDate = end == Self.dayEnd ? Clock.shift(day, 1) : day
    draft.stop = time(end % Self.dayEnd) + ":00"
    draft.updateDuration()
    return draft
  }
}

// Only the empty background starts a drag. Existing entry buttons stay above it.
struct CalendarDayGrid<Content: View>: View {
  let scale: CGFloat
  let canAdd: Bool
  let add: (CalendarSelection) -> Void
  @ViewBuilder let content: Content
  @GestureState private var selection: CalendarSelection?
  @State private var hoverMinute: Int?

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 3)
            .updating($selection) { drag, value, _ in
              value = CalendarSelection(from: drag.startLocation.y, to: drag.location.y, scale: scale)
            }
            .onEnded { drag in
              guard canAdd, let range = CalendarSelection(
                from: drag.startLocation.y, to: drag.location.y, scale: scale
              ) else { return }
              add(range)
            }
        )
        .onContinuousHover { phase in
          switch phase {
          case .active(let point):
            hoverMinute = CalendarSelection.minute(at: point.y, scale: scale)
          case .ended:
            hoverMinute = nil
          }
        }
        .interactiveHover(.pointerOnly)
        .disabled(!canAdd)
      if canAdd, selection == nil, let hoverMinute {
        Capsule().fill(.indigo.opacity(0.55)).frame(height: 2)
          .padding(.horizontal, 3)
          .offset(y: min(24 * scale - 2, max(0, CGFloat(hoverMinute) * scale / 60 - 1)))
          .allowsHitTesting(false)
      }
      content
    }
    .overlay(alignment: .top) {
      if canAdd, let selection {
        let top = CGFloat(selection.start) * scale / 60
        let height = CGFloat(selection.end - selection.start) * scale / 60
        let shape = RoundedRectangle(cornerRadius: min(5, height / 2))
        shape.fill(.indigo.opacity(0.22))
          .overlay { shape.strokeBorder(.indigo, lineWidth: 1.5) }
          .frame(height: height)
          .padding(.horizontal, 2)
          .overlay {
            Text(selection.label).font(.caption.weight(.semibold).monospacedDigit())
              .lineLimit(1).minimumScaleFactor(0.8)
              .foregroundStyle(.white).padding(.horizontal, 6).frame(height: 20)
              .background(.indigo, in: ControlShape.compact)
              .offset(y: height >= 24 ? 0 : (top >= 24 ? -height / 2 - 12 : height / 2 + 12))
          }
          .offset(y: top)
          .allowsHitTesting(false)
      }
    }
  }
}
