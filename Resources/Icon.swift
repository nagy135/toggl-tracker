import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let blue = NSColor(srgbRed: 0.31, green: 0.26, blue: 0.85, alpha: 1)
    let base = NSBezierPath(
      roundedRect: NSRect(x: 82, y: 82, width: 860, height: 860), xRadius: 194, yRadius: 194)
    NSGradient(starting: NSColor(srgbRed: 0.49, green: 0.50, blue: 1, alpha: 1), ending: blue)!
      .draw(in: base, angle: -75)
    let arc = NSBezierPath()
    arc.appendArc(
      withCenter: NSPoint(x: 512, y: 512), radius: 283, startAngle: 90, endAngle: 395,
      clockwise: false)
    arc.lineWidth = 82
    arc.lineCapStyle = .round
    NSColor.white.setStroke()
    arc.stroke()
    let hand = NSBezierPath()
    hand.move(to: NSPoint(x: 512, y: 667))
    hand.line(to: NSPoint(x: 512, y: 512))
    hand.line(to: NSPoint(x: 646, y: 429))
    hand.lineWidth = 73
    hand.lineCapStyle = .round
    hand.lineJoinStyle = .round
    hand.stroke()
    NSColor(srgbRed: 0.46, green: 1, blue: 0.87, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 592, y: 712, width: 98, height: 98)).fill()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    try image.representation(using: .png, properties: [:])!.write(
      to: dir.appending(path: "icon_\(size)x\(size)\(suffix).png"))
  }
}
