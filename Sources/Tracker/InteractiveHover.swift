import SwiftUI

// Use the same SwiftUI paths for backgrounds, borders, and AppKit hover overlays.
enum ControlShape {
  static let row = RoundedRectangle(cornerRadius: 8)
  static let compact = RoundedRectangle(cornerRadius: 6)
  static let record = RoundedRectangle(cornerRadius: 5)
}

enum HoverStyle {
  case pointerOnly, capsule, icon, compact, row, record(Color), field

  var usesPointingHand: Bool {
    if case .field = self { return false }
    return true
  }
}

extension View {
  func interactiveHover() -> some View {
    modifier(ControlHover())
  }

  func interactiveHover(_ style: HoverStyle) -> some View {
    overlay { HoverOverlay(style: style).allowsHitTesting(false) }
  }
}

// Shade the native control itself so the highlight follows its actual bezel.
private struct ControlHover: ViewModifier {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorScheme) private var scheme
  @State private var hovered = false

  func body(content: Content) -> some View {
    content
      .brightness(enabled && hovered ? (scheme == .dark ? 0.08 : -0.06) : 0)
      .onHover { hovered = $0 }
      .interactiveHover(.pointerOnly)
  }
}

private struct HoverOverlay: NSViewRepresentable {
  let style: HoverStyle

  func makeNSView(context: Context) -> CursorView { CursorView() }

  func updateNSView(_ view: CursorView, context: Context) {
    view.style = style
    view.enabled = context.environment.isEnabled
  }
}

// Use the same tracking area for the cursor and the highlight, including native list rows.
private final class CursorView: NSView {
  var style: HoverStyle = .pointerOnly {
    didSet { if hovered { needsDisplay = true } }
  }
  var enabled = true {
    didSet { if enabled != oldValue { updateTrackingAreas() } }
  }
  private var hovered = false {
    didSet { if hovered != oldValue { needsDisplay = true } }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    let rect = bounds.intersection(visibleRect)
    guard enabled, !rect.isEmpty else {
      hovered = false
      return
    }
    if let window, !rect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
      hovered = false
    }
    var options: NSTrackingArea.Options = [.activeInKeyWindow, .mouseEnteredAndExited]
    if style.usesPointingHand { options.formUnion([.cursorUpdate, .mouseMoved]) }
    addTrackingArea(NSTrackingArea(rect: rect, options: options, owner: self, userInfo: nil))
  }

  override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
  override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
  override func mouseEntered(with event: NSEvent) {
    hovered = true
    if style.usesPointingHand { NSCursor.pointingHand.set() }
  }
  override func mouseExited(with event: NSEvent) {
    hovered = false
    if style.usesPointingHand && NSCursor.current == .pointingHand { NSCursor.arrow.set() }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard hovered, enabled else { return }
    switch style {
    case .pointerOnly:
      return
    case .capsule:
      NSColor.labelColor.withAlphaComponent(0.10).setFill()
      path(Capsule()).fill()
    case .icon:
      NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
      path(Circle()).fill()
    case .compact:
      NSColor.labelColor.withAlphaComponent(0.08).setFill()
      path(ControlShape.compact).fill()
    case .row:
      NSColor.labelColor.withAlphaComponent(0.08).setFill()
      path(ControlShape.row).fill()
    case .record(let tint):
      NSColor(tint).withAlphaComponent(0.18).setFill()
      path(ControlShape.record).fill()
    case .field:
      NSColor.controlAccentColor.withAlphaComponent(0.55).setStroke()
      path(ControlShape.row.inset(by: 0.5)).stroke()
    }
  }

  private func path(_ shape: some Shape) -> NSBezierPath {
    NSBezierPath(cgPath: shape.path(in: bounds).cgPath)
  }
}

// SwiftUI turns alert and confirmation actions into native buttons, dropping view modifiers.
@MainActor
func installDialogCursors(_ notification: Notification) {
  guard let panel = notification.object as? NSPanel, panel.isSheet,
    let content = panel.contentView else { return }

  func install(in view: NSView) {
    if let button = view as? NSButton {
      guard button.isEnabled, !button.subviews.contains(where: { $0 is CursorView }) else { return }
      let cursor = CursorView(frame: button.bounds)
      // Standard alert actions have pill-shaped bezels on macOS 26.
      // Other native styles keep their own drawing.
      if #available(macOS 26, *), button.isBordered, button.bezelStyle == .push {
        cursor.style = .capsule
      }
      cursor.autoresizingMask = [.width, .height]
      button.addSubview(cursor)
    } else {
      view.subviews.forEach { install(in: $0) }
    }
  }
  install(in: content)
}
