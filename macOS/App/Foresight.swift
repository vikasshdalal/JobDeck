import SwiftUI

struct Advisory: Identifiable {
  let id: String, title: String, detail: String, evidence: String
  let priority: Int
  let destination: NexusPage
}
enum Outlook {
  // Use historical windows rather than just app start times. A long focus
  // block can span the entire forecast and must count only once per day.
  static func nextApp(_ rows: [ActivitySlice], at now: Date) -> (String, Int, Int)? {
    let calendar = Calendar.current
    let windows = (1...28).reversed().compactMap { day -> DateInterval? in
      guard let date = calendar.date(byAdding: .day, value: -day, to: now) else { return nil }
      let start = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 60) * 60 + 900)
      return DateInterval(start: start, duration: 46 * 60)
    }
    var votes = [String: Set<Int>]()
    var days = Set<Int>()
    for row in rows where row.minutes > 0 && row.start < now {
      // Input order does not matter. Look up the last historical window before the slice ends.
      var lo = 0
      var hi = windows.count
      let end = row.end
      while lo < hi {
        let mid = (lo + hi) / 2
        if windows[mid].start < end { lo = mid + 1 } else { hi = mid }
      }
      while lo > 0 && row.start < windows[lo - 1].end {
        lo -= 1
        votes[row.app, default: []].insert(lo)
        days.insert(lo)
      }
    }
    guard
      let best = votes.sorted(by: {
        $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
      }).first, best.value.count >= 3
    else { return nil }
    return (best.key, best.value.count, days.count)
  }
  static func score(_ card: Advisory, votes: [String: Int]) -> Int {
    if card.priority >= 90 { return card.priority }
    return min(89, card.priority + min(4, max(-4, votes[card.id, default: 0])) * 5)
  }
  static func ranked(_ cards: [Advisory], votes: [String: Int]) -> [Advisory] {
    cards.sorted { score($0, votes: votes) > score($1, votes: votes) }
  }
  @MainActor static func schedule(_ m: Dashboard, now: Date, horizon: Date) -> Advisory {
    let starts = m.active.compactMap { $0.upcoming(after: now) }.filter { $0 < horizon }
    let plans = [m.day.plan, m.day.tomorrow].compactMap { $0 }.filter {
      $0.range.start < horizon && $0.range.end > now
    }
    let busy = plans.flatMap(\.meetings).filter {
      $0.busy && $0.slot.start < horizon && $0.slot.end > now
    }
    let clashes = starts.filter { date in
      busy.contains { $0.slot.start <= date && date < $0.slot.end }
    }.count
    let due = plans.compactMap { $0.next(now) }.min().flatMap {
      $0 < horizon ? Int(ceil($0.timeIntervalSince(now) / 60)) : nil
    }
    let detail =
      clashes > 0
      ? "\(clashes) managed starts overlap busy calendar time. Review the timing."
      : due.map { "Meeting in \($0) min. Reserve preparation time." }
        ?? "Review the next hour · \(starts.count) planned jobs."
    let calendar =
      plans.isEmpty
      ? "Calendar unavailable"
      : (plans.contains { $0.range.start <= now } && plans.contains { $0.range.end >= horizon }
        ? "Calendar available" : "Partial calendar coverage")
    return Advisory(
      id: "time", title: "Schedule", detail: detail,
      evidence:
        "\(calendar) · \(starts.count) daily or weekly managed starts · \(busy.count) busy events",
      priority: clashes > 0 ? 84 : (due == nil && busy.isEmpty ? 35 : 72), destination: .personal)
  }
  @MainActor static func security(_ s: SentinelMonitor) -> Advisory {
    let stale = s.stale || s.state.paused
    return Advisory(
      id: "security", title: "Security",
      detail: stale
        ? "Refresh security evidence."
        : "\(s.priorities) priority findings · \(s.pendingReviews) reviews due.",
      evidence: s.state.last.map { "Last assessment · " + $0.formatted() }
        ?? "No assessment available",
      priority: s.priorities > 0 ? 100 : (stale ? 62 : (s.pendingReviews > 0 ? 54 : 30)),
      destination: .shield)
  }
  @MainActor static func communications(_ hub: Communications, now: Date) -> Advisory {
    let age = now.timeIntervalSince(hub.lastCheck)
    let accounts = hub.account.values.filter {
      (0...180).contains(age) && hub.errors[$0.slot] == nil
    }
    let usage = accounts.compactMap(\.today)
    let low = usage.contains { $0.remaining <= 5 }
    let offline = accounts.filter { !$0.connected || !$0.verified }.count
    let detail =
      offline > 0
      ? "Check \(offline) disconnected or unverified accounts."
      : usage.isEmpty
        ? "Refresh the account summaries."
        : low
          ? "Review near-limit accounts before scheduling."
          : "\(usage.reduce(0){$0+$1.remaining}) remaining across reporting accounts."
    return Advisory(
      id: "chat", title: "Communications", detail: detail,
      evidence:
        "\(usage.count) fresh quota summaries · \(accounts.count) reporting accounts · no chat text",
      priority: offline > 0 || low ? 80 : 32, destination: .wa)
  }
  static func machine(_ r: Readout, scheduled: Bool) -> Advisory {
    let trouble = r.pressure || (r.memory ?? 0) > 85 || (r.cpu ?? 0) > 80
    let detail =
      trouble
      ? (scheduled
        ? "Load is high before scheduled work. Review heavy apps."
        : "Review current load and disk headroom.")
      : (r.cpu == nil
        ? "Waiting for a CPU reading." : "Check resource trends before larger builds.")
    return Advisory(
      id: "mac", title: "Mac operations", detail: detail,
      evidence:
        "CPU \(pct(r.cpu)) · memory \(pct(r.memory)) · \(r.thermal) · free \(r.free.map(capacity) ?? "unknown")",
      priority: trouble ? 85 : 28, destination: .analysis)
  }
  @MainActor static func cards(_ m: Dashboard, now: Date = Date()) -> [Advisory] {
    let time = schedule(m, now: now, horizon: now.addingTimeInterval(3600))
    var rows = [
      time, security(m.sentinel), communications(m.communications, now: now),
      machine(m.pulse.reading, scheduled: time.priority >= 72),
    ]
    let adaptive = m.controls.allowed(.adapt)
    if adaptive, let (app, hits, days) = m.personal.recorder.forecast(at: now) {
      rows.append(
        Advisory(
          id: "habit", title: "Next 15–60 minutes",
          detail: "You may need \(app). Prepare the workspace?",
          evidence:
            "\(hits) of \(days) observed days in this time window · \(hits*100/days)% frequency, not certainty",
          priority: 55, destination: .analysis))
    }
    return ranked(rows, votes: adaptive ? m.controls.state.feedback : [:])
  }
  @MainActor static func briefing(_ m: Dashboard) -> LiveAnswer {
    let rows = cards(m)
    let text = rows.prefix(3).map { "\($0.title) · \($0.detail)\n\($0.evidence)" }.joined(
      separator: "\n\n")
    // App names and memory content are screen-only.
    let aloud = rows.filter { $0.id != "habit" }.prefix(2).map(\.detail).joined(separator: " ")
    return LiveAnswer(text, "advice", speak: aloud)
  }
}
struct AdvisorVote: Codable {
  let day: Date, base: Int, value: Int
}
extension Thought {
  static func clean(_ text: String) -> String {
    text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }
  static func key(_ text: String) -> String {
    clean(text).precomposedStringWithCanonicalMapping.lowercased()
  }
  var identity: [String] { [subject, relation, object].map(Self.key) }
  static func unique(_ links: [Thought]) -> [Thought] {
    var seen = Set<[String]>()
    return links.filter { seen.insert($0.identity).inserted }
  }
  static func lookup(_ raw: String) -> String? {
    let q = key(raw)
    for prefix in ["remembered ", "what do you remember about ", "what do you know about "]
    where q.hasPrefix(prefix) {
      return String(q.dropFirst(prefix.count)).trimmingCharacters(
        in: CharacterSet(charactersIn: "?.! "))
    }
    return nil
  }
}
extension ControlRoom {
  @discardableResult func remember(_ item: Thought) -> Bool {
    let fields = [item.subject, item.relation, item.object].map(Thought.clean)
    guard issue.isEmpty, fields.allSatisfy({ (1...100).contains($0.count) }),
      !state.memories.contains(where: { $0.identity == item.identity }),
      state.memories.count < 200
    else { return false }
    state.memories.append(Thought(subject: fields[0], relation: fields[1], object: fields[2]))
    note("Approved memory stored")
    return true
  }
  func recall(_ query: String) -> String? {
    guard let term = Thought.lookup(query) else { return nil }
    let hits = Thought.unique(state.memories).filter { row in
      !term.isEmpty && row.identity.contains { $0.contains(term) }
    }
    return hits.isEmpty
      ? "No matching approved memory."
      : hits.prefix(8).map { "\($0.subject) · \($0.relation) · \($0.object)" }.joined(
        separator: "\n")
  }
  func rate(_ id: String, _ change: Int, now: Date = Date()) {
    guard allowed(.adapt), ["time", "security", "chat", "mac", "habit"].contains(id),
      [-1, 1].contains(change)
    else { return }
    let day = Calendar.current.startOfDay(for: now)
    let old = state.votes?[id]
    if old?.day == day && old?.value == change { return }
    let base = min(
      4, max(-4, old.flatMap { $0.day == day ? $0.base : nil } ?? state.feedback[id, default: 0]))
    var votes = state.votes ?? [:]
    votes[id] = AdvisorVote(day: day, base: base, value: change)
    state.votes = votes
    state.feedback[id] = min(4, max(-4, base + change))
    note("Suggestion feedback · " + id)
  }
}
struct MemoryMap: View {
  let memories: [Thought]
  @Binding var focus: String
  @State private var page = 0
  var body: some View {
    let key = Thought.key(focus)
    let connections = memories.filter {
      Thought.key($0.subject) == key || Thought.key($0.object) == key
    }
    let last = max(0, (connections.count - 1) / 8)
    let current = min(page, last)
    let links = Array(connections.dropFirst(current * 8).prefix(8))
    if last > 0 {
      HStack {
        Button("Previous") { page = max(0, current - 1) }.disabled(current == 0)
        Text("Links · page \(current+1) of \(last+1)")
        Button("Next") { page = min(last, current + 1) }.disabled(current == last)
      }
    }
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let mid = CGPoint(x: w / 2, y: h / 2)
      let points = links.indices.map { index in
        let angle = 2 * Double.pi * Double(index) / Double(max(1, links.count))
        return CGPoint(x: w / 2 + w * 0.35 * cos(angle), y: h / 2 + h * 0.36 * sin(angle))
      }
      ZStack {
        ForEach(links.indices, id: \.self) { i in
          let item = links[i]
          let outgoing = Thought.key(item.subject) == key
          let name = outgoing ? item.object : item.subject
          Path { p in
            p.move(to: mid)
            p.addLine(to: points[i])
          }.stroke(ice.opacity(0.52), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
          Button {
            focus = name
          } label: {
            VStack {
              Text((outgoing ? "→ " : "← ") + item.relation).lineLimit(1).font(.caption)
                .foregroundStyle(steel)
              Text(name).lineLimit(1)
            }
            .padding(8).frame(width: min(145, w * 0.27)).background(deck, in: Capsule()).overlay(
              Capsule().stroke(ice.opacity(0.45)))
          }.buttonStyle(.plain).position(points[i])
        }
        Text(focus).lineLimit(2).frame(maxWidth: 130).padding().background(deck, in: Capsule())
          .overlay(Capsule().stroke(ice)).shadow(color: ice.opacity(0.35), radius: 12).position(mid)
      }
    }.frame(height: 330).onChange(of: focus) { page = 0 }
  }
}
struct Foresight: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var model: Dashboard
  @ObservedObject var agent: LocalAgent
  @State private var subject = ""
  @State private var relation = "works on"
  @State private var object = ""
  @State private var focus = ""
  @State private var memoryStatus = ""
  var body: some View {
    Panel("Next hour  /  Local advisors") {
      Text(
        "Ask Briefing “What should I focus on next?” Each topic takes one vote per day. Changing your vote replaces it. Critical security findings stay first."
      ).foregroundStyle(steel)
      ForEach(Outlook.cards(model)) { row in
        VStack(alignment: .leading, spacing: 5) {
          HStack {
            Text(row.title).foregroundStyle(ice)
            Spacer()
            if center.allowed(.adapt) && row.priority < 90 {
              let vote = center.state.votes?[row.id].flatMap {
                Calendar.current.isDateInToday($0.day) ? $0.value : nil
              }
              Button(vote == 1 ? "✓ Useful" : "Useful") { center.rate(row.id, 1) }.disabled(
                vote == 1)
              Button(vote == -1 ? "✓ Less often" : "Less often") { center.rate(row.id, -1) }
                .disabled(vote == -1)
            }
            Button("Inspect") { model.open(row.destination) }
          }
          Text(row.detail)
          Text(row.evidence).font(.caption).foregroundStyle(steel)
          let score = Outlook.score(
            row, votes: center.allowed(.adapt) ? center.state.feedback : [:])
          Text(
            row.priority >= 90
              ? "Priority protected"
              : "Priority \(score) · base \(row.priority) · adjustment \(score-row.priority)"
          ).font(.caption).foregroundStyle(steel)
        }.padding(12).background(ice.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
      }
    }
    Panel("Personal model  /  Patterns and decisions") {
      let rec = model.personal.recorder
      if rec.enabled && center.allowed(.adapt) {
        Lines(rec.pattern.lines)
        Text(
          "\(rec.pattern.days) observed days · next-app estimates need at least three matching days."
        ).foregroundStyle(steel)
      } else {
        Text(
          "Enable Routine in Intelligence and adaptive suggestions in Policies for activity predictions."
        )
      }
      if agent.learning, let r = agent.report {
        Text(
          "Likely next event · \(r.next ?? "collecting evidence") · \(r.actionTests) transition checks"
        )
        Text("Includes background events. A predicted event is not a command.").foregroundStyle(
          steel)
      }
      Lines(
        center.state.feedback.keys.sorted().map {
          "\($0) · ranking adjustment \(center.state.feedback[$0,default:0]*5)"
        })
      Button("Reset ranking preferences") {
        center.state.feedback = [:]
        center.state.votes = nil
        center.note("Suggestion preferences reset")
      }
    }
    Panel("Approved memory  /  Relationship map") {
      Text(
        "Save a fact, decision or preference as two linked items. Use “remembered Project” in Briefing to look it up privately. No passwords or message text. Stored locally until removed."
      )
      HStack {
        TextField("Person or project", text: $subject)
        TextField("Relationship", text: $relation)
        TextField("Decision, file or event", text: $object)
        Button("Approve and save") {
          let entry = Thought(subject: subject, relation: relation, object: object)
          guard center.remember(entry) else {
            memoryStatus = "That link is already saved or unavailable."
            return
          }
          memoryStatus = "Saved on this Mac."
          focus = Thought.clean(subject)
          subject = ""
          object = ""
        }.disabled(
          [subject, relation, object].contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.count > 100
          } || center.state.memories.count >= 200 || !center.issue.isEmpty)
      }
      Text(memoryStatus).foregroundStyle(ice)
      let links = Thought.unique(center.state.memories)
      if let first = links.first {
        MemoryMap(
          memories: links,
          focus: Binding(get: { focus.isEmpty ? first.subject : focus }, set: { focus = $0 }))
        ForEach(links) { item in
          HStack {
            Button(item.subject) { focus = item.subject }
            Text(item.relation + " · " + item.object)
            Spacer()
            Button("Forget") {
              center.state.memories.removeAll { $0.identity == item.identity }
              memoryStatus = "Link removed."
              focus = ""
              center.note("Memory removed")
            }
          }
        }
      }
    }
  }
}
