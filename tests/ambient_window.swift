import SwiftUI

// Interactive local regression. Two temporary windows, no live dashboard startup.
@main struct OrbitWindowCheck {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    Task { @MainActor in
      let controller = OrbitWindow()
      let d = Dashboard()
      let view = Ambient(
        model: d, pulse: d.pulse, monitor: d.sentinel, hub: d.communications,
        agent: d.learner, day: d.day, orbitWindow: controller)
      let orbit = NSWindow(contentViewController: NSHostingController(rootView: view))
      orbit.title = "Orbit window test"
      orbit.styleMask.insert(.fullSizeContentView)
      orbit.titleVisibility = .hidden
      orbit.collectionBehavior = [.fullScreenNone]
      orbit.setContentSize(NSSize(width: 920, height: 620))
      orbit.center()
      let other = NSWindow(
        contentRect: NSRect(x: 100, y: 120, width: 280, height: 100),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
      other.title = "Dashboard stand-in"
      orbit.makeKeyAndOrderFront(nil)
      app.activate(ignoringOtherApps: true)
      try? await Task.sleep(for: .milliseconds(500))
      other.makeKeyAndOrderFront(nil)
      try? await Task.sleep(for: .milliseconds(300))
      guard other.isKeyWindow, orbit.collectionBehavior.contains(.fullScreenPrimary) else {
        print("Test window did not attach or gain focus")
        exit(1)
      }
      let original = orbit.frame
      for entering in [true, false] {
        controller.toggle()
        controller.toggle()  // a rapid second click should be ignored during animation
        for _ in 0..<100 where controller.transitioning {
          try? await Task.sleep(for: .milliseconds(50))
        }
        guard controller.fullScreen == entering, orbit.styleMask.contains(.fullScreen) == entering,
          !other.styleMask.contains(.fullScreen)
        else {
          print("Full screen transition failed", entering)
          exit(1)
        }
        if entering {
          guard let screen = orbit.screen, abs(orbit.frame.width - screen.frame.width) < 2,
            abs(orbit.frame.height - screen.frame.height) < 2
          else {
            print("Orbit failed to fill its screen")
            exit(1)
          }
        }
        try? await Task.sleep(for: .milliseconds(500))
      }
      guard abs(original.width - orbit.frame.width) < 2,
        abs(original.height - orbit.frame.height) < 2
      else {
        print("Orbit did not restore window dimensions")
        exit(1)
      }
      print(
        "Orbit entered and exited native full screen, restored dimensions and left the focused dashboard alone."
      )
      d.desk.setup(d) {}
      d.desk.showIsland(true)
      guard let island = d.desk.island, island.isVisible else { fatalError("Missing island") }
      let originalHeight = island.frame.height
      d.desk.expanded = true
      d.desk.resize()
      precondition(island.frame.height > originalHeight)
      d.desk.showIsland(false)
      precondition(!island.isVisible)
      for screen in d.desk.screens {
        let id = DisplayDesk.key(screen)
        for type in [DisplayDesk.Assignment.system,.day,.security] {
          d.desk.assign(screen,type)
          try? await Task.sleep(for:.milliseconds(160))
          guard let board=d.desk.boards[id] else { fatalError("Board missing") }
          precondition(board.isVisible && board.frame == screen.visibleFrame)
          d.desk.remove(id)
          precondition(!board.isVisible)
        }
      }
      print("Island and three board types passed on \(d.desk.screens.count) displays.")
      app.terminate(nil)
    }
    app.run()
  }
}
