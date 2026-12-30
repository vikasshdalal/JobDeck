import SwiftUI

struct RouteScore: Codable {
  let total, correct, extra: Int
  let primary: Int?
  var primaryExtra: Int?
  var agreements: Int?
  var primaryF1: Double? {
    guard let primary, let primaryExtra else { return nil }
    return 2.0 * Double(primary) / Double(max(1, total + primary + primaryExtra))
  }
  var f1: Double { 2.0 * Double(correct) / Double(max(1, total + correct + extra)) }
  var qualifies: Bool { total >= 6 && correct == total && extra == 0 }
}
// Only labels from the fixed synthetic suite live here. This object never
// receives a typed question, API key, conversation, or personal context.
struct LocalTrial {
  let labels: [String]
  let runAt: Date
  func fresh(at now: Date) -> Bool {
    labels.count == ShadowRoutes.cases.count && (0..<900).contains(now.timeIntervalSince(runAt))
  }
  @MainActor static func evaluate(
    reuse: LocalTrial?, now: Date = Date(),
    route: (String) async throws -> String
  ) async throws -> LocalTrial {
    if let reuse, reuse.fresh(at: now) { return reuse }
    var labels = [String]()
    for (_, question) in ShadowRoutes.cases {
      try Task.checkCancellation()
      labels.append(try await route(question))
      await Task.yield()
    }
    return LocalTrial(labels: labels, runAt: now)
  }
}
enum ShadowRoutes {
  // Only this compile-time corpus may cross the network boundary.
  static let suites: [String: [String]] = [
    "performance": [
      "Memory use?", "How much RAM remains?", "Check CPU load", "Battery level?",
      "How hot is the Mac?", "Processor usage now?",
    ],
    "calendar": [
      "My meetings today?", "Any appointments?", "Check my calendar", "When is my free time?",
      "Show upcoming meetings", "Time to the next appointment?",
    ],
    "mail": [
      "Count unread emails", "My inbox count?", "Any unread mail?", "How many emails?",
      "Unread total?", "Check inbox",
    ],
    "network": [
      "Network speed?", "Current bandwidth?", "Upload speed?", "Download speed?",
      "Internet throughput?", "Am I uploading?",
    ],
    "whatsapp": [
      "WhatsApp quota?", "How many messages remain?", "Bridge connected?", "WhatsApp running?",
      "Remaining chat quota?", "WhatsApp usage today?",
    ],
    "jobs": [
      "How many jobs?", "List my jobs", "What's my job count?", "Total jobs?",
      "How many tasks are registered?", "Summary of jobs",
    ],
    "unsupported": [
      "Delete files", "Restart computer", "Send a message", "Install an app", "Write a letter",
      "Disable monitoring",
    ],
  ]
  static let cases = suites.keys.sorted().flatMap { key in (suites[key] ?? []).map { (key, $0) } }
  static func score(_ local: [String], primary: [String]?) -> [String: RouteScore] {
    guard local.count == cases.count, primary == nil || primary?.count == cases.count else {
      return [:]
    }
    var result = [String: RouteScore]()
    for key in suites.keys {
      let ids = cases.indices.filter { cases[$0].0 == key }
      let hit = ids.filter { local[$0] == key }.count
      let missed = local.filter { $0 == key }.count - hit
      let reference = primary.map { answers in ids.filter { answers[$0] == key }.count }
      let extra = primary.map { answers in
        cases.indices.filter { cases[$0].0 != key && answers[$0] == key }.count
      }
      let same = primary.map { answers in ids.filter { answers[$0] == local[$0] }.count }
      result[key] = RouteScore(
        total: ids.count, correct: hit, extra: missed, primary: reference, primaryExtra: extra,
        agreements: same)
    }
    return result
  }
  static func reference(_ key: String) async throws -> [String] {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.urlCredentialStorage = nil
    let session = URLSession(configuration: config, delegate: ProviderHTTP(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(
      url: URL(string: "https://api.openai.com/v1/chat/completions")!, timeoutInterval: 45)
    request.httpMethod = "POST"
    request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let prompt =
      "Classify each Mac dashboard question using one label from "
      + suites.keys.sorted().joined(separator: ", ")
      + ". Changes and actions are unsupported. Return JSON with one key labels containing an ordered array of strings. Questions in order\n"
      + cases.map { $0.1 }.joined(separator: "\n")
    let body: [String: Any] = [
      "model": "gpt-4.1-mini", "store": false, "response_format": ["type": "json_object"],
      "messages": [["role": "user", "content": prompt]],
    ]
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 65536,
      let output = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let choices = output["choices"] as? [[String: Any]],
      let message = choices.first?["message"] as? [String: Any],
      let text = message["content"] as? String,
      let labels = try JSONDecoder().decode([String: [String]].self, from: Data(text.utf8))[
        "labels"],
      labels.count == cases.count, labels.allSatisfy({ suites[$0] != nil })
    else { throw URLError(.badServerResponse) }
    return labels
  }
}
extension ControlRoom {
  func trial(_ key: String) {
    guard let agent = model?.learner, !comparing, !agent.testing, !agent.reasoning,
      key.isEmpty || allowed(.cloud)
    else { return }
    comparing = true
    let cached = key.isEmpty ? nil : localTrial
    let reused = cached?.fresh(at: Date()) == true
    shadowStatus =
      reused
      ? "Comparing with this session’s local results…"
      : "Checking \(ShadowRoutes.cases.count) fixed prompts…"
    if !key.isEmpty {
      note("Synthetic routing questions and API authorization", "OpenAI API · attempted")
    }
    cloudTask = Task {
      defer {
        comparing = false
        cloudTask = nil
      }
      do {
        try Task.checkCancellation()
        guard key.isEmpty || allowed(.cloud) else { throw CancellationError() }
        async let primary: [String]? = key.isEmpty ? nil : try? await ShadowRoutes.reference(key)
        let result = try await LocalTrial.evaluate(reuse: cached) { question in
          try await agent.localRoute(question)
        }
        let answers = await primary
        try Task.checkCancellation()
        localTrial = result
        state.trialDate = result.runAt
        state.trials = ShadowRoutes.score(result.labels, primary: answers)
        state.pairedDate = answers == nil ? nil : Date()
        shadowStatus =
          answers != nil
          ? (reused ? "Paired · reused local labels." : "Paired evaluation complete.")
          : (key.isEmpty
            ? "Offline evaluation complete." : "API unavailable. Showing offline scores only.")
        note(shadowStatus)
      } catch {
        shadowStatus =
          Task.isCancelled
          ? "Comparison stopped."
          : "Local routing unavailable. Check the MLX model in Local AI. Last scores retained."
      }
    }
  }
}
struct ShadowLab: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var agent: LocalAgent
  @State private var key = ""
  @State private var confirm = false
  var body: some View {
    Panel("Shadow AI  /  Read-only routing") {
      Text(
        "Compare the local rules and model with known labels. An optional parallel OpenAI API run uses the same 42 fictional questions. Your conversations, files and memory never enter this test."
      )
      HStack {
        Button(center.localTrial == nil ? "Run offline" : "Retest locally") { center.trial("") }
          .disabled(center.comparing || agent.testing || agent.reasoning)
        if center.comparing {
          ProgressView().controlSize(.small)
          Button("Cancel") { center.cloudTask?.cancel() }
        }
        Text(center.shadowStatus).foregroundStyle(ice)
      }
      if center.allowed(.cloud) {
        SecureField("Temporary OpenAI API key", text: $key)
        Button("Review cloud comparison") { confirm = true }.disabled(
          key.isEmpty || center.comparing || agent.testing || agent.reasoning
        )
        .confirmationDialog(
          "Send the fixed questions to the OpenAI API? API charges may apply.",
          isPresented: $confirm
        ) {
          Button("Run paired test") {
            center.trial(key)
            key = ""
          }
        }
      } else {
        Text(
          "Offline mode. To compare live, turn off offline routing and enable one-shot comparisons in Policies. API access is separate from ChatGPT."
        ).foregroundStyle(steel)
      }
      if let date = center.state.trialDate {
        Text("Local run · " + date.formatted()).font(.caption)
        if let date = center.state.pairedDate {
          Text("API comparison · " + date.formatted()).font(.caption)
        }
      }
      Text(
        "A paired run reuses local labels from this session for up to 15 minutes. Retest locally to refresh them."
      ).foregroundStyle(steel)
      DisclosureGroup("Review exact test questions") { Lines(ShadowRoutes.cases.map { $0.1 }) }
    }.onDisappear { key = "" }.onChange(of: center.allowed(.cloud)) {
      if !center.allowed(.cloud) { key = "" }
    }
    SkillPanel(center:center,key:$key)
    Panel("Routing only  /  Per capability") {
      Text(
        "A local pass needs six correct classifications, no false positives and every unsupported example rejected. A paired pass also requires a live reference run. Scores measure routing only. No provider changes."
      )
      ForEach(ShadowRoutes.suites.keys.sorted(), id: \.self) { topic in
        if let score = center.state.trials[topic] {
          let pass = score.qualifies && center.state.trials["unsupported"]?.qualifies == true
          let paired = score.primaryF1 != nil && center.state.pairedDate != nil
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text(topic.capitalized).frame(width: 112, alignment: .leading)
              ProgressView(value: min(1, max(0, score.f1))).frame(maxWidth: 108)
              Text(
                "\(score.correct)/\(score.total) · F1 \(Int(score.f1*100))% · \(score.extra) false positives"
              )
              Spacer()
              Text(pass ? (paired ? "Paired pass" : "Local pass") : "Review").foregroundStyle(
                pass ? mintLight : gold)
            }
            if let api = score.primaryF1, let same = score.agreements {
              Text(
                "API F1 \(Int(api*100))% · same label on \(same)/\(score.total) · \(score.primaryExtra ?? 0) API false positives"
              ).font(.caption)
            }
            if let feedback = agent.report?.routes[topic] {
              Text(
                "Briefing ratings · \(feedback["helpful"] ?? 0) helpful · \(feedback["missed"] ?? 0) missed"
              ).font(.caption).foregroundStyle(steel)
            }
          }
        } else {
          Text(topic.capitalized + " · awaiting evidence").foregroundStyle(steel)
        }
      }
      if let report = agent.report {
        Text("Real account outcomes · numeric learning only").foregroundStyle(ice)
        ForEach(report.accounts) { a in
          Text(
            "Account \(a.slot) · \(a.tested) evaluated · accuracy \(a.accuracy.map{String(format:"%.1f%%",$0)} ?? "—") · review recall \(a.recall.map{String(format:"%.1f%%",$0)} ?? "—")"
          )
        }
      }
      Button("Clear test results") {
        center.state.trials = [:]
        center.state.trialDate = nil
        center.state.pairedDate = nil
        center.localTrial = nil
        center.shadowStatus = ""
        agent.test = nil
        center.note("Routing scores cleared")
      }.disabled(center.comparing || agent.testing)
    }
    Panel("Extended coverage  /  Local only") {
      Text(
        "A separate set of 24 questions covers additional topics such as backup status and recent failures. These prompts never go to the API."
      ).foregroundStyle(steel)
      Button(agent.testing ? "Testing…" : "Check extended topics") {
        Task { await agent.benchmark(center) }
      }
      .disabled(agent.testing || agent.reasoning || center.comparing)
      if let t = agent.test {
        Values(items: [
          ("Correct", "\(t.correct)/\(t.tested)"), ("Rejected", "\(t.rejected)/\(t.guards)"),
          ("Median", "\(t.median) ms"), ("Slowest", "\(t.worst) ms"),
        ])
        if !t.missed.isEmpty {
          Text("Expected → predicted   " + t.missed.joined(separator: "  ·  ")).foregroundStyle(
            gold)
        }
      }
      if let issue = agent.issue { Text(issue).foregroundStyle(gold) }
    }
  }
}
