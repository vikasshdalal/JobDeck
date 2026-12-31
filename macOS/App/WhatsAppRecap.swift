import SwiftUI

enum RecapWindow: String, CaseIterable {
  case today
  case day = "24h"
  case week = "7d"
  case month = "30d"
  var title: String { self == .today ? "Today" : "Last " + rawValue }
}

enum RecapFilter: String, CaseIterable {
  case all = "All chats"
  case assistant = "Assistant sent"
  case review = "Needs review"
  case promises = "Commitments"
}

// Local-only route, before memory, general question parsing or voice handoff.
struct RecapIntent {
  var window = RecapWindow.day
  var filter = RecapFilter.all
  var name = ""
  var speak = false

  static func parse(_ input: String) -> Self? {
    var text = input.lowercased().replacingOccurrences(
      of: #"what['’]?s?\s*app\b"#, with: "whatsapp", options: .regularExpression
    )
    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    .trimmingCharacters(in: CharacterSet(charactersIn: "?.! "))
    guard text.contains("whatsapp"), text.count <= 180 else { return nil }
    var result = Self()
    for (suffix, period) in [
      ("today", RecapWindow.today), ("this week", .week), ("last week", .week),
      ("last 7 days", .week), ("last 30 days", .month), ("last 24 hours", .day),
    ] {
      if text.hasSuffix(" " + suffix) {
        text.removeLast(suffix.count + 1)
        text = text.replacingOccurrences(
          of: #" (?:for|over|in)(?: the)?$"#, with: "", options: .regularExpression)
        result.window = period
        break
      }
    }
    if let separator = text.range(of: " with ") {
      result.name = String(text[separator.upperBound...])
      text = String(text[..<separator.lowerBound])
      guard !result.name.isEmpty else { return nil }
    }
    let assistant =
      text.range(
        of: #"\b(?:assistant|did you) (?:say|send|reply|said|sent|replies|messages)\b"#,
        options: .regularExpression) != nil
    let intent =
      text.range(
        of:
          #"\b(?:summari[sz]e|summary|recap|catch[ -]?(?:me )?up|what (?:happened|conversations happened|did i miss)|what['’]s new)\b"#,
        options: .regularExpression) != nil
    guard assistant || intent,
      text.range(
        of: #"\b(?:quota|pace|limit|usage|schedule|send a message|turn on|turn off)\b"#,
        options: .regularExpression) == nil
    else { return nil }
    if assistant { result.filter = .assistant }
    return result
  }
}

struct RecapReport: Decodable {
  struct Line: Decodable {
    let at: Int
    let role, text: String
    let question, commitment: Bool
  }
  struct Row: Decodable, Identifiable {
    let id, label, digest: String
    let incoming, outgoing, assistant, commitments, pending: Int
    let owner: Bool
    let topics: [String]
    let highlights, replies: [Line]
    var review: Bool { owner || pending > 0 }
    var outcome: String {
      if owner { return "Assistant is waiting for you" }
      if pending > 0 { return "Question or request since the last reply" }
      if highlights.last?.role == "Incoming" {
        return outgoing == 0 ? "Incoming only" : "They followed up"
      }
      return highlights.last?.role == "Outgoing"
        ? "Last message was outgoing" : "Assistant sent the last message"
    }
    func matches(_ filter: RecapFilter, _ name: String) -> Bool {
      let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard key.isEmpty || label.localizedStandardContains(key) else { return false }
      switch filter {
      case .all: return true
      case .assistant: return assistant > 0
      case .review: return review
      case .promises: return commitments > 0
      }
    }
  }
  let start, end: Int
  let rows: [Row]
  static func summary(_ rows: [Row]) -> String {
    guard !rows.isEmpty else {
      return "No matching conversations in the selected WhatsApp history."
    }
    let sent = rows.reduce(0) { $0 + $1.assistant }
    let review = rows.filter(\.review).count
    let plans = rows.filter { $0.commitments > 0 }.count
    return
      "\(rows.count) \(rows.count == 1 ? "chat" : "chats"). \(sent) verified assistant \(sent == 1 ? "message" : "messages"). \(review) for review. \(plans) with possible commitments."
  }
}

private func recapTime(_ time: Int) -> String {
  Date(timeIntervalSince1970: Double(time)).formatted(date: .abbreviated, time: .shortened)
}

struct WhatsAppRecap: View {
  @ObservedObject var hub: Communications
  @ObservedObject var care: CareMonitor
  let reply: VoiceReply
  let slot: Int
  let revision: UUID
  @State private var window = RecapWindow.day
  @State private var filter = RecapFilter.all
  @State private var query = ""
  @State private var report: RecapReport?
  @State private var status = "Reading local history…"
  @State private var generation = UUID()
  @State private var request = UUID()
  @State private var started = false

  private func clear() {
    generation = UUID()
    report = nil
    query = ""
    if reply.owner == revision { reply.stop() }
    status = "Catch-up hidden. Refresh to review this account."
  }
  private func refresh() {
    generation = UUID()
    report = nil
    request = UUID()
    if reply.owner == revision { reply.stop() }
  }
  @MainActor private func load() async {
    guard hub.revision == revision, !Task.isCancelled else { return }
    let intent = hub.recapIntent
    hub.recapIntent = nil
    guard NSApp.isActive, !care.covered else {
      clear()
      return
    }
    if !started {
      started = true
      if let intent {
        window = intent.window
        query = intent.name
        filter = intent.filter
      }
    }
    let key = generation
    status = "Reading local history…"
    do {
      let raw = try await hub.request(slot, "/native/recap?window=" + window.rawValue)
      guard !Task.isCancelled, generation == key, hub.revision == revision,
        hub.slot == slot, hub.pane == .recap, NSApp.isActive, !care.covered
      else { return }
      let data = try JSONDecoder().decode(
        RecapReport.self, from: JSONSerialization.data(withJSONObject: raw))
      report = data
      if intent?.speak == true {
        reply.say(
          RecapReport.summary(data.rows.filter { $0.matches(filter, query) }), owner: revision)
      }
    } catch {
      if !Task.isCancelled && generation == key {
        status = "Couldn’t read this account’s local history. Check Bridge, then refresh."
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Conversation catch-up", systemImage: "text.bubble").font(.title2.weight(.semibold))
        Spacer()
        Picker(
          "Period",
          selection: Binding(
            get: { window },
            set: {
              window = $0
              refresh()
            })
        ) {
          ForEach(RecapWindow.allCases, id: \.self) { Text($0.title).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 340).accessibilityLabel("Period")
        Button("Refresh") { refresh() }.buttonStyle(ControlStyle(tint: ice))
      }
      HStack {
        Picker("Show", selection: $filter) {
          ForEach(RecapFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).accessibilityLabel("Show chats")
        TextField("Find a contact or group", text: $query).textFieldStyle(.roundedBorder).frame(
          width: 220)
        if !query.isEmpty {
          Button("Clear") { query = "" }.buttonStyle(.plain).foregroundStyle(ice)
        }
      }
      if let report, !care.covered {
        let rows = report.rows.filter { $0.matches(filter, query) }
        Text(RecapReport.summary(rows)).font(.headline).foregroundStyle(mintLight)
        Text(
          "\(recapTime(report.start)) – \(recapTime(report.end))  ·  Captured messages only. Outgoing means sender unverified. Check the chat before acting."
        )
        .foregroundStyle(steel).font(.callout)
        if rows.isEmpty {
          ContentUnavailableView(
            "No matching chats", systemImage: "bubble.left.and.bubble.right",
            description: Text(
              "Try a longer period, clear filters or switch numbers. Only chats saved by this account appear here."
            ))
        } else {
          ScrollView {
            LazyVStack(spacing: 12) {
              ForEach(rows) { row in
                RecapCard(row: row) { hub.open(.chats, slot, contact: row.id) }
              }
            }
          }.id(generation)
        }
      } else {
        Text(status).foregroundStyle(steel).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      Label(
        "Private on this Mac  ·  Try “Summarize WhatsApp” in Briefing. Only totals are spoken.",
        systemImage: "lock.shield"
      )
      .font(.callout).foregroundStyle(steel)
    }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity).privacySensitive()
      .task(id: request) { await load() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      ) { _ in clear() }
      .onChange(of: care.covered) { if care.covered { clear() } }
      .onDisappear {
        clear()
        if hub.revision == revision && hub.pane == .recap { hub.open(.overview) }
      }
  }
}

private struct RecapCard: View {
  let row: RecapReport.Row
  let open: () -> Void
  @State private var expanded = false
  @State private var showContext = false
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(verbatim: row.label).font(.title3.bold()).lineLimit(1)
        Text(row.outcome).foregroundStyle(row.review ? gold : ice)
        Spacer()
        Button("Open chat", action: open).buttonStyle(ControlStyle(tint: ice))
      }
      HStack {
        Text("\(row.incoming) in  ·  \(row.outgoing) out  ·  \(row.assistant) assistant")
          .foregroundStyle(steel)
        if !row.topics.isEmpty { Text(row.topics.joined(separator: "  /  ")).foregroundStyle(ice) }
        Spacer()
        if row.commitments > 0 {
          Text("Possible commitments · \(row.commitments)").foregroundStyle(gold)
        }
      }.font(.callout)
      Text(verbatim: row.digest).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
      DisclosureGroup("Key messages and times", isExpanded: $showContext) {
        ForEach(row.highlights.indices, id: \.self) { i in line(row.highlights[i]) }
      }.foregroundStyle(ice)
      if row.assistant > 1 {
        DisclosureGroup(
          "Assistant sends · most recent \(row.replies.count) of \(row.assistant)",
          isExpanded: $expanded
        ) {
          ForEach(row.replies.indices, id: \.self) { i in line(row.replies[i]) }
        }.foregroundStyle(mintLight)
      }
    }.padding(16).panel()
  }
  private func line(_ item: RecapReport.Line) -> some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(item.role).fontWeight(.medium).foregroundStyle(
          item.role.hasPrefix("Assistant") ? mintLight : ice)
        Text(recapTime(item.at)).font(.caption).foregroundStyle(steel)
      }.frame(width: 150, alignment: .leading)
      VStack(alignment: .leading, spacing: 4) {
        if item.commitment || item.question {
          Text(item.commitment ? "POSSIBLE COMMITMENT" : "QUESTION OR REQUEST").micro()
            .foregroundStyle(gold)
        }
        Text(verbatim: item.text).foregroundStyle(.primary).fixedSize(
          horizontal: false, vertical: true)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.padding(8).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
  }
}
