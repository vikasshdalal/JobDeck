import AppKit

// Exercise Vision on synthetic text. This never requests screen recording.
@main struct CheckWindowText {
  @MainActor static func main() throws {
    let frame = NSRect(x: 0, y: 0, width: 920, height: 130)
    let image = NSImage(size: frame.size)
    image.lockFocus()
    NSColor.white.setFill()
    frame.fill()
    ("No space left on device" as NSString).draw(
      at: NSPoint(x: 25, y: 32),
      withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
    image.unlockFocus()
    guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      fatalError("Synthetic bitmap unavailable")
    }
    let text = try WindowHelp.recognize(bitmap)
    precondition(WindowHelp.suggest(text).contains("Storage"))
    print("Synthetic window recognition and local explanation passed.")
  }
}
