import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(
  "Jobdeck.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let bg = NSBezierPath(
      roundedRect: NSRect(x: 52, y: 52, width: 920, height: 920), xRadius: 218, yRadius: 218)
    let cyan = NSColor(deviceRed: 0.18, green: 0.91, blue: 1, alpha: 1)
    let blue = NSColor(deviceRed: 0.08, green: 0.45, blue: 1, alpha: 1)
    let dark = NSColor(deviceRed: 0.015, green: 0.04, blue: 0.10, alpha: 1)
    NSGradient(colors: [dark, NSColor(deviceRed: 0.035, green: 0.20, blue: 0.29, alpha: 1)])!.draw(
      in: bg, angle: 80)
    cyan.withAlphaComponent(0.35).setStroke()
    bg.lineWidth = 8
    bg.stroke()
    let center = NSPoint(x: 512, y: 512)
    func arc(
      _ radius: CGFloat, _ start: CGFloat, _ end: CGFloat, _ width: CGFloat, _ color: NSColor
    ) {
      let p = NSBezierPath()
      p.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end)
      p.lineWidth = width
      color.setStroke()
      p.stroke()
    }
    context.setShadow(offset: .zero, blur: 36, color: cyan.withAlphaComponent(0.7).cgColor)
    for a in stride(from: CGFloat(0), to: 360, by: 120) {
      arc(320, a + 5, a + 115, 40, a == 120 ? blue : cyan)
      arc(260, a + 37, a + 121, 9, cyan)
    }
    if n >= 64 {
      for i in 0..<72 {
        let a = CGFloat(i) * 5
        arc(376, a, a + 1.35, i % 3 == 0 ? 36 : 16, cyan.withAlphaComponent(0.8))
      }
    }
    let bolt = NSBezierPath()
    bolt.move(to: NSPoint(x: 564, y: 724))
    for (x, y) in [(349, 476), (479, 476), (435, 293), (682, 562), (544, 562)] {
      bolt.line(to: NSPoint(x: x, y: y))
    }
    bolt.close()
    NSGradient(colors: [cyan, .white])!.draw(in: bolt, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(name))
  }
}
