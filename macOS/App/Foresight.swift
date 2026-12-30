import SwiftUI

struct Advisory: Identifiable {
  let id: String, title: String, detail: String, evidence: String
  let priority: Int
  let destination: NexusPage
}
enum Outlook {
  static func nextApp(_ rows: [ActivitySlice], at now: Date) -> (String, Int, Int)? {
    let c = Calendar.current
    let lower = c.component(.hour, from: now) * 60 + c.component(.minute, from: now)
    var votes = [String: Set<Date>]()
    var days = Set<Date>()
    for row in rows
    where row.start < now && !c.isDate(row.start, inSameDayAs: now)
      && now.timeIntervalSince(row.start) < 28 * 86400
    {
      let minute = c.component(.hour, from: row.start) * 60 + c.component(.minute, from: row.start)
      let offset = (minute - lower + 1440) % 1440
      guard (15...60).contains(offset) else { continue }
      let day = c.startOfDay(for: row.start)
      votes[row.app, default: []].insert(day)
      days.insert(day)
    }
    guard
      let best = votes.sorted(by: {
        $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
      }).first, best.value.count >= 3
    else { return nil }
    return (best.key, best.value.count, days.count)
  }
  static func ranked(_ cards: [Advisory], votes: [String: Int]) -> [Advisory] {
    func score(_ card: Advisory) -> Int {
      card.priority >= 90
        ? card.priority : card.priority + max(-20, min(20, votes[card.id, default: 0] * 5))
    }
    return cards.sorted { score($0) > score($1) }
  }
  @MainActor static func cards(_ m: Dashboard) -> [Advisory] {
    let s = m.sentinel
    let p = m.personal
    let r = m.pulse.reading
    var rows = [Advisory]()
    let now = Date()
    let horizon = now.addingTimeInterval(3600)
    let jobs = m.active.compactMap { $0.upcoming(after: now) }.filter { $0 < horizon }.count
    let due = p.digest.next.flatMap {
      $0 >= now && $0 <= horizon ? Int($0.timeIntervalSince(now) / 60) : nil
    }
    rows.append(
      Advisory(
        id: "time", title: "Schedule",
        detail: due.map { "Meeting in \($0) min. Reserve preparation time." }
          ?? "Review the next hour · \(jobs) planned jobs.",
        evidence: "Calendar if connected and managed daily or weekly jobs · \(jobs) due",
        priority: due == nil ? 35 : 72, destination: .personal))
    rows.append(
      Advisory(
        id: "security", title: "Security",
        detail: s.stale || s.state.paused
          ? "Refresh security evidence."
          : "\(s.priorities) priority findings. Review before changes.",
        evidence: s.state.last?.formatted() ?? "No assessment available",
        priority: s.priorities > 0 ? 100 : 30, destination: .shield))
    let usage = m.communications.account.values.compactMap(\.today)
    let low = usage.contains { $0.remaining <= 5 }
    rows.append(
      Advisory(
        id: "chat", title: "Communications",
        detail: usage.isEmpty
          ? "Verify bridge connectivity."
          : (low
            ? "Review near-limit accounts before scheduling."
            : "\(usage.reduce(0){$0+$1.remaining}) remaining across reporting accounts."),
        evidence: "\(usage.count) current account summaries · no chat text",
        priority: low ? 80 : 32, destination: .wa))
    let trouble = r.pressure || (r.memory ?? 0) > 85 || (r.cpu ?? 0) > 80
    rows.append(
      Advisory(
        id: "mac", title: "Mac operations",
        detail: trouble
          ? "Review load before the next workload." : "Check resource trends before larger builds.",
        evidence: "CPU \(pct(r.cpu)) · memory \(pct(r.memory)) · \(r.thermal)",
        priority: trouble ? 85 : 28, destination: .analysis))
    if m.controls.allowed(.adapt), p.recorder.enabled,
      let (app, hits, days) = nextApp(p.recorder.journal.samples, at: now)
    {
      rows.append(
        Advisory(
          id: "habit", title: "Next 15–60 minutes",
          detail: "You may need \(app). Prepare the workspace?",
          evidence:
            "\(hits) of \(days) observed days in this time window · \(hits*100/days)% frequency, not certainty",
          priority: 55, destination: .analysis))
    }
    return ranked(rows, votes: m.controls.allowed(.adapt) ? m.controls.state.feedback : [:])
  }
}
extension ControlRoom {
  func recall(_ query: String) -> String? {
    let prefix = "remembered "
    let value = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard value.hasPrefix(prefix) else { return nil }
    let term = String(value.dropFirst(prefix.count))
    let hits = state.memories.filter {
      $0.subject.localizedCaseInsensitiveContains(term)
        || $0.object.localizedCaseInsensitiveContains(term)
    }
    return hits.isEmpty
      ? "No matching approved memory."
      : hits.prefix(8).map { "\($0.subject) · \($0.relation) · \($0.object)" }.joined(
        separator: "\n")
  }
  func rate(_ id: String, _ change: Int) {
    guard allowed(.adapt) else { return }
    state.feedback[id] = min(4, max(-4, state.feedback[id, default: 0] + change))
    note("Suggestion feedback · " + id)
  }
}
struct MemoryMap: View {
  let memories: [Thought]
  @Binding var focus: String
  var links: [Thought] {
    Array(memories.filter { $0.subject == focus || $0.object == focus }.prefix(8))
  }
  var body: some View {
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
          let name = item.subject == focus ? item.object : item.subject
          Path { p in
            p.move(to: mid)
            p.addLine(to: points[i])
          }.stroke(ice.opacity(0.52), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
          Button {
            focus = name
          } label: {
            VStack {
              Text(item.relation).font(.caption).foregroundStyle(steel)
              Text(name).lineLimit(1)
            }
            .padding(8).frame(width: min(145, w * 0.27)).background(deck, in: Capsule()).overlay(
              Capsule().stroke(ice.opacity(0.45)))
          }.buttonStyle(.plain).position(points[i])
        }
        Text(focus).lineLimit(2).frame(maxWidth: 130).padding().background(deck, in: Capsule())
          .overlay(Capsule().stroke(ice)).shadow(color: ice.opacity(0.35), radius: 12).position(mid)
      }
    }.frame(height: 330)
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
  var body: some View {
    Panel("Next hour  /  Local advisors") {
      Text(
        "Four local rule sets rank schedule, security, communications and Mac advice. Feedback adjusts priorities by up to 20 points. Critical security findings retain priority."
      ).foregroundStyle(steel)
      ForEach(Outlook.cards(model)) { row in
        VStack(alignment: .leading, spacing: 5) {
          HStack {
            Text(row.title).foregroundStyle(ice)
            Spacer()
            if center.allowed(.adapt) {
              Button("Useful") { center.rate(row.id, 1) }
              Button("Less often") { center.rate(row.id, -1) }
            }
            Button("Inspect") { model.open(row.destination) }
          }
          Text(row.detail)
          Text(row.evidence).font(.caption).foregroundStyle(steel)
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
          center.state.memories.append(entry)
          center.note("Approved memory stored")
          focus = subject
          subject = ""
          object = ""
        }.disabled(
          [subject, relation, object].contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.count > 100
          } || center.state.memories.count >= 200 || !center.issue.isEmpty)
      }
      if let first = center.state.memories.first {
        MemoryMap(
          memories: center.state.memories,
          focus: Binding(get: { focus.isEmpty ? first.subject : focus }, set: { focus = $0 }))
        ForEach(center.state.memories) { item in
          HStack {
            Button(item.subject) { focus = item.subject }
            Text(item.relation + " · " + item.object)
            Spacer()
            Button("Forget") {
              center.state.memories.removeAll { $0.id == item.id }
              focus = ""
              center.note("Memory removed")
            }
          }
        }
      }
    }
  }
}
