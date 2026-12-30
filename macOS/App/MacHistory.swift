import Charts
import SwiftUI
import UniformTypeIdentifiers

struct MacHistory {
  struct Hour: Identifiable {
    let id: Int, cpu: Double, count: Int, days: Int
    var label: String { String(format: "%02d:00", id) }
  }
  let rows: [Sample], previous: [Sample], hours: [Hour], now: Date, days: Int
  let coverage: Int
  static func mean(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }
  init(_ samples: [Sample], now: Date, days: Int) {
    self.now = now
    let n = min(30, max(1, days))
    self.days = n
    let length = Double(n) * 86400
    let begin = now.addingTimeInterval(-length)
    let valid = samples.filter { $0.date > begin.addingTimeInterval(-length) && $0.date <= now }
      .sorted { $0.date < $1.date }
    let current = valid.filter { $0.date > begin }
    rows = current
    previous = valid.filter { $0.date <= begin }
    let buckets = Set(
      current.filter { $0.cpu != nil }.map { Int(now.timeIntervalSince($0.date) / 300) })
    coverage = 100 * buckets.count / (n * 288)
    let cal = Calendar.current
    let groups = Dictionary(
      grouping: current.filter { $0.cpu != nil }, by: { cal.component(.hour, from: $0.date) })
    hours = groups.compactMap { hour, group -> Hour? in
      guard group.count >= 3, let avg = Self.mean(group.compactMap(\.cpu)) else { return nil }
      return Hour(
        id: hour, cpu: avg, count: group.count,
        days: Set(group.map { cal.startOfDay(for: $0.date) }).count)
    }.sorted { $0.cpu == $1.cpu ? $0.id < $1.id : $0.cpu < $1.cpu }
  }
  var peak: Sample? { rows.filter { $0.cpu != nil }.max { ($0.cpu ?? 0) < ($1.cpu ?? 0) } }
  var sustained: Int {
    var start: Date?
    var last: Date?
    var longest = 0
    for r in rows {
      guard (r.cpu ?? 0) >= 80 else {
        start = nil
        last = nil
        continue
      }
      if r.date.timeIntervalSince(last ?? .distantPast) > 420 { start = r.date }
      if let start { longest = max(longest, Int(r.date.timeIntervalSince(start) / 60)) }
      last = r.date
    }
    return longest
  }
  var memory: String {
    let a = rows.compactMap(\.memory)
    let n = min(6, a.count / 2)
    guard n > 0, let b = Self.mean(Array(a.prefix(n))), let e = Self.mean(Array(a.suffix(n))) else {
      return "—"
    }
    return String(format: "%+.1f pts", e - b)
  }
  var storage: String {
    let a = rows.compactMap(\.free)
    guard a.count > 1, let b = a.first, let e = a.last else { return "—" }
    return String(format: "%+.2f GB", (e - b) / 1e9)
  }
  var change: String {
    guard let a = Self.mean(rows.compactMap(\.cpu)), let b = Self.mean(previous.compactMap(\.cpu))
    else { return "No prior comparison" }
    return String(format: "CPU %.1f%% vs %.1f%% previously (%+.1f pts)", a, b, a - b)
  }
  var anomalies: [Sample] {
    rows.filter { ($0.cpu ?? 0) >= 85 || ($0.memory ?? 0) >= 90 || ($0.free ?? .infinity) < 10e9 }
  }
  func suggested(_ gaps: [DateInterval]) -> (DateInterval, Hour)? {
    let cal = Calendar.current
    for h in hours where h.days >= 2 && h.cpu < 50 {
      guard let start = cal.date(bySettingHour: h.id, minute: 0, second: 0, of: now),
        cal.component(.hour, from: start) == h.id
      else { continue }
      let hour = DateInterval(start: start, duration: 3600)
      for gap in gaps {
        if let slot = gap.intersection(with: hour), slot.duration >= 1800 {
          return (DateInterval(start: slot.start, duration: 1800), h)
        }
      }
    }
    return nil
  }
  func csv() -> String {
    let f = ISO8601DateFormatter()
    func number(_ v: Double?) -> String {
      guard let v, v.isFinite else { return "" }
      return String(v)
    }
    return "utc,cpu_percent,memory_percent,free_bytes\n"
      + rows.map {
        [f.string(from: $0.date), number($0.cpu), number($0.memory), number($0.free)].joined(
          separator: ",")
      }.joined(separator: "\n") + "\n"
  }
}

struct MacHistoryView: View {
  @ObservedObject var pulse: Pulse
  @ObservedObject var day: DayCenter
  @State private var days = 7
  @State private var notice = ""
  @State private var limit = 10
  var body: some View {
    let h = MacHistory(pulse.book.history, now: day.now, days: days)
    VStack(alignment: .leading, spacing: 14) {
      Panel("Workload  /  Local samples") {
        HStack {
          Picker("Rolling period", selection: $days) {
            Text("24 hours").tag(1)
            Text("7 days").tag(7)
            Text("14 days").tag(14)
          }.pickerStyle(.segmented).frame(maxWidth: 390)
          Spacer()
          Button("Export CSV…") { export(h) }.disabled(h.rows.isEmpty)
        }
        if !notice.isEmpty { Text(notice).foregroundStyle(ice) }
        Text(
          "CSV contains UTC timestamps, CPU, memory and free bytes. Choose a private destination."
        ).foregroundStyle(steel)
        Values(items: [
          ("CPU peak", pct(h.peak?.cpu)),
          ("Longest ≥80%", h.rows.count < 2 ? "—" : "\(h.sustained) min"),
          ("Memory trend", h.memory), ("Free space", h.storage),
        ])
        if let peak = h.peak {
          Text("Peak at " + peak.date.formatted(date: .abbreviated, time: .shortened))
        }
        Text(
          "\(h.rows.count) samples · \(h.coverage)% of five-minute CPU intervals · \(h.previous.count) prior samples"
        ).foregroundStyle(steel)
        ProgressView(value: Double(h.coverage) / 100).tint(ice)
        Text(h.change).foregroundStyle(ice)
        Text(
          "Consecutive high samples may be up to 7 minutes apart. Memory compares first and last groups of up to six readings. Missing hours can skew averages."
        ).font(.caption).foregroundStyle(steel)
      }
      Panel("Daily load  /  Average CPU by local hour") {
        if let low = h.hours.first, let high = h.hours.last {
          Chart(h.hours) { hour in
            BarMark(x: .value("Hour", hour.id), y: .value("CPU", hour.cpu))
              .foregroundStyle(
                hour.id == low.id ? mintLight : hour.id == high.id ? gold : ice.opacity(0.6))
          }.chartXScale(domain: -1...24).chartYScale(domain: 0...100).frame(height: 140)
          Values(items: [
            ("Quietest", low.label + " · " + pct(low.cpu)),
            ("Busiest", high.label + " · " + pct(high.cpu)),
          ])
        } else {
          Text("Waiting for three samples in the same local hour.")
        }
        Text("Hours with fewer than three CPU readings are excluded.").foregroundStyle(steel)
      }
      Panel("Headroom  /  Heavy work") {
        let r = pulse.reading
        Values(items: [
          ("Idle CPU", pct(r.cpu.map { max(0, 100 - $0) })),
          ("Unused RAM", pct(r.memory.map { max(0, 100 - $0) })),
          ("Free disk", r.free.map(capacity) ?? "—"),
        ])
        #if JOBDECK_SCREENSHOTS
          let work = HorizonDay(now: day.now, plan: day.plan, start: 9, end: 17, tasks: [])
        #else
          let plan = DaySource.calendar.enabled && day.notes[.calendar] == nil ? day.plan : nil
          let work = HorizonDay(
            now: day.now, plan: plan,
            start: UserDefaults.standard.object(forKey: "life.start") as? Int ?? 9,
            end: UserDefaults.standard.object(forKey: "life.end") as? Int ?? 17, tasks: [])
        #endif
        if let (slot, hour) = h.suggested(work.gaps) {
          Text(
            "Try \(LifePlanner.clock(slot.start)) – \(LifePlanner.clock(slot.end)) today. CPU averaged \(pct(hour.cpu)) across \(hour.days) sampled days in that hour."
          ).foregroundStyle(mintLight)
        } else {
          Text(
            work.known
              ? "No 30-minute opening with historical CPU below 50% across two or more days."
              : "Connect Calendar to match free time with quieter hours."
          ).foregroundStyle(steel)
        }
        Text(HorizonLoad(r, trace: pulse.trace).reason)
      }
      Panel("Anomaly timeline  /  Newest first") {
        let events = h.anomalies
        Text("\(events.count) samples with CPU ≥85%, memory ≥90% or disk below 10 GB.")
          .foregroundStyle(steel)
        ForEach(Array(events.reversed().prefix(limit).enumerated()), id: \.offset) { _, r in
          HStack {
            Text(r.date.formatted(date: .abbreviated, time: .shortened))
            Spacer()
            Text("CPU " + pct(r.cpu)).foregroundStyle((r.cpu ?? 0) >= 85 ? gold : steel)
            Text("RAM " + pct(r.memory)).foregroundStyle((r.memory ?? 0) >= 90 ? gold : steel)
            Text((r.free.map(capacity) ?? "—") + " free").foregroundStyle(
              (r.free ?? .infinity) < 10e9 ? gold : steel)
          }.monospacedDigit()
        }
        if events.count > limit { Button("Show more") { limit += 20 } }
      }
    }.buttonStyle(ControlStyle(tint: ice))
  }
  func export(_ h: MacHistory) {
    guard !CareMonitor.isHidden else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    panel.nameFieldStringValue = "Jobdeck-resources.csv"
    guard panel.runModal() == .OK, let url = panel.url, !CareMonitor.isHidden else { return }
    do {
      try h.csv().write(to: url, atomically: true, encoding: .utf8)
      notice = "Exported \(h.rows.count) readings."
    } catch { notice = "Export failed. Choose another destination." }
  }
}
