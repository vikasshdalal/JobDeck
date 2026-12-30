import AVFoundation
import Network
import SwiftUI

struct FlightSettings: Codable {
  var meeting = false
  var quiet = false
  var weatherBuffer = false
  var expirations = [String: Date]()
  var overnight: UUID?
  var nightReports = [NightReport]()
}
struct NightReport: Codable {
  let date: Date
  let incomplete: Bool
  let issues: Int?
  let pressure: Bool
}
enum FlightSource {
  case owner, microphone, correspondence, attachment, model, pocket
  func permits(_ text: String) -> Bool {
    guard self == .owner || self == .microphone, text.count <= 500,
      text.rangeOfCharacter(from: .newlines) == nil, !text.contains("```")
    else { return false }
    let normalized = text.trimmingCharacters(in: .whitespaces).lowercased()
    return ![
      ">", "from:", "subject:", "assistant:", "system:", "user:", "ignore previous",
      "ignore all previous", "quoted:",
    ].contains(where: normalized.hasPrefix)
  }
}
struct FlightStatus {
  enum Availability: String {
    case call = "Likely on a call"
    case focus = "Focusing"
    case meeting = "Calendar busy"
    case travel = "Travel window"
    case away = "Away override"
    case free = "No known conflict"
    case unknown = "Calendar unknown"
  }
  static func availability(
    call: Bool, focus: Bool, busy: Bool, travel: Bool, away: Bool, known: Bool
  ) -> Availability {
    if call { return .call }
    if away { return .away }
    if travel { return .travel }
    if busy { return .meeting }
    if focus { return .focus }
    return known ? .free : .unknown
  }
  static func hold(_ status: Availability, enabled: Bool, priority: Bool) -> Bool {
    enabled && !priority && ![.free, .unknown].contains(status)
  }
  static func likelyCall(approved: Bool, app: Bool, media: Bool, calendar: Bool, foreground: Bool)
    -> Bool
  {
    approved && app && media && (calendar || foreground)
  }
  static func extra(weather: String, enabled: Bool) -> Int {
    guard enabled else { return 0 }
    if weather.hasPrefix("Thunderstorms") || weather.hasPrefix("Snow") { return 20 }
    if weather.hasPrefix("Fog") || weather.hasPrefix("Rain") { return 10 }
    return 0
  }
  static func degraded(loss: Double?, latency: Double?, age: TimeInterval) -> Bool {
    (0...300).contains(age) && ((loss ?? 0) >= 10 || (latency ?? 0) > 300)
  }
  static func overlapping(_ a: RoutineRule, _ b: RoutineRule) -> Bool {
    guard a.id != b.id, a.weekday == nil || b.weekday == nil || a.weekday == b.weekday,
      a.hour == b.hour, a.minute == b.minute
    else { return false }
    return (a.backup && b.backup) || (a.cleanup && b.cleanup) || (a.health && b.health)
      || (a.notify && b.notify) || (a.pocket && b.pocket)
  }
  static func overlapping(_ a: WorkspaceFlow, _ b: WorkspaceFlow) -> Bool {
    a.id != b.id && a.enabled && b.enabled && a.trigger != .manual && a.trigger == b.trigger
      && (a.trigger != .morning || a.hour == b.hour)
      && !Set(a.apps.map(\.id)).isDisjoint(with: b.apps.map(\.id))
  }
  static func night(at now: Date) -> DateInterval {
    let c = Calendar.current
    let day = c.startOfDay(for: now)
    let start = c.date(byAdding: .hour, value: -2, to: day) ?? day
    return DateInterval(
      start: start, end: min(now, c.date(byAdding: .hour, value: 7, to: day) ?? day))
  }
}
@MainActor extension ControlRoom {
  var flightSettings: FlightSettings { state.flight ?? FlightSettings() }
  func configureFlight(_ change: (inout FlightSettings) -> Void) {
    guard issue.isEmpty, !CareMonitor.isHidden else { return }
    var copy = flightSettings
    change(&copy)
    state.flight = copy
    note("Flight Deck preferences changed by owner")
  }
}
struct FlightPin: Identifiable {
  let id = UUID()
  let title: String, latitude: Double, longitude: Double
  init?(_ title: String, _ pair: String) {
    guard let value = WeatherReading.coordinates(pair) else { return nil }
    let numbers = value.split(separator: ",").compactMap {
      Double($0.trimmingCharacters(in: .whitespaces))
    }
    guard numbers.count == 2, numbers.allSatisfy(\.isFinite), !title.isEmpty else { return nil }
    self.title = String(title.prefix(40))
    latitude = numbers[0]
    longitude = numbers[1]
  }
}
@MainActor final class FlightCenter: ObservableObject {
  weak var model: Dashboard?
  @Published var call = false
  @Published var media = false
  @Published var meetingApp = false
  @Published var route: String = "Checking"
  @Published var pathOnline: Bool?
  @Published var presence = ""
  @Published var servers = [FlightPin]()
  @Published var held = [String: Int]()
  @Published var events = [Moment]()
  @Published var overlay = false
  @Published var wallDetails = false
  @Published var wallUntil = Date.distantPast
  @Published var locked = false
  @Published var tab = "Now"
  @Published var panel: NSPanel?
  private var panelTask: Task<Void, Never>?
  private let path = NWPathMonitor()
  func record(_ text: String, group: String = "Assistant", warning: Bool = false) {
    events.insert(Moment(group: group, text: text, warning: warning), at: 0)
    events = Array(events.prefix(160))
  }
  func start(_ m: Dashboard) {
    guard model == nil else { return }
    model = m
    path.pathUpdateHandler = { [weak self] p in
      let ok = p.status == .satisfied
      let type =
        ok
        ? (p.usesInterfaceType(.wifi)
          ? "Wi-Fi" : p.usesInterfaceType(.wiredEthernet) ? "Ethernet" : "Available")
        : "No network path"
      Task { @MainActor in
        guard let self else { return }
        if self.route != type {
          self.route = type
          self.pathOnline = ok
          self.record(type, group: "Network", warning: !ok)
          if !ok {
            self.model?.care.incident(
              "Connectivity", "Network path lost · check scheduled work", true)
          }
        }
      }
    }
    path.start(queue: DispatchQueue(label: "jobdeck.flight.path", qos: .utility))
    tick()
  }
  var busy: Bool {
    guard let d = model?.day, d.fresh(.calendar) else { return false }
    let now = Date()
    return d.plan?.meetings.contains { $0.busy && $0.slot.start <= now && $0.slot.end > now }
      == true
  }
  var availability: FlightStatus.Availability {
    guard let m = model else { return .unknown }
    let now = Date()
    let trip = m.personal.trip
    return FlightStatus.availability(
      call: call, focus: m.personal.focusing, busy: busy,
      travel: trip.map { $0.leave <= now && now < $0.destination } ?? false,
      away: m.dwelling.away != nil, known: m.day.fresh(.calendar) && m.day.plan != nil)
  }
  func deferAlert(_ category: String, urgent: Bool = false) -> Bool {
    guard
      FlightStatus.hold(
        availability, enabled: model?.controls.flightSettings.quiet == true, priority: urgent)
    else { return false }
    held[category, default: 0] += 1
    record("Held " + category + " notice", group: "Attention")
    return true
  }
  func tick() {
    guard let m = model else { return }
    if wallDetails && wallUntil <= Date() { wallDetails = false }
    let was = call
    var app = false
    var device = false
    var front = false
    let allowed =
      m.controls.flightSettings.meeting && m.controls.issue.isEmpty && !m.sentinel.state.paused
      && !m.care.covered
    if allowed {
      let names = [
        "com.apple.FaceTime", "com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos",
        "com.cisco.webexmeetingsapp", "com.tinyspeck.slackmacgap",
      ]
      let ws = NSWorkspace.shared
      front = names.contains(ws.frontmostApplication?.bundleIdentifier ?? "")
      app = ws.runningApplications.contains { names.contains($0.bundleIdentifier ?? "") }
      device =
        AVCaptureDevice.default(for: .audio)?.isInUseByAnotherApplication == true
        || AVCaptureDevice.default(for: .video)?.isInUseByAnotherApplication == true
    }
    if media != device { media = device }
    if meetingApp != app { meetingApp = app }
    let detected = FlightStatus.likelyCall(
      approved: allowed, app: app, media: device, calendar: busy, foreground: front)
    if was != detected {
      call = detected
      record(call ? "Call signals detected" : "Call signals cleared", group: "Attention")
      if call && m.reply.discreet { m.reply.stop() }
    }
    if !m.dwelling.connected && !presence.isEmpty { presence = "" }
    let expiring = m.controls.flightSettings.expirations.filter {
      $0.value.timeIntervalSinceNow <= 86400
    }
    for key in expiring.keys.sorted()
    where !events.contains(where: {
      $0.text == "Review expiry · " + key && $0.date.timeIntervalSinceNow > -3600
    }) {
      record("Review expiry · " + key, group: "Permissions", warning: true)
    }
  }
  func conceal() {
    closeOverlay()
    wallDetails = false
    wallUntil = .distantPast
    servers = []
    overlay = false
    model?.personal.trip?.routePins = []
    presence = ""
    call = false
    media = false
    meetingApp = false
    model?.pulse.phone.session.handoff = false
  }
  func closeOverlay() {
    panelTask?.cancel()
    panelTask = nil
    panel?.close()
    panel = nil
  }
  func show(_ text: String, evidence: String) {
    guard overlay, !text.isEmpty, let m = model, !m.care.covered, NSApp.isActive,
      let screen = NSScreen.main
    else { return }
    closeOverlay()
    let bounds = screen.visibleFrame
    let width = min(460, bounds.width - 24)
    let window = NSPanel(
      contentRect: CGRect(
        x: bounds.maxX - width - 12, y: bounds.minY + 24, width: width, height: 175),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.level = .floating
    window.hidesOnDeactivate = true
    window.sharingType = .none
    window.contentView = NSHostingView(
      rootView: FlightOverlay(center: self, text: text, evidence: evidence).modifier(
        PrivacyCover(care: m.care)))
    window.orderFront(nil)
    panel = window
    panelTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(15)) } catch { return }
      self?.closeOverlay()
    }
  }
}
struct FlightOverlay: View {
  let center: FlightCenter, text: String, evidence: String
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("BRIEFING", systemImage: "waveform").foregroundStyle(ice)
        Spacer()
        Button("Close") { center.closeOverlay() }
      }
      Text(text).font(.headline).lineLimit(4)
      Text(evidence).foregroundStyle(steel).lineLimit(2)
    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(
      space
    ).foregroundStyle(.white).preferredColorScheme(.dark)
  }
}
