import ScreenSaver

@objc(JobdeckOrbitSaver)
final class JobdeckOrbitSaver: ScreenSaverView {
  private var data = OrbitData()
  private var last = Date.distantPast
  override var isFlipped: Bool { true }
  override init?(frame: NSRect, isPreview: Bool) {
    super.init(frame: frame, isPreview: isPreview)
    animationTimeInterval = isPreview ? 1 / 4 : 1 / 6
  }
  required init?(coder: NSCoder) { super.init(coder: coder) }
  override func startAnimation() {
    animationTimeInterval =
      NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : isPreview ? 1 / 4 : 1 / 6
    super.startAnimation()
    needsDisplay = true
  }
  override func animateOneFrame() { needsDisplay = true }
  override func draw(_ rect: NSRect) {
    let now = Date()
    if now.timeIntervalSince(last) > 3 {
      last = now
      data.reading.sample()
      data.trace = Array(data.trace.suffix(59)) + [data.reading]
      data.signals = OrbitSignal.device(data.reading, data.trace)
    }
    let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    data.index =
      !motion || data.signals.first?.level == .urgent
      ? 0 : Int(now.timeIntervalSinceReferenceDate / 14) % max(1, data.signals.count)
    OrbitDrawing.render(
      bounds, data: data, date: now,
      motion: motion, drift: true)
  }
}
