import SwiftUI

struct TriagePreferences: Codable {
  var targets = [Int: Int]()
  var pinned = Set<String>()
  var snoozed = [String: Date]()
  static func key(_ slot: Int, _ row: TurnReport.Row) -> String { "\(slot)." + row.token }
}

struct ReplyQueue {
  struct Item: Identifiable {
    let row: TurnReport.Row
    let id: String
    let wait: Int, target: Int
    let priority: Bool
    let until: Date?
    var late: Bool { wait >= target }
    var typical: String {
      guard let typical = row.typical else { return "Need 3 replies" }
      return "Historical median \(typical) min · \(row.replies) answered turns"
    }
  }
  let open: [Item]
  let active: [Item]
  let asleep: [Item]
  init(_ data: TurnReport, slot: Int, prefs: TriagePreferences, stamp: Date, now: Date) {
    let target = max(1, prefs.targets[slot] ?? 60)
    let elapsed = max(0, Int(now.timeIntervalSince(stamp) / 60))
    let rows = data.rows.filter { $0.pending > 0 || $0.needsOwner == true }.map { row -> Item in
      let key = TriagePreferences.key(slot, row)
      let until = row.needsOwner == true ? nil : prefs.snoozed[key].flatMap { $0 > now ? $0 : nil }
      return Item(
        row: row, id: key, wait: row.minutes + elapsed, target: target,
        priority: prefs.pinned.contains(key), until: until)
    }.sorted { a, b in
      if (a.row.needsOwner == true) != (b.row.needsOwner == true) { return a.row.needsOwner == true }
      if a.priority != b.priority { return a.priority }
      if a.late != b.late { return a.late }
      if a.wait != b.wait { return a.wait > b.wait }
      return a.id < b.id
    }
    open = rows
    active = rows.filter { $0.until == nil }
    asleep = rows.filter { $0.until != nil }
  }
  var backlog: Int { open.reduce(0) { $0 + $1.row.pending } }
  var late: Int { active.filter(\.late).count }
  func handoff(shift: Int, perChat: Int) -> String {
    let n = min(active.count, shift / max(1, perChat))
    return
      "\(backlog) messages across \(open.count) waiting chats. \(late) active chats past target, \(active.filter{$0.row.questions>0}.count) with questions, \(asleep.count) snoozed. A \(shift)-minute shift covers up to \(n) active chats at \(perChat) minutes each. \(active.count-n) left for later."
  }
  func filtered(lateOnly: Bool, questions: Bool, sleeping: Bool) -> [Item] {
    (sleeping ? asleep : active).filter {
      (!lateOnly || $0.late) && (!questions || $0.row.questions > 0)
    }
  }
}

struct TriageView: View {
  let model: Dashboard
  @ObservedObject var controls: ControlRoom
  @ObservedObject var day: DayCenter
  let report: TurnReport, slot: Int, stamp: Date
  @State private var batchSize = 5
  @State private var page = 0
  @State private var lateOnly = false
  @State private var questions = false
  @State private var sleeping = false
  @State private var shift = 30
  @State private var perChat = 5
  var prefs: TriagePreferences { controls.state.triage ?? TriagePreferences() }
  func change(_ edit: (inout TriagePreferences) -> Void) {
    var p = prefs
    p.snoozed = p.snoozed.filter { $0.value > day.now }
    edit(&p)
    controls.state.triage = p
    controls.note("Updated local WhatsApp review preferences")
    page = 0
  }
  var body: some View {
    let queue = ReplyQueue(report, slot: slot, prefs: prefs, stamp: stamp, now: day.now)
    let items = queue.filtered(lateOnly: lateOnly, questions: questions, sleeping: sleeping)
    let pages = max(1, (items.count + batchSize - 1) / batchSize)
    let current = min(page, pages - 1)
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Account \(slot)  /  Reply queue").font(.title2.bold())
        Spacer()
        Stepper(
          "Target \(prefs.targets[slot] ?? 60) min",
          value: Binding(
            get: { prefs.targets[slot] ?? 60 }, set: { v in change { $0.targets[slot] = v } }),
          in: 15...1440, step: 15
        ).fixedSize()
      }
      Values(items: [
        ("Needs you", "\(queue.open.filter { $0.row.needsOwner == true }.count)"),
        ("Waiting chats", "\(queue.open.count)"), ("Messages", "\(queue.backlog)"),
        ("Over target", "\(queue.late)"), ("Snoozed", "\(queue.asleep.count)"),
      ])
      Text(
        "Snapshot · " + stamp.formatted(date: .omitted, time: .shortened)
          + " · Waiting times advance until you analyze again. Captured replies include automation."
      ).foregroundStyle(steel)
      if day.now.timeIntervalSince(stamp) > 300 {
        Text("Snapshot over five minutes old. Analyze again before acting.").foregroundStyle(gold)
      }
      HStack {
        Toggle("Overdue", isOn: $lateOnly)
        Toggle("Questions", isOn: $questions)
        Toggle("Snoozed", isOn: $sleeping)
        Spacer()
        Stepper("\(batchSize) per batch", value: $batchSize, in: 1...20).fixedSize()
      }.onChange(of: [lateOnly, questions, sleeping]) { _, _ in page = 0 }.onChange(of: batchSize) {
        _, _ in page = 0
      }
      if items.isEmpty { Text("No matching conversations.").foregroundStyle(steel) }
      ForEach(Array(items.dropFirst(current * batchSize).prefix(batchSize))) { item in
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            if item.row.needsOwner == true { Label("Needs you · missing fact",systemImage:"person.crop.circle.badge.questionmark").foregroundStyle(gold) }
            Text(item.row.label).font(.headline).lineLimit(1)
            Spacer()
            Text("\(item.wait) min · \(item.row.pending) pending · \(item.row.questions) questions")
              .foregroundStyle(item.late ? gold : ice)
          }
          HStack {
            Text(item.typical).foregroundStyle(steel)
            Spacer()
            Button(item.priority ? "Unpin" : "Prioritize") {
              change {
                if item.priority { $0.pinned.remove(item.id) } else { $0.pinned.insert(item.id) }
              }
            }
            if item.row.needsOwner == true { Text("Reply manually in WhatsApp").foregroundStyle(gold) } else if let until = item.until {
              Button("Wake · " + LifePlanner.clock(until)) { change { $0.snoozed[item.id] = nil } }
            } else {
              Menu("Snooze") {
                ForEach([15, 60, 240], id: \.self) { n in
                  Button("\(n) minutes") {
                    change { $0.snoozed[item.id] = Date().addingTimeInterval(Double(n) * 60) }
                  }
                }
              }
            }
            Button("Review") {
              model.communications.open(.chats, slot, contact: item.row.id)
              model.area = .whatsapp
            }
          }
        }.padding(12).background(ice.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
      }
      HStack {
        Button("Previous") { page = current - 1 }.disabled(current == 0)
        Text("Batch \(current+1) of \(pages) · \(items.count) matches")
        Button("Next") { page = current + 1 }.disabled(current + 1 >= pages)
      }
      Divider()
      Text("SHIFT HANDOFF  /  ALL CHATS").micro(12).foregroundStyle(ice)
      HStack {
        Stepper("\(shift) minute shift", value: $shift, in: 5...240, step: 5)
        Stepper("\(perChat) min per chat", value: $perChat, in: 1...30)
      }
      Text(queue.handoff(shift: shift, perChat: perChat)).textSelection(.enabled)
      Text(
        "Snooze hides a contact from the active list, including new messages, until it expires. Reviews and estimates never send or change automation."
      ).foregroundStyle(steel)
      Button("Reset priority and snoozes for this account") {
        change { p in
          let key = "\(slot)."
          p.pinned = p.pinned.filter { !$0.hasPrefix(key) }
          p.snoozed = p.snoozed.filter { !$0.key.hasPrefix(key) }
        }
      }
    }.buttonStyle(ControlStyle(tint: ice))
  }
}
