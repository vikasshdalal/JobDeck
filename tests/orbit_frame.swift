import AppKit

// Synthetic telemetry, confined to this graphics regression harness.
@main struct OrbitFrame {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    var data = OrbitData()
    for i in 0..<60 {
      let t = Double(i)
      var r = Readout()
      r.cpu = 22 + 9 * sin(t * 1.3) + 5 * cos(t * 2.8) + (i % 7 == 0 ? 32 : 0)
      r.memory = 68 + 6 * sin(t / 7)
      r.free = 92.2e9
      r.total = 494.4e9
      r.swap = 3e9
      r.temperature = 53 + 6 * sin(t / 4)
      r.thermal = "Nominal"
      r.down = 4e6 * (1 + cos(t * 1.97)) + Double(i % 8) * 1e6
      r.up = 5e5 * (1 + cos(t * 0.7))
      r.diskRead = 76e6
      r.diskWrite = 45e6
      data.trace.append(r)
      data.reading = r
    }
    data.signals = OrbitSignal.device(data.reading, data.trace)
    data.signals.insert(
      OrbitSignal(
        "focus", .info, .brief, "FOCUS", "Free now to 4:00 PM",
        "52 minutes between busy timed events   ·   All-day events excluded"), at: 0)
    data.scene = "TODAY"
    data.summary = [
      ("APPOINTMENTS", "2 left / 5 total"), ("NEXT START", "4:00 PM · in 52 min"),
      ("INBOX", "27 unread"), ("REMINDERS", "3 due"),
    ]
    let scale = Double(CommandLine.arguments[2])!
    let size = NSSize(width: 1280 * scale, height: 720 * scale)
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    let cg = context.cgContext
    cg.translateBy(x: 0, y: size.height)
    cg.scaleBy(x: 1, y: -1)
    let date = Calendar.current.date(
      from: DateComponents(year: 2026, month: 12, day: 29, hour: 15, minute: 8, second: 21))!
    func pixels(_ offset: Double, _ motion: Bool) -> Data {
      OrbitDrawing.render(
        CGRect(origin: .zero, size: size), data: data, date: date.addingTimeInterval(offset),
        motion: motion, drift: false)
      cg.flush()
      return Data(bytes: bitmap.bitmapData!, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
    }
    precondition(pixels(0.12, false) == pixels(0.83, false))
    precondition(pixels(0.12, true) != pixels(0.83, true))
    print("Motion and still-frame checks passed", size)
    let before = Date()
    for i in 0...9 {
      OrbitDrawing.render(
        CGRect(origin: .zero, size: size), data: data,
        date: date.addingTimeInterval(Double(i) / 10), motion: true, drift: false)
    }
    print("ms/frame", Date().timeIntervalSince(before) * 100)
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: CommandLine.arguments[1]))
  }
}
