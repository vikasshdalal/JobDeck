import ScreenSaver

@objc(JobdeckOrbitSaver)
final class JobdeckOrbitSaver: ScreenSaverView {
  private var data = OrbitData()
  private let options = ScreenSaverDefaults(forModuleWithName: "local.jobdeck.orbit")
  private var sheet: NSWindow?
  private let scenes = NSPopUpButton(frame: .zero, pullsDown: false)
  private let cycle = NSButton(
    checkboxWithTitle: "Rotate scenes each minute", target: nil, action: nil)
  private var quiet: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      || ProcessInfo.processInfo.isLowPowerModeEnabled
  }
  override var hasConfigureSheet: Bool { true }
  override var configureSheet: NSWindow? {
    if sheet == nil {
      let panel = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 380, height: 190), styleMask: [.titled],
        backing: .buffered, defer: false)
      panel.isReleasedWhenClosed = false
      scenes.addItems(withTitles: OrbitTheme.allCases.map(\.rawValue))
      let save = NSButton(title: "Done", target: self, action: #selector(saveScene))
      save.keyEquivalent = "\r"
      let controls = NSStackView(views: [
        NSTextField(labelWithString: "Jobdeck Orbit · Device readings only"), scenes, cycle, save,
      ])
      controls.orientation = .vertical
      controls.spacing = 12
      controls.frame = NSRect(x: 18, y: 15, width: 344, height: 160)
      panel.contentView?.addSubview(controls)
      sheet = panel
    }
    scenes.selectItem(withTitle: options?.string(forKey: "scene") ?? OrbitTheme.orbital.rawValue)
    cycle.state = options?.bool(forKey: "cycle") == true ? .on : .off
    return sheet
  }
  @objc private func saveScene() {
    options?.set(scenes.titleOfSelectedItem, forKey: "scene")
    options?.set(cycle.state == .on, forKey: "cycle")
    options?.synchronize()
    if let sheet { sheet.sheetParent?.endSheet(sheet) }
    last = .distantPast
  }
  private var last = Date.distantPast
  override var isFlipped: Bool { true }
  override init?(frame: NSRect, isPreview: Bool) {
    super.init(frame: frame, isPreview: isPreview)
    animationTimeInterval = isPreview ? 1 / 4 : 1 / 6
  }
  required init?(coder: NSCoder) { super.init(coder: coder) }
  override func startAnimation() {
    animationTimeInterval =
      quiet ? 1 : isPreview ? 1 / 4 : 1 / 6
    super.startAnimation()
    needsDisplay = true
  }
  override func animateOneFrame() { needsDisplay = true }
  override func draw(_ rect: NSRect) {
    let now = Date()
    if now.timeIntervalSince(last) > (quiet ? 12 : 3) {
      animationTimeInterval = quiet ? 1 : isPreview ? 1 / 4 : 1 / 6
      data.theme =
        options?.bool(forKey: "cycle") == true && !quiet
        ? OrbitTheme.allCases[
          Int(now.timeIntervalSinceReferenceDate / 60) % OrbitTheme.allCases.count]
        : OrbitTheme(rawValue: options?.string(forKey: "scene") ?? "") ?? .orbital
      data.adaptive = true
      last = now
      data.reading.sample()
      data.trace = Array(data.trace.suffix(59)) + [data.reading]
      data.signals = OrbitSignal.device(data.reading, data.trace)
    }
    let motion = !quiet
    data.index =
      !motion || data.signals.first?.level == .urgent
      ? 0 : Int(now.timeIntervalSinceReferenceDate / 14) % max(1, data.signals.count)
    OrbitDrawing.render(
      bounds, data: data, date: now,
      motion: motion, drift: motion)
  }
}
