import EventKit
import SwiftUI

// Titles are session-only and require the additional meeting context preference.
struct DayPlan {
  struct Meeting {
    let slot: DateInterval
    var busy = true
    var subject: String? = nil
  }
  var meetings: [Meeting]
  var allDay: Int
  var range: DateInterval
  func pending(_ now: Date) -> Int { meetings.filter { $0.slot.start > now }.count }
  func ongoing(_ now: Date) -> Int {
    meetings.filter { $0.slot.start <= now && now < $0.slot.end }.count
  }
  func next(_ now: Date) -> Date? { meetings.map(\.slot.start).filter { $0 > now }.min() }
  func nextLabel(_ now: Date) -> String {
    guard let t = next(now) else { return "No more starts" }
    return t.formatted(date: .omitted, time: .shortened)
      + " · in \(Int(ceil(t.timeIntervalSince(now)/60))) min"
  }
  func availability(_ now: Date) -> (gap: DateInterval?, overlaps: Int) {
    var cursor = now
    var overlaps = 0
    var gap: DateInterval?
    for item in meetings.filter(\.busy).map(\.slot).sorted(by: { $0.start < $1.start })
    where item.end > now {
      if item.start < cursor && cursor > now { overlaps += 1 }
      if gap == nil && item.start.timeIntervalSince(cursor) >= 1500 {
        gap = DateInterval(start: cursor, end: item.start)
      }
      cursor = max(cursor, item.end)
    }
    if gap == nil && range.end.timeIntervalSince(cursor) >= 1500 {
      gap = DateInterval(start: cursor, end: range.end)
    }
    return (gap, overlaps)
  }
  func window(_ now: Date) -> String {
    guard let gap = availability(now).gap else { return "No 25 min gap left today" }
    let start = gap.start == now ? "now" : gap.start.formatted(date: .omitted, time: .shortened)
    let end =
      gap.end == range.end ? "midnight" : gap.end.formatted(date: .omitted, time: .shortened)
    return "Free \(start) to \(end)"
  }
  static func read(_ store: EKEventStore, at now: Date, withSubject: Bool = false) -> DayPlan? {
    guard let range = Calendar.current.dateInterval(of: .day, for: now),
      EKEventStore.authorizationStatus(for: .event) == .fullAccess
    else { return nil }
    let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
    var result = DayPlan(meetings: [], allDay: 0, range: range)
    for e in store.events(matching: predicate) where e.status != .canceled {
      guard
        e.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined })
          != true,
        let start = e.startDate, let end = e.endDate, start < range.end, end > range.start,
        end >= start
      else { continue }
      if e.isAllDay {
        result.allDay += 1
        continue
      }
      let interval = DateInterval(start: max(start, range.start), end: min(end, range.end))
      result.meetings.append(
        Meeting(slot: interval, busy: e.availability != .free, subject: withSubject ? e.title : nil)
      )
    }
    return result
  }
}

enum DaySource: String, CaseIterable {
  case calendar = "Calendar"
  case inbox = "Mail"
  case reminders = "Reminders"
  var key: String { "briefing.read." + rawValue }
  var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
  var app: String {
    switch self {
    case .calendar: return "com.apple.iCal"
    case .inbox: return "com.apple.mail"
    case .reminders: return "com.apple.reminders"
    }
  }
  func launch() {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
      NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
  }
}

// The automatic counter only asks for the unified inbox's unread count.
// Address the running PID so a refresh cannot launch Mail.
enum MailCounter {
  typealias D = NSAppleEventDescriptor
  enum Status: Error { case denied, unavailable }
  static func property(_ code: OSType, of parent: D) throws -> D {
    let record = D.record()
    record.setDescriptor(D(typeCode: typeProperty), forKeyword: UInt32(keyAEDesiredClass))
    record.setDescriptor(D(enumCode: UInt32(formPropertyID)), forKeyword: UInt32(keyAEKeyForm))
    record.setDescriptor(D(typeCode: code), forKeyword: UInt32(keyAEKeyData))
    record.setDescriptor(parent, forKeyword: UInt32(keyAEContainer))
    guard let spec = record.coerce(toDescriptorType: typeObjectSpecifier) else {
      throw Status.unavailable
    }
    return spec
  }
  static func count(_ pid: pid_t, prompt: Bool) throws -> Int {
    let target = D(processIdentifier: pid)
    let auth = AEDeterminePermissionToAutomateTarget(
      target.aeDesc, kAECoreSuite, kAEGetData, prompt)
    if auth == errAEEventNotPermitted || auth == errAEEventWouldRequireUserConsent {
      throw Status.denied
    }
    guard auth == noErr else { throw Status.unavailable }
    let event = D(
      eventClass: kAECoreSuite, eventID: kAEGetData, targetDescriptor: target,
      returnID: Int16(kAutoGenerateReturnID), transactionID: Int32(kAnyTransactionID))
    let inbox = try property(0x696e_6d62, of: D.null())  // inmb
    event.setParam(try property(0x6d62_7563, of: inbox), forKeyword: UInt32(keyDirectObject))  // mbuc
    let reply = try event.sendEvent(options: [.waitForReply], timeout: 6)
    guard (reply.paramDescriptor(forKeyword: UInt32(keyErrorNumber))?.int32Value ?? 0) == 0,
      let number = reply.paramDescriptor(forKeyword: UInt32(keyDirectObject))?.coerce(
        toDescriptorType: typeSInt32),
      number.int32Value >= 0
    else { throw Status.unavailable }
    return Int(number.int32Value)
  }
}

@MainActor final class DayCenter: ObservableObject {
  private(set) var fetched = [DaySource: Date]()
  func fresh(_ source: DaySource, at date: Date = .now) -> Bool {
    guard source.enabled, notes[source] == nil, let time = fetched[source] else { return false }
    return (-5...180).contains(date.timeIntervalSince(time))
  }
  @Published private(set) var plan: DayPlan?
  @Published private(set) var tomorrow: DayPlan?
  @Published private(set) var completedToday: Int?
  @Published private(set) var dueTomorrow: Int?
  @Published private(set) var titles = UserDefaults.standard.bool(forKey: "personal.meetingTitles")
  func setTitles(_ value: Bool) {
    titles = value
    UserDefaults.standard.set(value, forKey: "personal.meetingTitles")
    plan = nil
    refresh()
  }
  @Published private(set) var unread: Int?
  @Published private(set) var due: Int?
  @Published private(set) var notes: [DaySource: String] = [:]
  @Published private(set) var loading: Set<DaySource> = []
  @Published private(set) var now = Date()
  private lazy var events = EKEventStore()
  private lazy var tasks = EKEventStore()
  private var started = false
  private var last = Date.distantPast
  func start() {
    guard !started else { return }
    started = true
    Task { [weak self] in
      while let self {
        self.tick(Date())
        try? await Task.sleep(for: .seconds(15))
        if Task.isCancelled { break }
      }
    }
  }
  func tick(_ date: Date) {
    let changed =
      !Calendar.current.isDate(date, inSameDayAs: now) || !(plan?.range.contains(date) ?? true)
    now = date
    if changed {
      plan = nil
      tomorrow = nil
      completedToday = nil
      dueTomorrow = nil
      due = nil
    }
    if changed || abs(date.timeIntervalSince(last)) >= 60 { refresh() }
  }
  func refresh() {
    now = Date()
    last = now
    for source in DaySource.allCases where source.enabled { load(source) }
  }
  func status(_ s: DaySource) -> String {
    notes[s] ?? (loading.contains(s) ? "Updating…" : "Connect " + s.rawValue)
  }
  func clear(_ s: DaySource) {
    fetched[s] = nil
    switch s {
    case .calendar:
      plan = nil
      tomorrow = nil
      titles = false
      UserDefaults.standard.removeObject(forKey: "personal.meetingTitles")
    case .reminders:
      due = nil
      completedToday = nil
      dueTomorrow = nil
    case .inbox: unread = nil
    }
  }
  func disconnect(_ s: DaySource) {
    guard !loading.contains(s) else { return }
    UserDefaults.standard.removeObject(forKey: s.key)
    notes[s] = nil
    clear(s)
  }
  func load(_ s: DaySource, connect: Bool = false) {
    guard connect || s.enabled, loading.insert(s).inserted else { return }
    notes[s] = nil
    Task {
      defer { loading.remove(s) }
      do {
        switch s {
        case .calendar:
          if connect && EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            _ = try await events.requestFullAccessToEvents()
          }
          guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw MailCounter.Status.denied
          }
          let store = events
          let date = Date()
          let context = titles
          let (value, following) = await Task.detached(priority: .utility) {
            let today = DayPlan.read(store, at: date, withSubject: context)
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: date).flatMap {
              DayPlan.read(store, at: $0)
            }
            return (today, tomorrow)
          }.value
          guard context == titles else {
            last = .distantPast
            return
          }
          tomorrow = following
          guard let value, value.range.contains(Date()) else {
            throw MailCounter.Status.unavailable
          }
          plan = value
        case .inbox:
          guard
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: s.app).first?
              .processIdentifier
          else {
            unread = nil
            notes[s] = "Open Apple Mail"
            return
          }
          unread = try await Task.detached(priority: .utility) {
            try MailCounter.count(pid, prompt: connect)
          }.value
        case .reminders:
          if connect && EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
            _ = try await tasks.requestFullAccessToReminders()
          }
          guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            throw MailCounter.Status.denied
          }
          let end = Calendar.current.dateInterval(of: .day, for: Date())!.end
          let p = tasks.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: end.addingTimeInterval(-0.001), calendars: nil)
          @MainActor func countMatches(_ predicate: NSPredicate) async -> Int? {
            await withCheckedContinuation { continuation in
              tasks.fetchReminders(matching: predicate) { list in
                continuation.resume(returning: list?.count)
              }
            }
          }
          let count = await countMatches(p)
          let finished = tasks.predicateForCompletedReminders(
            withCompletionDateStarting: Calendar.current.startOfDay(for: Date()), ending: Date(),
            calendars: nil)
          completedToday = await countMatches(finished)
          if let limit = Calendar.current.date(byAdding: .day, value: 1, to: end) {
            let later = tasks.predicateForIncompleteReminders(
              withDueDateStarting: end, ending: limit.addingTimeInterval(-0.001), calendars: nil)
            dueTomorrow = await countMatches(later)
          }
          guard let count, Date() < end else { throw MailCounter.Status.unavailable }
          due = count
        }
        fetched[s] = Date()
        if connect { UserDefaults.standard.set(true, forKey: s.key) }
        now = Date()
      } catch MailCounter.Status.denied {
        clear(s)
        notes[s] = "Allow in Settings"
      } catch {
        clear(s)
        notes[s] = "Unavailable"
      }
    }
  }
  private func missing(_ source: DaySource) -> String {
    let note = status(source)
    if note.hasPrefix("Connect ") { return "\(note) in Briefing so I can check that for you." }
    if note == "Updating…" {
      return "I’m still checking \(source.rawValue). Please ask again in a moment."
    }
    if note == "Allow in Settings" {
      return "I need access to \(source.rawValue) in System Settings before I can check."
    }
    if source == .inbox {
      return "I can’t check your inbox right now. Make sure Apple Mail is open."
    }
    return "I can’t reach \(source.rawValue) right now."
  }
  var calendarAnswer: String {
    guard fresh(.calendar), let plan else { return missing(.calendar) }
    return plan.briefing(now)
  }
  var mailAnswer: String {
    guard fresh(.inbox), let unread else { return missing(.inbox) }
    if unread == 0 { return "You’re all caught up in Apple Mail." }
    return "You have \(unread) unread \(unread == 1 ? "message" : "messages") in Apple Mail."
  }
  var reminderAnswer: String {
    guard fresh(.reminders), let due else { return missing(.reminders) }
    if due == 0 { return "You have no reminders due today or overdue." }
    return "You have \(due) \(due == 1 ? "reminder" : "reminders") due today or overdue."
  }
  var freeAnswer: String {
    guard let plan else { return calendarAnswer }
    let availability = plan.availability(now)
    var reply = "I couldn’t find a free 25-minute block before midnight."
    if let gap = availability.gap {
      let from =
        gap.start == now ? "now" : "from " + gap.start.formatted(date: .omitted, time: .shortened)
      let to =
        gap.end == plan.range.end ? "midnight" : gap.end.formatted(date: .omitted, time: .shortened)
      reply = "Your timed calendar is free \(from) until \(to)."
    }
    if availability.overlaps > 0 {
      reply +=
        " I also found \(availability.overlaps) \(availability.overlaps == 1 ? "overlap" : "overlaps") in your schedule."
    }
    return reply
  }
}

extension DayPlan {
  func briefing(_ now: Date) -> String {
    let left = pending(now)
    let current = ongoing(now)
    var details = [String]()
    if current > 0 {
      details.append(
        "\(current) \(current == 1 ? "appointment is" : "appointments are") in progress.")
    }
    if let start = next(now) {
      details.append(
        "You have \(left) more \(left == 1 ? "appointment" : "appointments") today. The next one starts at \(start.formatted(date:.omitted,time:.shortened))."
      )
    } else if meetings.isEmpty {
      details.append("You have no timed appointments today.")
    } else {
      details.append("No more appointments start today.")
    }
    if !meetings.isEmpty {
      details.append(
        "That’s \(meetings.count) timed \(meetings.count == 1 ? "appointment" : "appointments") in total."
      )
    }
    if allDay > 0 {
      details.append("You also have \(allDay) all-day \(allDay == 1 ? "event" : "events").")
    }
    return details.joined(separator: " ")
  }
}

#if JOBDECK_SCREENSHOTS
  extension DayCenter {
    func populateExample(conflict:Bool = false) {
      now = Calendar.current.date(bySettingHour: 10, minute: 20, second: 0, of: Date())!
      let range = Calendar.current.dateInterval(of: .day, for: now)!
      plan = DayPlan(
        meetings: [8, 11, 13, 16].map { h in
          DayPlan.Meeting(
            slot: DateInterval(
              start: range.start.addingTimeInterval(Double(h) * 3600), duration: 1800))
        }, allDay: 1, range: range)
      if conflict {
        let slot = DateInterval(start:now.addingTimeInterval(3*3600), duration:1800)
        plan?.meetings.append(.init(slot:slot,subject:"Planning check-in"))
      }
      unread = 12
      due = 3
    }
  }
#endif
