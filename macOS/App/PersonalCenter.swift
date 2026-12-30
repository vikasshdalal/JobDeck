import MapKit
import SwiftUI
import UserNotifications

struct ModelTrial: Decodable {
  struct Case: Decodable, Identifiable {
    let name, prompt, answer, reference: String
    let local, baseline: [Int]
    var id: String { name }
  }
  let cases: [Case]
  func counts(_ key: KeyPath<Case, [Int]>) -> [Int] {
    (0..<4).map { i in
      cases.filter { $0[keyPath: key].indices.contains(i) && $0[keyPath: key][i] == 1 }.count
    }
  }
}

enum IntelligenceTab: String, CaseIterable {
  case day = "Day"
  case life = "Life"
  case sources = "Library"
  case screen = "Screen"
  case activity = "Routine"
  case models = "Diagnostics"
}

struct LocalTravel {
  var destination: Date
  var travel: Int
  var buffer: Int
  var fromCalendar = false
  var viaMaps = false
  var weatherMinutes = 0
  var estimatedAt = Date()
  var routePins = [FlightPin]()
  var leave: Date { destination.addingTimeInterval(-60 * Double(travel + buffer)) }
  static func estimate(distance: Double, speed: Double) -> Int? {
    guard distance.isFinite, speed.isFinite, distance > 0, distance <= 3000, speed >= 1,
      speed <= 300
    else { return nil }
    return Int(ceil(distance * 60 / speed))
  }
  static func maps(_ origin: String, _ destination: String, arrival:Date) async throws -> (Int,[FlightPin]) {
    func find(_ address: String) async throws -> MKMapItem {
      let q = MKLocalSearch.Request()
      q.naturalLanguageQuery = address
      guard let item = try await MKLocalSearch(request: q).start().mapItems.first else {
        throw Engine.failure("Route location unavailable.")
      }
      return item
    }
    let request = MKDirections.Request()
    request.source = try await find(origin)
    request.destination = try await find(destination)
    request.transportType = .automobile
    request.arrivalDate = arrival
    let eta = try await MKDirections(request: request).calculateETA()
    guard eta.expectedTravelTime > 0, eta.expectedTravelTime < 604800 else {
      throw Engine.failure("No travel estimate available.")
    }
    let pins = [("Start",request.source),("Destination",request.destination)].compactMap { name,item -> FlightPin? in
      guard let item else{return nil}
      let p:CLLocationCoordinate2D
      #if compiler(>=6.2)
      if #available(macOS 26.0, *) {p=item.location.coordinate} else {p=item.placemark.coordinate}
      #else
      p=item.placemark.coordinate
      #endif
      return FlightPin(name,"\(p.latitude),\(p.longitude)")
    }
    return (Int(ceil(eta.expectedTravelTime / 60)),pins)
  }
}

struct WeatherReading: Decodable {
  struct Current: Decodable {
    let temperature_2m: Double
    let weather_code: Int
  }
  let current: Current
  var summary: String {
    let code = current.weather_code
    let name: String
    switch code {
    case 0: name = "Clear"
    case 1...3: name = "Cloud cover"
    case 45, 48: name = "Fog"
    case 51...67, 80...82: name = "Rain or drizzle"
    case 71...77, 85, 86: name = "Snow"
    case 95...99: name = "Thunderstorms"
    default: name = "Conditions unavailable"
    }
    return "\(name) · \(Int(current.temperature_2m.rounded())) °C"
  }
  static func coordinates(_ text: String) -> String? {
    let a = text.split(separator: ",", omittingEmptySubsequences: false)
    guard a.count == 2, let x = Double(a[0].trimmingCharacters(in: .whitespaces)),
      let y = Double(a[1].trimmingCharacters(in: .whitespaces)), (-90...90).contains(x),
      (-180...180).contains(y)
    else { return nil }
    return String(format: "%.1f,%.1f", locale: Locale(identifier: "en_US_POSIX"), x, y)
  }
  static func load(_ pair: String) async throws -> String {
    guard let valid = coordinates(pair) else { throw Engine.failure("Check the coordinates.") }
    let parts = valid.components(separatedBy: ",")
    let path =
      "https://api.open-meteo.com/v1/forecast?latitude=" + parts[0] + "&longitude=" + parts[1]
      + "&current=temperature_2m,weather_code"
    guard let url = URL(string: path) else { throw Engine.failure("Weather unavailable.") }
    let session = URLSession(configuration: .ephemeral)
    defer { session.finishTasksAndInvalidate() }
    let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 10))
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw Engine.failure("Weather unavailable.")
    }
    return try JSONDecoder().decode(Self.self, from: data).summary
  }
}

struct PersonalDigest {
  var morning = "Preparing today’s summary…", evening = "Preparing evening review…",
    focus = "Checking availability…"
  var prep = "Connect Calendar in Briefing to prepare for meetings."
  var alert = [String]()
  var next: Date?
  var nextTopic: String?
  static func focusSlot(_ plan: DayPlan?, at now: Date, workload: Int, interruptions: Int) -> String
  {
    guard let plan else { return "Connect Calendar for conflict-aware focus suggestions." }
    let preferred = interruptions >= 3 ? 25 : workload >= 4 ? 45 : 30
    let earliest = interruptions >= 3 ? now.addingTimeInterval(600) : now
    guard let gap = plan.availability(earliest).gap else {
      return "No uninterrupted 25-minute window left today."
    }
    let duration = min(preferred, Int(gap.duration / 60))
    return
      "\(duration) min from \(gap.start.formatted(date:.omitted,time:.shortened)) · \(workload) items due or needing attention · \(interruptions) recent Jobdeck alerts"
  }
}

@MainActor final class PersonalCenter: ObservableObject {
  @Published var tab = IntelligenceTab.day
  @Published var focusUntil: Date?
  var focusing: Bool { (focusUntil ?? .distantPast) > Date() }
  @Published var digest = PersonalDigest()
  @Published private(set) var sources = [PersonalText]()
  @Published var libraryStatus = ""
  @Published var indexing = false
  @Published var trip: LocalTravel?
  @Published private(set) var alerts = UserDefaults.standard.bool(forKey: "personal.alerts")
  @Published var status = ""
  @Published private(set) var weatherLocation =
    UserDefaults.standard.string(forKey: "personal.weather") ?? ""
  @Published var weather = "Weather off"
  @Published var dismissed = Set<UUID>()
  @Published private(set) var matches = [PersonalText.Hit]()
  @Published private(set) var leads = [PersonalText.Lead]()
  let recorder = RoutineRecorder()
  var currentWeather:String {
    guard dashboard?.controls.allowed(.maps)==true, (0...3900).contains(Date().timeIntervalSince(lastWeather)) else{return "Weather unavailable"}
    return weather
  }
  private var lastWeather = Date.distantPast
  private var started = false
  private var sourceRevision = 0
  private var lastNotice = [String: Date]()
  private var dayKey = Date.distantPast
  private var lastPrep = ""
  private var seen = Set<String>()
  var launching = false
  private var heldMorning: Date?
  func holdMorningSpeech() {
    let hour = Calendar.current.component(.hour, from: Date())
    if (5..<12).contains(hour) { heldMorning = Calendar.current.startOfDay(for: Date()) }
  }
  private var session: Task<Void, Never>?
  private weak var dashboard: Dashboard?
  private var recentNotices = [Date]()
  private var weatherTask: Task<Void, Never>?
  private var clearAt = Date.distantFuture
  func start(_ model: Dashboard) {
    guard !started else { return }
    started = true
    dashboard = model
    recorder.start()
    session = Task { @MainActor [weak self, weak model] in
      try? await Task.sleep(for: .seconds(5))
      while !Task.isCancelled {
        guard let self, let model else { return }
        self.tick(model, now: .now)
        try? await Task.sleep(for: .seconds(20))
      }
    }
  }
  func setAlerts(_ enable: Bool) async {
    let allowed =
      enable
      ? (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]))
        == true : false
    alerts = allowed
    UserDefaults.standard.set(allowed, forKey: "personal.alerts")
    status = enable && !allowed ? "Allow notifications in System Settings." : ""
    if !allowed {
      let center = UNUserNotificationCenter.current()
      let ids = await center.deliveredNotifications().map { $0.request.identifier }.filter {
        $0.hasPrefix("personal.")
      }
      center.removeDeliveredNotifications(withIdentifiers: ids)
    }
    refresh()
  }
  func cancelWeather() {
    weatherTask?.cancel()
    weather = "Lookups disabled in Policies."
    lastWeather = .distantPast
  }
  func allowTravel() -> Bool {
    guard dashboard?.controls.allowed(.maps) == true else { return false }
    dashboard?.controls.note("Route lookup · two locations", "Apple Maps")
    return true
  }
  func configureWeather(_ value: String) {
    weatherTask?.cancel()
    weatherLocation = WeatherReading.coordinates(value) ?? ""
    if weatherLocation.isEmpty {
      UserDefaults.standard.removeObject(forKey: "personal.weather")
    } else {
      UserDefaults.standard.set(weatherLocation, forKey: "personal.weather")
    }
    weather = weatherLocation.isEmpty ? "Weather off" : "Updating weather…"
    lastWeather = .distantPast
    refresh()
  }
  private func notice(_ key: String, _ body: String, now: Date, interval: Double = 14400) {
    guard alerts, now.timeIntervalSince(lastNotice[key] ?? .distantPast) >= interval else { return }
    if dashboard?.flight.deferAlert("Briefing",urgent:key.hasPrefix("commute-"))==true {return}
    lastNotice[key] = now
    recentNotices.append(now)
    let content = UNMutableNotificationContent()
    content.title = "Jobdeck · Intelligence"
    content.body = body
    Task {
      do {
        try await UNUserNotificationCenter.current().add(
          UNNotificationRequest(identifier: "personal." + key, content: content, trigger: nil))
      } catch { status = "Notification unavailable. Check System Settings." }
    }
  }
  func refresh() {
    if let model = dashboard { tick(model, now: .now) }
  }
  func tick(_ model: Dashboard, now: Date) {
    if let focusUntil, focusUntil <= now { self.focusUntil = nil }
    let cal = Calendar.current
    let day = model.day
    let book = model.pulse.book
    let today = cal.startOfDay(for: now)
    lastNotice = lastNotice.filter { now.timeIntervalSince($0.value) < 86400 }
    if today != dayKey {
      dayKey = today
      seen = []
    }
    let hour = cal.component(.hour, from: now)
    if now >= clearAt { clearLibrary() }
    if model.controls.allowed(.maps) && !weatherLocation.isEmpty && now.timeIntervalSince(lastWeather) > 3600 {
      lastWeather = now
      model.controls.note("Weather lookup · configured coordinates", "Open-Meteo")
      let pair = weatherLocation
      weatherTask = Task {
        let result = (try? await WeatherReading.load(pair)) ?? "Weather unavailable"
        guard !Task.isCancelled, pair == weatherLocation else { return }
        weather = result
        refresh()
      }
    }
    let plan = day.plan.flatMap { $0.range.start <= now && now < $0.range.end ? $0 : nil }
    let busy = (plan?.ongoing(now) ?? 0) > 0 || model.flight.call
    recorder.tick(now, meeting: busy)
    let start = recorder.enabled ? min(11, max(5, recorder.pattern.hour ?? 8)) : 8
    let overnight = cal.date(byAdding: .hour, value: -2, to: today) ?? today
    let cutoff = min(now, cal.date(byAdding: .hour, value: start, to: today) ?? today)
    let warnings = book.events.filter { $0.warning && $0.date >= overnight && $0.date <= cutoff }
    let overnightJobs = warnings.filter { $0.group == "Jobs" }.count
    let next = plan?.next(now)
    let pending =
      plan.map { $0.briefing(now) }
      ?? day.status(.calendar)
    let inbox = day.unread.map { "\($0) unread" } ?? day.status(.inbox)
    let due = day.due.map { "\($0) reminders due" } ?? day.status(.reminders)
    let errors = model.active.filter(\.issue).count
    let done = plan.map { String($0.meetings.filter { $0.slot.end <= now }.count) } ?? "—"
    let completed =
      day.completedToday.map { "\($0) reminders completed" } ?? "Completed reminders unavailable"
    let dueNext =
      day.dueTomorrow.map { "\($0) reminders due tomorrow" } ?? "Tomorrow’s reminders unavailable"
    let tomorrow =
      day.tomorrow.map { p in
        "\(p.meetings.count) timed events tomorrow"
          + (p.next(now).map { " · first " + $0.formatted(date: .omitted, time: .shortened) } ?? "")
      } ?? "Tomorrow unavailable"
    let tomorrowJobs = model.active.compactMap { $0.upcoming(after: now) }.filter {
      cal.isDate($0, inSameDayAs: cal.date(byAdding: .day, value: 1, to: today) ?? today)
    }.count
    var d = PersonalDigest()
    d.morning =
      "\(weather). \(pending). \(inbox) · \(due). \(warnings.count) overnight warnings observed, including \(overnightJobs) job issues."
    d.evening =
      "\(done) timed events ended · \(completed). \(due) · \(errors) current job issues. \(tomorrow) · \(dueNext) · \(tomorrowJobs) managed jobs next due tomorrow."
    recentNotices = recentNotices.filter { now.timeIntervalSince($0) < 3600 }
    let interruptions =
      recentNotices.count
      + book.events.filter { $0.warning && now.timeIntervalSince($0.date) < 3600 }.count
    d.focus = PersonalDigest.focusSlot(
      plan, at: now,
      workload: errors + (day.due ?? 0) + leads.filter { !dismissed.contains($0.id) }.count,
      interruptions: interruptions)
    d.next = next
    if let next, let plan {
      let meetings = plan.meetings.filter { $0.slot.start == next }
      let minutes = Int(ceil(next.timeIntervalSince(now) / 60))
      d.nextTopic = day.titles ? meetings.first?.subject : nil
      let duration = Int((meetings.first?.slot.duration ?? 0) / 60)
      d.prep =
        "In \(minutes) min · \(duration) min scheduled · \(meetings.count) starting together. "
        + (minutes <= 5
          ? "Review related items and open Calendar now."
          : "Review the agenda and outstanding commitments.")
      if minutes <= 5 {
        notice(
          "meeting-\(Int(next.timeIntervalSince1970))",
          "Your meeting starts in \(minutes) min. Open Intelligence for preparation.", now: now)
      }
    } else if plan != nil {
      d.prep = "No more timed appointments start today."
    }
    let matchKey = String(sourceRevision) + "|" + (d.nextTopic ?? "")
    if matchKey != lastPrep {
      lastPrep = matchKey
      matches = []
      if let q = d.nextTopic {
        let docs = sources
        Task {
          let result = await Task.detached(priority: .utility) { PersonalText.rank(q, in: docs) }
            .value
          if lastPrep == matchKey { matches = Array(result.prefix(4)) }
        }
      }
    }
    if let trip, trip.fromCalendar, !(plan?.meetings.contains(where:{$0.slot.start == trip.destination}) ?? false) {
      self.trip=nil
      d.alert.append("Meeting changed or unavailable · confirm your route again.")
    }
    if let trip {
      if now > trip.destination {
        self.trip = nil
      } else if trip.leave <= now {
        d.alert.append("Departure time reached. Allow \(trip.travel + trip.buffer) minutes.")
        notice(
          "commute-\(Int(trip.destination.timeIntervalSince1970))",
          "Your planned departure is due.", now: now)
      }
    }
    if let free = model.pulse.reading.free, free < 20e9 {
      d.alert.append("Only \(capacity(free)) free. Check storage before large tasks.")
    }
    if let days = Int(book.freePrediction.split(separator: " ").first ?? ""), days <= 7 {
      d.alert.append(book.freePrediction)
    }
    if !book.failureForecast.isEmpty {
      d.alert.append(
        "\(book.failureForecast.count) repeated job failure patterns in seven days. Review before the next run."
      )
    }
    let r = model.pulse.reading
    d.alert += book.anomalies(r)
    if (plan?.availability(now).overlaps ?? 0) > 0 {
      d.alert.append("Busy appointments overlap. Review your calendar.")
    }
    if recorder.enabled, let h = recorder.pattern.hour, h == hour, errors > 0 {
      d.alert.append("At your usual start time, \(errors) jobs need review.")
    }
    if !focusing && !busy && (5...21).contains(hour) {
      if (start..<12).contains(hour) && !seen.contains("morning") && alerts {
        notice(
          "morning",
          "Your morning briefing is ready. \(warnings.count) overnight warnings observed.", now: now
        )
        seen.insert("morning")
      }
      if hour >= 18 && !seen.contains("evening") && alerts {
        notice("evening", "Your evening review and tomorrow’s schedule are ready.", now: now)
        seen.insert("evening")
      }
      let risks = d.alert.filter { !$0.hasPrefix("Departure") }
      if !risks.isEmpty {
        notice(
          "risk", "Review \(risks.count) schedule or system signals in Intelligence.", now: now)
      }
    }
    if !launching && heldMorning != today && !focusing && !model.care.covered && NSApp.isActive && !busy && !model.pulse.voice.active && !model.reply.talking
      && (start..<12).contains(hour) && UserDefaults.standard.bool(forKey: "personal.spoken")
      && !seen.contains("spoken")
      && UserDefaults.standard.object(forKey: "personal.spokenDay") as? Date != today
    {
      seen.insert("spoken")
      UserDefaults.standard.set(today, forKey: "personal.spokenDay")
      model.reply.say(d.morning + " " + (d.alert.first ?? ""))
    }
    digest = d
  }
  func clearLibrary() {
    sourceRevision += 1
    sources = []
    leads = []
    matches = []
    dismissed = []
    indexing = false
    libraryStatus = "Session cleared."
    clearAt = .distantFuture
  }
  func add(_ items: [PersonalText]) {
    guard !items.isEmpty else {
      libraryStatus = "No usable text selected."
      return
    }
    dashboard?.controls.note("Session library · selected items imported locally")
    sources = Array((items + sources).prefix(150))
    sourceRevision += 1
    let snapshot = sources
    let revision = sourceRevision
    clearAt = Date().addingTimeInterval(8 * 3600)
    libraryStatus =
      "\(sources.count) session items · clears "
      + clearAt.formatted(date: .omitted, time: .shortened)
    Task {
      let rows = await Task.detached(priority: .utility) { PersonalText.leads(snapshot) }.value
      if sourceRevision == revision {
        leads = rows
        refresh()
      }
    }
    refresh()
  }
  func pickFiles() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.message =
      "Read local TXT, Markdown, RTF and PDF text for this session. Select only folders you want indexed."
    guard panel.runModal() == .OK else { return }
    let urls = panel.urls
    let rev = sourceRevision
    indexing = true
    Task {
      let docs = await Task.detached(priority: .utility) { PersonalText.load(urls) }.value
      indexing = false
      if rev == sourceRevision { add(docs) }
    }
  }
  func answer(_ q: String) -> LiveAnswer? {
    if ["morning briefing", "my morning briefing", "overnight issues"].contains(q) {
      return LiveAnswer(digest.morning, "day")
    }
    if ["evening debrief", "evening briefing", "tomorrow s priorities", "what s on tomorrow"]
      .contains(q)
    {
      return LiveAnswer(digest.evening, "day")
    }
    if ["focus plan", "when should i focus", "recommend focus time"].contains(q) {
      return LiveAnswer(digest.focus, "calendar")
    }
    if ["meeting prep", "prepare my meeting", "prepare for my meeting"].contains(q) {
      return LiveAnswer(digest.prep, "calendar")
    }
    if ["commute", "when should i leave"].contains(q) {
      return LiveAnswer(
        trip.map { "Leave by " + $0.leave.formatted(date: .abbreviated, time: .shortened) }
          ?? "Set a trip in Intelligence.", "day")
    }
    if ["personal alerts", "what needs attention"].contains(q) {
      return LiveAnswer(
        digest.alert.isEmpty
          ? "No current predictive alerts." : digest.alert.joined(separator: " "), "day")
    }
    return nil
  }
}
