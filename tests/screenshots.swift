#if JOBDECK_SCREENSHOTS
  import SwiftUI
  import AppKit

  // Render real views from deterministic sample records. No app startup, accounts,
  // permissions, persistence, service workers or inventory are involved.
  @main struct Screenshots {
    @MainActor static func main() throws {
      let app = NSApplication.shared
      app.setActivationPolicy(.prohibited)
      let model = Dashboard()
      let now = Date()
      model.refreshed = now
      model.day.populateExample()
      model.refreshed = model.day.now
      model.sentinel.populateExample()
      model.pins = []
      model.jobs = [
        "Archive design exports", "Build documentation", "Check backup status",
        "Generate test report", "Index project notes", "Prepare weekly digest",
        "Render preview images", "Sync product catalog", "Update local cache",
      ].enumerated().map { i, name in
        let running = [0, 2, 4].contains(i)
        let stamp = String(format: "%02d:00", i * 2 + 4)
        return Job(
          id: "demo-\(i)", name: name, kind: "launchd", scope: "user", command: "/usr/bin/true",
          cwd: "", status: running ? "running" : i == 6 ? "disabled" : "scheduled",
          schedule: "Daily", scheduleData: Schedule(type: "daily", time: stamp), stdout: "",
          stderr: "", label: "example.\(i)", path: nil, lastExit: "0", pid: running ? 100 + i : nil,
          archivedAt: nil, managed: true, controllable: true, running: running, keepAlive: false,
          manualRun: false)
      }
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "yyyy-MM-dd"
      f.timeZone = TimeZone(identifier: "America/Toronto")
      for slot in 1...2 {
        let u = DailyUsage(
          records: slot * 42, incoming: slot * 9, outgoing: slot * 5, sent: slot * 4, capped: 0,
          used: slot * 8, limit: 120, contactLimit: 30, zone: "America/Toronto",
          day: f.string(from: now))
        model.communications.account[slot] = AccountHealth(
          slot: slot, contacts: slot * 3, ending: slot == 1 ? "0101" : "0102", away: "Off",
          connected: true, verified: true, running: true, paused: false, latency: 12, usage: u)
      }
      model.communications.queue = QueueHealth(
        armed: 0, count: 3, enabled: false, paused: true, tick: nil)
      model.pulse.reading = Readout(
        cpu: 17, memory: 48, free: 245e9, total: 512e9, swap: 0, down: 3.2e6, up: 421e3,
        temperature: 43, thermal: "Nominal")
      model.personal.digest = PersonalDigest(
        morning:"Clear · 12 °C. Three appointments left today. The next starts in 40 minutes. 12 unread · 3 reminders due. One overnight warning observed.",
        evening:"Three timed events ended. Two reminders completed. Two appointments tomorrow.",
        focus:"30 min from 10:20 AM · 3 items due · 1 recent alert",
        prep:"In 40 min · 30 min scheduled. Review the agenda and open commitments.",
        alert:["Two busy appointments overlap. Review your calendar."],
        next:model.day.plan?.next(model.day.now))
      model.care.journal.last = MachineCheck(
        crashes:["Video Editor":2],crashSources:2,
        resources:["Preview":[8,231],"Video Editor":[44,1700],"Music":[5,192]],
        battery:["health":96,"cycles":88,"charging":1])
      model.care.journal.points = [CarePoint(date:now,health:96,charge:72,plugged:1,cycles:88,
        latency:22,loss:0,signal:-56,noise:-91)]
      for (name, area) in [
        ("overview", Dashboard.Area.jobs), ("briefing", .nexus), ("studio", .nexus), ("mac-insights", .nexus), ("privacy-desk", .nexus), ("galaxy", .nexus), ("timeline", .nexus), ("operations", .nexus), ("shield", .nexus), ("intelligence", .nexus), ("sentinel", .security),
        ("whatsapp", .whatsapp),
      ] {
        model.area = area
        model.panel = name == "operations" ? .operations : name == "shield" ? .shield : name == "studio" ? .studio : name == "intelligence" ? .personal : .brief
        if name == "mac-insights" {model.panel = .analysis}
        if name == "privacy-desk" {model.panel = .privacy}
        if name == "timeline" {
          model.panel = .timeline
          var history = [Moment]()
          for i in 1...48 {
            let stamp = now.addingTimeInterval(Double(i) * -1690.0)
            let source = i % 3 == 0 ? "System" : "Jobs"
            let message = source == "System" ? "Memory sample recorded" : "Build documentation finished"
            history.append(Moment(date: stamp, group: source, text: message, warning: i == 13))
          }
          model.pulse.book.events = history
        }
        if name == "galaxy" {model.panel = .devices}
        let view = NSHostingView(
          rootView: Workspace(model: model).frame(width: 1280, height: 900).preferredColorScheme(
            .dark
          ).tint(ice))
        try capture(view, name: name)
        if name == "mac-insights" {model.panel = .analysis}
        if name == "privacy-desk" {model.panel = .privacy}
        if name == "timeline" {model.pulse.book.events=[]}
      }
      let voice = VoiceReply(defaults: UserDefaults(suiteName: UUID().uuidString)!)
      voice.refresh()
      let settings = NSHostingView(rootView: AssistantVoiceSettings(reply: voice).background(space))
      try capture(settings, name: "voice")
    }
    @MainActor static func capture<Content: View>(_ view: NSHostingView<Content>, name: String)
      throws
    {
      view.appearance = NSAppearance(named: .darkAqua)
      view.frame = NSRect(origin: .zero, size: view.fittingSize)
      let window = NSWindow(
        contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.contentView = view
      window.appearance = view.appearance
      view.layoutSubtreeIfNeeded()
      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: bitmap)
      // A window capture can inherit the monitor's ICC profile and hardware name.
      guard let standard = bitmap.converting(to: .sRGB, renderingIntent: .default),
        let png = standard.representation(using: .png, properties: [:])
      else { throw CocoaError(.fileWriteUnknown) }
      try png.write(
        to: URL(fileURLWithPath: "docs/images/" + name + ".png"))
      window.contentView = nil
    }
  }
#endif
