import AppKit
import SwiftUI

struct ActivitySlice: Codable, Identifiable {
  let start: Date
  var minutes: Int
  let app: String
  let meeting: Bool
  var id: Date { start }
  var end: Date { start.addingTimeInterval(Double(minutes) * 60) }
}

struct RoutineJournal: Codable {
  var samples = [ActivitySlice]()
  static let calendar = Calendar.autoupdatingCurrent
  enum Period: String, CaseIterable {
    case today = "Today"
    case yesterday = "Yesterday"
    case week = "Last week"
    case month = "Last month"
    case all = "Last 62 days"
    func range(_ now: Date) -> DateInterval {
      let cal = Calendar.current
      let unit: Calendar.Component = self == .week ? .weekOfYear : self == .month ? .month : .day
      let anchor = cal.date(byAdding: unit, value: self == .today ? 0 : -1, to: now) ?? now
      if self != .all, let result = cal.dateInterval(of: unit, for: anchor) { return result }
      return DateInterval(
        start: now.addingTimeInterval(-62 * 86400), end: now.addingTimeInterval(1))
    }
  }
  mutating func prune(_ now: Date) {
    let oldest = now.addingTimeInterval(-62 * 86400)
    samples.removeAll { $0.start < oldest || $0.start > now }
  }
  mutating func observe(_ name: String, meeting: Bool, at now: Date) {
    let date = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60) * 60)
    if let last = samples.last {
      if last.end > date { return }
      if last.end == date && last.app == name && last.meeting == meeting
        && Self.calendar.isDate(last.start, inSameDayAs: date)
      {
        samples[samples.count - 1].minutes += 1
        return
      }
    }
    samples.append(ActivitySlice(start: date, minutes: 1, app: name, meeting: meeting))
  }
  func search(_ query: String, period: Period, now: Date) -> [ActivitySlice] {
    let r = period.range(now)
    return samples.reversed().filter {
      $0.start >= r.start && $0.start < r.end
        && (query.isEmpty || $0.app.localizedCaseInsensitiveContains(query)
          || ($0.meeting && "meeting".contains(query.lowercased())))
    }
  }
  struct Pattern {
    let days: Int
    let hour: Int?
    let lines: [String]
  }
  func pattern() -> Pattern {
    let cal = Self.calendar
    let days = Dictionary(grouping: samples) { cal.startOfDay(for: $0.start) }
    let starts = days.values.compactMap { $0.first }.map { cal.component(.hour, from: $0.start) }
      .sorted()
    let hour = starts.count >= 3 ? starts[starts.count / 2] : nil
    var lines = [String]()
    if let hour {
      lines.append(
        "First active hour · around \(hour):00 across \(days.count) observed days. Prepare the daily briefing then."
      )
    }
    var pair = [String: Int]()
    var usage = [String: Int]()
    var meeting = [Int: Int]()
    var repeats = [String: Set<Date>]()
    for (i, s) in samples.enumerated() {
      usage[s.app, default: 0] += s.minutes
      let h = cal.component(.hour, from: s.start)
      if s.meeting { meeting[h, default: 0] += s.minutes }
      repeats["\(s.app) around \(h):00", default: []].insert(cal.startOfDay(for: s.start))
      if i > 0 {
        let prev = samples[i - 1]
        if prev.app != s.app && s.start.timeIntervalSince(prev.end) < 300 {
          pair[prev.app + " → " + s.app, default: 0] += 1
        }
      }
    }
    if let top = usage.max(by: { $0.value < $1.value }) {
      lines.append("Most active · \(top.key) · about \(top.value) min")
    }
    if let p = pair.max(by: { $0.value < $1.value }), p.value >= 3 {
      lines.append(
        "Frequent switch · \(p.key) · \(p.value) times. Try keeping both in one workspace.")
    }
    if let m = meeting.max(by: { $0.value < $1.value }), m.value >= 15 {
      lines.append(
        "Most observed meeting activity · \(m.key):00. Keep another hour clear for focus.")
    }
    if let task = repeats.max(by: { $0.value.count < $1.value.count }), task.value.count >= 3 {
      lines.append(
        "Recurring activity · \(task.key) · \(task.value.count) days. Consider a recurring review block."
      )
    }
    return Pattern(days: days.count, hour: hour, lines: lines)
  }
}

@MainActor final class RoutineRecorder: ObservableObject {
  private let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/share/mac-job-dashboard/personal/routine.json")
  @Published private(set) var enabled = false
  @Published private(set) var journal = RoutineJournal()
  @Published private(set) var status = ""
  @Published private(set) var pattern = RoutineJournal().pattern()
  private var ready = false, locked = false
  private var last = Date.distantPast
  private var tokens = [NSObjectProtocol]()
  func start() {
    guard !ready else { return }
    ready = true
    enabled = UserDefaults.standard.bool(forKey: "personal.activity")
    if FileManager.default.fileExists(atPath: file.path) {
      do {
        journal = try JSONDecoder().decode(RoutineJournal.self, from: Data(contentsOf: file))
        journal.prune(.now)
        pattern = journal.pattern()
        save()
      } catch {
        enabled = false
        status = "History unreadable. Erase it before resuming."
      }
    }
    let center = NSWorkspace.shared.notificationCenter
    for n in [
      NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      tokens.append(
        center.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
          Task { @MainActor in
            self?.locked =
              n == NSWorkspace.screensDidSleepNotification
              || n == NSWorkspace.sessionDidResignActiveNotification
          }
        })
    }
  }
  func set(_ value: Bool) {
    guard status.isEmpty || !value else { return }
    enabled = value
    UserDefaults.standard.set(value, forKey: "personal.activity")
  }
  func erase() {
    set(false)
    journal = RoutineJournal()
    prediction = nil
    pattern = journal.pattern()
    do {
      if FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.removeItem(at: file)
      }
      status = ""
    } catch { status = "Could not remove the local history file." }
  }
  private func save() {
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      try JSONEncoder().encode(journal).write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    } catch {
      set(false)
      status = "Activity recording paused. Check local storage."
    }
  }
  // Reuse the recorder and invalidate its forecast only when the observed
  // history, time zone or local forecast minute changes.
  private var prediction: (minute:Int,zone:String,result:(String,Int,Int)?)?
  func forecast(at now:Date)->(String,Int,Int)?{
    guard enabled else{return nil}
    let minute=Int(now.timeIntervalSince1970/60),zone=TimeZone.current.identifier
    if let prediction,prediction.minute==minute,prediction.zone==zone{return prediction.result}
    let result=Outlook.nextApp(journal.samples,at:now)
    prediction=(minute,zone,result)
    return result
  }
  func tick(_ now: Date, meeting: Bool) {
    if let first = journal.samples.first, now.timeIntervalSince(first.start) > 62 * 86400 {
      journal.prune(now)
      prediction = nil
      pattern = journal.pattern()
      save()
    }
    guard enabled, !locked, now.timeIntervalSince(last) >= 60,
      [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel].contains(where: {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 100
      }),
      let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular,
      let name = app.localizedName, app.bundleIdentifier != "com.apple.loginwindow"
    else { return }
    last = now
    prediction=nil
    journal.observe(name, meeting: meeting, at: now)
    pattern = journal.pattern()
    save()
  }
}

struct RoutinePane: View {
  @ObservedObject var recorder: RoutineRecorder
  @State private var query = ""
  @State private var period = RoutineJournal.Period.today
  @State private var confirm = false
  var body: some View {
    Panel("Digital twin  /  Local patterns") {
      Toggle(
        "Record active app minutes and meeting overlap",
        isOn: Binding(get: { recorder.enabled }, set: { recorder.set($0) }))
      Text(
        "Opt-in sampling once a minute while active. Only app names, times and meeting overlap are stored for up to 62 days. Pausing keeps existing history."
      ).foregroundStyle(steel)
      if !recorder.status.isEmpty { Text(recorder.status).foregroundStyle(gold) }
      if recorder.pattern.lines.isEmpty {
        Text("No samples yet. Start recording to build a routine.")
      } else {
        Lines(recorder.pattern.lines)
      }
      HStack {
        Text("\(recorder.pattern.days) observed days · three required to adjust morning timing.")
          .foregroundStyle(steel)
        Spacer()
        Button("Erase history") { confirm = true }.confirmationDialog(
          "Erase this activity history and stop recording?", isPresented: $confirm
        ) {
          Button("Erase and stop", role: .destructive) { recorder.erase() }
        }
      }
    }
    Panel("Personal timeline") {
      Picker("Period", selection: $period) {
        ForEach(RoutineJournal.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      TextField("Search an application or meeting", text: $query)
      let items = recorder.journal.search(query, period: period, now: .now)
      Text("\(items.count) sessions · \(items.reduce(0){$0+$1.minutes}) sampled minutes")
        .foregroundStyle(ice)
      LazyVStack(spacing: 10) {
        ForEach(items.prefix(200)) { item in
          HStack {
            Text(item.start.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(steel)
            Text(item.app).bold()
            if item.meeting { Image(systemName: "calendar").help("Calendar overlap") }
            Spacer()
            Text("~\(item.minutes) min").monospacedDigit()
          }
        }
      }
      if items.count > 200 { Text("Showing the 200 latest matches. Narrow your search.") }
    }
  }
}
