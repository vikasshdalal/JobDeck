import CryptoKit
import SwiftUI

enum Delegation: Int, Codable, CaseIterable {
  case observe, advise, assist, automate, adaptive
  var name: String { ["Observe", "Advise", "Assist", "Automate", "Adaptive"][rawValue] }
  var detail: String {
    [
      "Collect readings. All new routines are suspended.",
      "Show suggestions and simulate workflows. No runs.",
      "Run after individual confirmation only.",
      "Allow scheduled, explicitly approved actions while Jobdeck runs.",
      "Also allow up to 30 minutes of deferral during high load or a meeting.",
    ][rawValue]
  }
}
struct MaintenancePolicy: Codable {
  var level = Delegation.advise
  var weeklyRestore = false
}
struct RoutineRule: Codable, Identifiable {
  var id = UUID()
  var weekday: Int?
  var hour: Int, minute: Int
  var backup = false, cleanup = false, health = false, notify = false, pocket = false
  var last: Date?
  var steps: [String] {
    var items = [String]()
    if backup {
      items.append(
        "Read Time Machine and mirror status · requires access to backup metadata and local logs")
    }
    if cleanup {
      items.append(
        "Read app usage metadata and developer cache sizes · requires read access. No removal.")
    }
    if health { items.append("Record resource trends and job issue counts locally") }
    if notify { items.append("Post a local notification · requires Alerts") }
    if pocket { items.append("Queue a summary notice for the next paired Pocket refresh") }
    return items
  }
  var title: String {
    let day = weekday.map { Calendar.current.weekdaySymbols[$0 - 1] } ?? "Daily"
    return day + String(format: " · %02d:%02d", hour, minute)
  }
  func slot(_ now: Date) -> Date? {
    let c = Calendar.current
    if let weekday, weekday != c.component(.weekday, from: now) { return nil }
    guard let stamp = c.date(bySettingHour: hour, minute: minute, second: 0, of: now),
      now >= stamp, now.timeIntervalSince(stamp) < 3600, (last ?? .distantPast) < stamp
    else { return nil }
    return stamp
  }
  func due(_ now: Date, level: Delegation, pressure: Bool) -> Bool {
    guard level.rawValue >= 3, let time = slot(now) else { return false }
    return level != .adaptive || !pressure || now.timeIntervalSince(time) >= 1800
  }
  static func parse(_ input: String) -> Self? {
    let s = input.lowercased().replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(
      of: "p.m.", with: "pm")
    let words = Set(Conversation.words(s))
    guard !words.isEmpty,
      ![
        "delete", "remove", "erase", "run", "execute", "script", "shell", "restart", "stop", "kill",
        "send", "upload", "disable", "enable", "except", "never", "not", "without", "skip", "don",
        "dont", "format", "shutdown",
      ].contains(where: words.contains)
    else { return nil }
    let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    let chosen = days.indices.filter { words.contains(days[$0]) }
    let daily = words.contains("daily") || s.contains("every day")
    guard chosen.count == 1 && !daily || chosen.isEmpty && daily else { return nil }
    var hour: Int
    var minute = 0
    if let r = s.range(
      of: #"\b(?:at )?[0-9]{1,2}(?::[0-9]{2})?\s*(?:am|pm)?\b"#, options: .regularExpression)
    {
      let value = String(s[r]).trimmingCharacters(in: .whitespaces)
      let nums = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
      guard let h = nums.first else { return nil }
      let pm = value.hasSuffix("pm")
      let ampm = pm || value.hasSuffix("am")
      guard (ampm ? 1...12 : 0...23).contains(h) else { return nil }
      hour = ampm ? h % 12 + (pm ? 12 : 0) : h
      minute = nums.count > 1 ? nums[1] : 0
      guard minute < 60, !s[r.upperBound...].contains(where: \.isNumber) else { return nil }
    } else if words.contains("evening") {
      hour = 18
    } else if words.contains("morning") {
      hour = 8
    } else if words.contains("noon") {
      hour = 12
    } else {
      return nil
    }
    let plan = Self(
      weekday: chosen.first.map { $0 + 1 }, hour: hour, minute: minute,
      backup: s.contains("backup") || s.contains("time machine"),
      cleanup: s.contains("cache") || s.contains("unnecessary files") || s.contains("cleanup")
        || s.contains("unused apps"),
      health: s.contains("health") || s.contains("system report") || s.contains("memory")
        || s.contains("storage"),
      notify: s.contains("notify") || s.contains("alert"),
      pocket: s.contains("iphone") || s.contains("pocket"))
    return plan.backup || plan.cleanup || plan.health ? plan : nil
  }
}

struct RecoveryApproval {
  let id: String
  let digest: String
  var failed: Date?
  static func stamp(_ job: Job) -> String? {
    guard job.managed, job.controllable, job.kind == "launchd", job.scope == "user",
      job.manualRun != true,
      job.enabled, let path = job.path, let data = try? Data(contentsOf: URL(fileURLWithPath: path))
    else { return nil }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  mutating func check(failing: Bool, now: Date) -> Bool {
    if !failing {
      failed = nil
      return false
    }
    guard let failed else {
      self.failed = now
      return false
    }
    return now.timeIntervalSince(failed) >= 120
  }
}

extension CareMonitor {
  var level: Delegation { journal.maintenance.level }
  func changeLevel(_ value: Delegation) {
    journal.maintenance.level = value
    if value.rawValue < 3 { recovery = nil }
    save()
  }
  func simulate(_ rule: RoutineRule) -> String {
    let issues = model?.active.filter(\.issue).count ?? 0
    var text =
      rule.title + "  /  Only the listed steps can run.\n" + rule.steps.joined(separator: "\n")
    text += "\nPreview · \(issues) job issues now. No files opened or actions taken."
    if rule.notify && !journal.alerts { text += "\nEnable alerts before approval." }
    if rule.pocket {
      text += "\nRequires a paired session. Delivery on refresh only, no remote push."
    }
    return text
  }
  func execute(_ rule: RoutineRule, automatic: Bool) async {
    guard let model, model.controls.allowed(.routines), !executing,
      level.rawValue >= (automatic ? 3 : 2)
    else { return }
    if automatic && journal.approvals.contains(where:{FlightStatus.overlapping(rule,$0)}) {
      model.controls.note("Routine held · overlapping schedule and steps")
      incident("Routine","Conflicting automatic checks held for review",true)
      return
    }
    model.flight.record(automatic ? "Approved scheduled checks started":"Manual checks started",group:"Operations")
    executing = true
    defer { executing = false }
    var rows = [String]()
    var failed = false
    if rule.backup {
      let status = try? await Self.records(["task": "backup_status"])
      if status?.isEmpty != false { failed = true }
      rows += Array(status?.prefix(2) ?? ["Backup status unavailable"][...])
    }
    if rule.cleanup {
      let result = try? await Self.records(["task": "cleanup_inventory"])
      if result == nil { failed = true }
      caches = result ?? ["Cache measurements unavailable"]
      rows += caches
    }
    if rule.health {
      rows.append(
        "CPU \(pct(model.pulse.reading.cpu)) · memory \(pct(model.pulse.reading.memory)) · \(model.active.filter(\.issue).count) job issues"
      )
      rows.append(model.pulse.book.freePrediction)
      rows.append(CareMath.pressure(model.pulse.book.history))
    }
    guard model.controls.allowed(.routines), level.rawValue >= (automatic ? 3 : 2),
      !automatic || journal.approvals.contains(where: { $0.id == rule.id })
    else { return }
    if automatic && model.controls.flightSettings.overnight==rule.id {
      let fresh=model.warning==nil && (0...120).contains(Date().timeIntervalSince(model.refreshed ?? .distantPast))
      var config=model.controls.flightSettings
      config.nightReports=Array(([NightReport(date:Date(),incomplete:failed,issues:fresh ? model.active.filter(\.issue).count:nil,pressure:model.pulse.reading.pressure)]+config.nightReports).prefix(14))
      model.controls.state.flight=config
    }
    model.flight.record(failed ? "Checks incomplete":"Checks finished",group:"Operations",warning:failed)
    report = rows.joined(separator: "\n")
    journal.latestReport = report
    journal.lastRoutine = Date()
    if rule.pocket { journal.pocket = Date() }
    retryReport = failed ? rule : nil
    model.controls.note(
      failed
        ? "Routine incomplete · check backup or inventory access"
        : "Operations routine · report prepared")
    incident("Routine", rule.title + " · report prepared")
    if rule.notify { notify("Routine", "Your local maintenance report is ready.") }
  }
  func evaluate(_ model: Dashboard) async {
    guard model.controls.allowed(.routines), level.rawValue >= 3, !executing, !evaluating else {
      return
    }
    evaluating = true
    defer { evaluating = false }
    let now = Date()
    let busy = model.flight.call ||
      model.pulse.reading.pressure || (model.pulse.reading.cpu ?? 0) > 85
      || (model.day.plan?.ongoing(now) ?? 0) > 0
    if var rule = recovery, !model.busy, model.warning == nil, let last = model.refreshed,
      now.timeIntervalSince(last) < 120
    {
      if let job = model.active.first(where: { $0.id == rule.id }),
        RecoveryApproval.stamp(job) == rule.digest
      {
        let retry = rule.check(failing: job.issue && job.status == "loaded", now: now)
        recovery = rule
        if retry {
          recovery = nil
          do {
            try await model.mutate(["operation": "recover", "id": job.id, "digest": rule.digest])
            incident("Recovery", "One approved retry started. Check its next exit status.")
          } catch {
            incident("Recovery", "Retry rejected or failed. Review the job before rearming.", true)
          }
        }
      } else {
        recovery = nil
        incident("Recovery", "Approval revoked · job changed or no longer enabled.", true)
      }
    }
    guard model.controls.allowed(.routines), level.rawValue >= 3 else { return }
    if journal.maintenance.weeklyRestore, journal.sample != nil,
      now.timeIntervalSince(journal.testDate ?? .distantPast) >= 604800, !testing
    {
      await restore()
    }
    guard model.controls.allowed(.routines), level.rawValue >= 3 else { return }
    if let i = journal.approvals.firstIndex(where: { $0.due(now, level: level, pressure: busy) }) {
      journal.approvals[i].last = now
      let rule = journal.approvals[i]
      if save() { await execute(rule, automatic: true) }
    }
  }
}
