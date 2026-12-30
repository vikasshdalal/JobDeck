import Foundation

enum NodeKind: String, Codable, CaseIterable {
  case person, project, document, commitment, event, preference, other
}
enum FactScope: String, Codable, CaseIterable {
  case map = "Map only"
  case local = "Map, Briefing & Display"
  case suspended = "Suspended"
}
extension Thought {
  func visible(_ now: Date, recall: Bool = false) -> Bool {
    let scope = access ?? .local
    return (expires ?? .distantFuture) > now && scope != .suspended && (!recall || scope == .local)
  }
  static func trail(_ links: [Thought], from: String, at now: Date) -> [Thought] {
    let available = unique(links.filter { $0.visible(now) })
    let root = key(from)
    let direct = available.filter { $0.identity[0] == root || $0.identity[2] == root }
    let neighbors = Set(direct.flatMap { [$0.identity[0], $0.identity[2]] })
    return available.filter {
      neighbors.contains($0.identity[0]) || neighbors.contains($0.identity[2])
    }
  }
}

struct StaffGoal: Codable, Identifiable {
  enum Period: String, Codable, CaseIterable { case monthly, annual }
  var id = UUID()
  var title: String
  var period: Period
  var due: Date
  var tasks: Set<UUID>
  struct Progress {
    let done, missing, total: Int
    let next: LifeTask?
    var complete: Bool { total > 0 && done == total }
    var label: String {
      "\(done)/\(total) complete" + (missing > 0 ? " · \(missing) links need repair" : "")
    }
  }
  func progress(_ rows: [LifeTask]) -> Progress {
    let found = rows.filter { tasks.contains($0.id) }
    let open = found.filter { $0.completed == nil }
    return Progress(
      done: found.count - open.count, missing: tasks.count - found.count, total: tasks.count,
      next: open.min { $0.due < $1.due })
  }
}
struct DailyIntent: Codable {
  let date: Date
  let planned: Set<UUID>
  func review(_ tasks: [LifeTask], now: Date) -> String {
    let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
    let completed = tasks.filter { row in
      guard let stamp = row.completed else { return false }
      return stamp <= now && Calendar.current.isDate(stamp, inSameDayAs: now)
    }
    guard sameDay else { return "\(completed.count) completed today. No plan saved today." }
    let done = completed.filter { planned.contains($0.id) }.count
    let missing = planned.subtracting(tasks.map(\.id)).count
    return
      "\(done) of \(planned.count) planned tasks completed, \(completed.count-done) other completions, \(missing) unlinked."
  }
}
struct Habit: Codable {
  let action: String, hour: Date
  struct Pattern: Identifiable {
    let page: NexusPage, hour: Int, days: Int
    var id: String { page.rawValue + "@" + String(hour) }
  }
  static func recent(_ history: [Habit], now: Date) -> [Habit] {
    let start =
      Calendar.current.date(byAdding: .day, value: -27, to: Calendar.current.startOfDay(for: now))
      ?? now
    return history.filter { $0.hour >= start && $0.hour <= now }
  }
  static func patterns(_ history: [Habit]) -> [Pattern] {
    let cal = Calendar.current
    let groups = Dictionary(grouping: history) { $0.action }
    return groups.flatMap { action, rows -> [Pattern] in
      guard let page = NexusPage(rawValue: action) else { return [] }
      return Dictionary(grouping: rows) { cal.component(.hour, from: $0.hour) }.compactMap {
        hour, samples in
        let days = Set(samples.map { cal.startOfDay(for: $0.hour) }).count
        return days >= 3 ? Pattern(page: page, hour: hour, days: days) : nil
      }
    }.sorted { $0.days == $1.days ? $0.id < $1.id : $0.days > $1.days }
  }
  static func summary(_ rows: [Habit]) -> String {
    let work = rows.filter { $0.action == "focus" || $0.action == "done" }
    let hours = Dictionary(grouping: work) { Calendar.current.component(.hour, from: $0.hour) }
    let top = hours.keys.sorted { a, b in
      let x = hours[a]!.count
      let y = hours[b]!.count
      return x == y ? a < b : x > y
    }.filter { hours[$0]!.count >= 3 }.prefix(3)
    let accepted = rows.filter { $0.action == "accept" }.count
    let ignored = rows.filter { $0.action == "later" }.count
    let pauses = rows.filter { $0.action == "pause" }.count
    let preference =
      accepted + ignored < 3
      ? "Still learning" : ignored > accepted ? "Fewer prompts" : "Standard prompts"
    return
      (top.isEmpty
      ? "Need three active hours at the same time of day."
      : "Usual work hours · " + top.map { "\($0):00" }.joined(separator: ", "))
      + "  /  \(pauses) focus pause hours  /  \(accepted) accepted · \(ignored) dismissed  /  \(preference)"
  }
}
struct StaffRule: Codable, Identifiable {
  let page: String, hour: Int
  var id: String { page + "@" + String(hour) }
  var handled: Date?
  var accepts = 0
  var dismissals = 0
}
struct ChiefState: Codable {
  var goals = [StaffGoal]()
  var today: DailyIntent?
  var discover = false
  var permitCloud = false
  var history = [Habit]()
  var rules = [StaffRule]()
  var misses = Set<String>()
  func due(_ now: Date) -> StaffRule? {
    let cal = Calendar.current
    let recent = Habit.recent(history, now: now)
    let accepts = recent.filter { $0.action == "accept" }.count
    let dismissals = recent.filter { $0.action == "later" }.count
    let reduce = accepts + dismissals >= 3 && dismissals > accepts
    if rules.contains(where: { row in
      guard let date = row.handled else { return false }
      return (row.hour == cal.component(.hour, from: now) || reduce)
        && cal.isDate(date, inSameDayAs: now) || now.timeIntervalSince(date) < 3600
    }) {
      return nil
    }
    return rules.first { rule in
      rule.hour == cal.component(.hour, from: now) && NexusPage(rawValue: rule.page) != nil
        && !recent.contains(where: { e in
          e.action == rule.page && cal.isDate(e.hour, inSameDayAs: now)
            && cal.component(.hour, from: e.hour) == rule.hour
        })
    }
  }
}
@MainActor extension ControlRoom {
  var staff: ChiefState { state.chief ?? ChiefState() }
  func revise(_ change: (inout ChiefState) -> Void) {
    guard issue.isEmpty else { return }
    var data = staff
    change(&data)
    state.chief = data
    save()
  }
  func expireChief(now: Date = Date()) {
    guard issue.isEmpty else { return }
    if state.memories.contains(where: { ($0.expires ?? .distantFuture) <= now }) {
      state.memories.removeAll { ($0.expires ?? .distantFuture) <= now }
      model?.learner.clearQuestion()
      save()
    }
    guard let data = state.chief else { return }
    let history = Habit.recent(data.history, now: now)
    let expired = data.today.map { !Calendar.current.isDate($0.date, inSameDayAs: now) } ?? false
    if expired || history.count != data.history.count {
      revise {
        $0.history = history
        if expired { $0.today = nil }
      }
    }
  }
  var learningHabits: Bool {
    staff.discover && allowed(.adapt) && model?.learner.learning == true && !CareMonitor.isHidden
  }
  func learnRoutine(_ action: String, now: Date = .now) {
    guard learningHabits, let hour = Calendar.current.dateInterval(of: .hour, for: now)?.start,
      ["focus", "pause", "done", "accept", "later"].contains(action)
        || NexusPage(rawValue: action) != nil,
      !staff.history.contains(where: { $0.action == action && $0.hour == hour })
    else { return }
    revise { $0.history = Array(($0.history + [Habit(action: action, hour: hour)]).suffix(1500)) }
  }
}

struct StaffScenario {
  let minutes: Int, delay: Int, storageGB: Double, watts: Double
  var energy: Double { watts * Double(minutes) / 60000 }
  func remaining(_ bytes: Double?) -> Double? { bytes.map { $0 / 1e9 - storageGB } }
  func projection(_ day: HorizonDay, tasks: [LifeTask], options: PlanSettings, learn: Bool) -> (
    Int, TaskPlan
  )? {
    guard var copy = day.plan, let window = day.window else { return nil }
    let cal = Calendar.current
    let slot = DateInterval(
      start: day.now.addingTimeInterval(60 * Double(delay)), duration: 60 * Double(minutes))
    guard slot.end <= copy.range.end else { return nil }
    copy.meetings.append(.init(slot: slot))
    let projected = HorizonDay(
      now: day.now, plan: copy, start: cal.component(.hour, from: window.start),
      end: cal.component(.hour, from: window.end), tasks: tasks, settings: options, learn: learn)
    guard let free = projected.free, let original = day.free else { return nil }
    return (
      original - free, TaskPlan(tasks: tasks, day: projected, settings: options, learn: learn)
    )
  }
}
