import Speech
import SwiftUI
import Translation
import UniformTypeIdentifiers

struct TurnReport: Decodable {
  struct Row: Decodable, Identifiable {
    let id, label: String
    let score, minutes, pending, questions, incoming, outgoing, replies: Int
    let commitment: Bool
    let last, typical: Int?
    let token: String
    let recent, prior: Int
    let delayed: Bool
    var needsOwner: Bool? = nil
  }
  let rows: [Row]
  let median: Int?
  let replies: Int
}

enum ReplyCheck {
  static func review(_ original: String, _ reply: String) -> [String] {
    func keywords(_ input: String) -> Set<String> {
      Set(Conversation.words(input).filter { $0.count >= 4 }).subtracting([
        "this", "that", "with", "your", "will", "have", "what", "when", "from", "please", "could",
        "would", "there", "about",
      ])
    }
    let overlap = keywords(original).intersection(keywords(reply))
    let words = reply.filter(\.isLetter)
    let loud =
      reply.contains("!!!")
      || (words.count > 7 && words.uppercased() == words && words.lowercased() != words)
    var rows = [
      overlap.isEmpty
        ? "Relevance · no shared keywords. Check the answer."
        : "Relevance · \(overlap.count) shared keywords. Verify the meaning.",
      loud ? "Tone · possible shouting or emphasis" : "Tone · no excessive emphasis detected",
    ]
    if reply.count > 600 { rows.append("Long reply · consider shortening") }
    if reply.range(
      of: #"(?i)(https?://|\b\d{5,}\b|guarantee|i promise|i will|i['’]ll)"#,
      options: .regularExpression) != nil
    {
      rows.append("Verify links, numbers and any promises.")
    }
    let flags = LinkReview.flags(reply)
    return rows + (flags.isEmpty ? ["Check recipient, facts and privacy."] : flags)
  }
  @MainActor static func history(_ hub: Communications, _ slot: Int, _ contact: String) async throws
    -> [String: Any]
  {
    guard let key = contact.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
      let raw = try await hub.request(slot, "/api/history?contact=" + key) as? [String: Any]
    else { throw Engine.failure("Conversation unavailable.") }
    return raw
  }
  @MainActor static func confirm(hub: Communications, slot: Int, body: String?) async throws -> Bool
  {
    guard let body,
      let args = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
      let key = args["contact_id"] as? String, let id = args["draft_id"] as? Int,
      let rev = args["revision"] as? Int
    else { return false }
    let data = try await history(hub, slot, key)
    guard !CareMonitor.isHidden, let drafts = data["web_drafts"] as? [[String: Any]],
      let draft = drafts.first(where: {
        $0["draft_id"] as? Int == id && $0["revision"] as? Int == rev
      }),
      let original = draft["source_text"] as? String, let text = draft["text"] as? String
    else { return false }
    let alert = NSAlert()
    alert.messageText = "Send this reviewed draft?"
    alert.informativeText =
      review(original, text).joined(separator: "\n")
      + "\n\nHeuristic review only. Check the conversation before sending."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Send reviewed reply")
    return alert.runModal() == .alertSecondButtonReturn
  }
}

struct MessageDesk: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var hub: Communications
  let slot: Int
  @State private var data: TurnReport?
  @State private var reportDate=Date.distantPast
  @State private var status = ""
  @State private var contact = ""
  @State private var selection = ""
  @State private var choices = [String]()
  @State private var draft = ""
  @State private var page = 0
  @State private var loading = false
  @State private var follow: TurnReport.Row?
  @State private var due = Date().addingTimeInterval(3600)
  var body: some View {
    Panel("Conversation desk  /  Local review") {
      Picker("Tool", selection: $page) {
        Text("Attention").tag(0)
        Text("Reply lab").tag(1)
        Text("Voice note").tag(2)
        Text("Availability").tag(3)
        Text("Radar").tag(4)
        Text("Triage").tag(5)
      }.pickerStyle(.segmented).labelsHidden()
      if page < 2 || page >= 4 {
        HStack {
          Button(loading ? "Reading…" : "Analyze 30 days") { Task { await refresh() } }.disabled(
            loading)
          Text(status).foregroundStyle(steel)
        }
        if let data {
          if page == 5 {
            TriageView(model:model,controls:model.controls,day:model.day,report:data,slot:slot,stamp:reportDate)
          } else if page == 4 {
            RadarDesk(model:model, hub:hub, controls:model.controls, slot:slot, report:data)
          } else if page == 0 { attention(data) } else { language(data) }
        }
      } else if page == 2 {
        VoiceNotePane()
      } else {
        AvailabilityAdvice(
          model: model, center: model.personal, day: model.day, hub: hub, slot: slot)
      }
    }.buttonStyle(ControlStyle(tint: ice))
  }
  func refresh() async {
    loading = true
    defer { loading = false }
    data = nil
    follow = nil
    contact = ""
    choices = []
    selection = ""
    draft = ""
    do {
      let raw = try await hub.request(slot, "/api/priorities")
      data = try JSONDecoder().decode(
        TurnReport.self, from: JSONSerialization.data(withJSONObject: raw))
      reportDate=Date()
      status = "Captured turns only · " + Date().formatted(date: .omitted, time: .shortened)
    } catch { status = "History unavailable. Check this account." }
  }
  @ViewBuilder func attention(_ report: TurnReport) -> some View {
    let rows = report.rows.filter { $0.score > 0 }
    Values(items: [
      ("Review", "\(rows.count)"),
      ("Two-way", "\(report.rows.filter{$0.incoming>0 && $0.outgoing>0}.count)"),
      ("Answered turns", "\(report.replies)"),
      ("Median reply", report.median.map { "\($0) min" } ?? "—"),
    ])
    Text(
      "Ranked by wait, question cues and possible commitments. Includes automated replies. Verify before following up."
    ).foregroundStyle(steel)
    if let item = follow {
      Text(
        "Add “WhatsApp follow-up · " + item.label
          + "” to your default Reminders list. It may sync to your other devices.")
      HStack {
        DatePicker("Due", selection: $due, in: Date()...)
        Button("Add reminder") {
          follow = nil
          Task {
            status =
              (try? await VoicePlan.reminder("WhatsApp follow-up · " + item.label, due).approve(
                model)) ?? "Check Reminders access."
          }
        }
        Button("Cancel") { follow = nil }
      }
    }
    ForEach(rows) { row in
      HStack {
        VStack(alignment: .leading) {
          Text(row.label).bold()
          Text(
            "\(row.pending) waiting · \(row.minutes) min · \(row.questions) question cues"
              + (row.commitment ? " · check promise" : "")
          ).foregroundStyle(gold)
          Text("\(row.incoming) in · \(row.outgoing) out · \(row.replies) answered turns")
            .foregroundStyle(steel)
        }
        Spacer()
        Button("Open") {
          hub.open(.chats, slot, contact: row.id)
          model.area = .whatsapp
        }
        Button("Remind…") { follow = row }
      }
    }
  }
  @ViewBuilder func language(_ report: TurnReport) -> some View {
    HStack {
      Picker("Conversation", selection: $contact) {
        Text("Choose…").tag("")
        ForEach(report.rows) { Text($0.label).tag($0.id) }
      }.onChange(of: contact) {
        choices = []
        selection = ""
        draft = ""
      }
      Button("Load incoming text") {
        Task { await incoming(contact) }
      }.disabled(contact.isEmpty || loading)
    }
    if !choices.isEmpty {
      Picker("Message", selection: $selection) {
        Text("Select incoming text…").tag("")
        ForEach(choices.indices, id: \.self) { i in
          Text(String(choices[i].prefix(65))).tag(choices[i])
        }
      }
      if !selection.isEmpty { Text(selection).textSelection(.enabled) }
    }
    TextField("Type or paste a draft to review", text: $draft, axis: .vertical).lineLimit(2...6)
    if !draft.isEmpty { Lines(ReplyCheck.review(selection, draft)) }
    if #available(macOS 15.0, *) {
      TranslationPane(incoming: selection, draft: draft)
    } else {
      Text("Apple Translation requires macOS 15 or newer.")
    }
  }
  func incoming(_ key: String) async {
    loading = true
    defer { loading = false }
    do {
      let history = try await ReplyCheck.history(hub, slot, key)
      guard key == contact else { return }
      let rows = history["messages"] as? [[String: Any]] ?? []
      choices = rows.filter {
        $0["direction"] as? String == "incoming" && $0["kind"] as? String == "text"
      }.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
      status =
        choices.isEmpty
        ? "No incoming text among the latest captured messages." : "Choose a message to review."
    } catch { status = "Cannot read selected history." }
  }
}

struct AvailabilityAdvice: View {
  let model: Dashboard
  @ObservedObject var center: PersonalCenter
  @ObservedObject var day: DayCenter
  let hub: Communications
  let slot: Int
  @AppStorage("life.start") var start = 9
  @AppStorage("life.end") var end = 17
  var advice: String {
    let time = Date()
    if let trip = center.trip, trip.leave <= time.addingTimeInterval(900), trip.destination > time {
      return "Travel window · consider Away through " + trip.destination.formatted()
    }
    if let until = center.focusUntil, until > time {
      return "Focus session · consider Away until " + until.formatted()
    }
    if let window = LifePlanner.window(time,start,end), time < window.start || time >= window.end {
      return "Outside working hours · consider Away until your next start at " + LifePlanner.clock(window.start)
    }
    guard let plan = day.plan else { return "Calendar unavailable · choose availability manually." }
    let now = Date()
    if let until = plan.meetings.filter({ $0.busy && $0.slot.start <= now && now < $0.slot.end }).map(\.slot.end).max() {
      return "Busy now · consider Away until " + LifePlanner.clock(until)
    }
    if let next = plan.next(now), next.timeIntervalSince(now) < 900 {
      return "Meeting soon · prepare an Away window."
    }
    if let gap = plan.availability(now).gap, gap.duration >= 1800 {
      return "Open focus window · consider Away during focused work."
    }
    return "No current meeting detected. Review availability before changing status."
  }
  var body: some View {
    Text(advice).foregroundStyle(ice)
    Text(center.digest.focus)
    Button("Review Away settings") {
      hub.open(.away, slot)
      model.area = .whatsapp
    }
  }
}

@available(macOS 15.0, *)
struct TranslationPane: View {
  let incoming, draft: String
  @State private var target = "en"
  @State private var request: TranslationSession.Configuration?
  @State private var input = ""
  @State private var output = ""
  @State private var ticket = UUID()
  func queue(_ value: String) {
    ticket = UUID()
    input = value
    output = "Translating…"
    var next = TranslationSession.Configuration(
      source: nil, target: Locale.Language(identifier: target))
    if request == next {
      next = request!
      next.invalidate()
    }
    request = next
  }
  func clear() {
    ticket = UUID()
    request = nil
    output = ""
  }
  var body: some View {
    HStack {
      Picker("Translate to", selection: $target) {
        ForEach(
          [
            "en", "fr", "es", "de", "hi", "it", "ja", "ko", "pt", "zh-Hans", "ar", "ru", "nl", "th",
            "vi",
          ], id: \.self
        ) { code in
          Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
        }
      }
      Button("Incoming") { queue(incoming) }.disabled(incoming.isEmpty)
      Button("Draft") { queue(draft) }.disabled(draft.isEmpty)
    }
    Text(
      "Apple Translation · supported language pairs may require a download. Copy the result after review."
    ).foregroundStyle(steel)
    Text(output).textSelection(.enabled)
      .translationTask(request) { session in
        let id = ticket
        do {
          let text = try await session.translate(input).targetText
          if id == ticket && !Task.isCancelled { output = text }
        } catch {
          if id == ticket && !Task.isCancelled {
            output = "Check language downloads, source length and target language."
          }
        }
      }.onChange(of: incoming) { clear() }.onChange(of: draft) { clear() }.onChange(of: target) {
        clear()
      }
  }
}

@MainActor final class NoteReader: ObservableObject {
  @Published var text = ""
  @Published var state = ""
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var ticket = UUID()
  func clear() {
    ticket = UUID()
    task?.cancel()
    task = nil
    recognizer = nil
    text = ""
    state = ""
  }
  static func summary(_ text: String) -> String {
    let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?。\n")).map {
      $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty }
    guard let first = parts.first else { return "" }
    let cues = parts.dropFirst().filter {
      $0.range(
        of: #"(?i)\b(please|need|tomorrow|today|meet|send|call|confirm|remember|due|\d+)\b"#,
        options: .regularExpression) != nil
    }
    return ([first] + Array(cues.isEmpty ? parts.dropFirst().prefix(2) : cues.prefix(2))).map {
      String($0.prefix(160))
    }.joined(separator: " · ")
  }
  func choose(_ locale: String) async {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.audio]
    panel.message = "Choose a saved voice note for on-device transcription."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    clear()
    let id = ticket
    let auth = await withCheckedContinuation { c in
      SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
    }
    guard id == ticket else { return }
    guard auth == .authorized, let engine = SFSpeechRecognizer(locale: Locale(identifier: locale)),
      engine.supportsOnDeviceRecognition
    else {
      state = "Check Speech permission and on-device language support."
      return
    }
    let request = SFSpeechURLRecognitionRequest(url: url)
    request.requiresOnDeviceRecognition = true
    request.addsPunctuation = true
    recognizer = engine
    state = "Transcribing on this Mac…"
    task = engine.recognitionTask(with: request) { [weak self] result, error in
      Task { @MainActor in
        guard let self, self.ticket == id else { return }
        if let result, result.isFinal {
          self.text = result.bestTranscription.formattedString
          self.state = "Extractive summary and transcript"
          self.task = nil
        } else if error != nil {
          self.state = "Unable to transcribe. Check the language and try a shorter M4A or WAV note."
          self.task = nil
        }
      }
    }
  }
}
struct VoiceNotePane: View {
  @StateObject private var reader = NoteReader()
  @State private var locale = "en-US"
  var body: some View {
    HStack {
      Picker("Language", selection: $locale) {
        ForEach(SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted(), id: \.self) {
          Text($0).tag($0)
        }
      }
      Button("Choose audio…") { Task { await reader.choose(locale) } }
      Button("Clear") { reader.clear() }
    }
    Text(reader.state).foregroundStyle(steel)
    if !reader.text.isEmpty {
      Text(NoteReader.summary(reader.text)).foregroundStyle(ice)
      Text(reader.text).textSelection(.enabled)
    }
    Spacer().frame(height: 1).onDisappear { reader.clear() }
  }
}
