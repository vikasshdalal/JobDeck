import SwiftUI

struct RouteScore: Codable {
  let total, correct, extra: Int
  let primary: Int?
  var f1: Double { 2.0 * Double(correct) / Double(max(1, total + correct + extra)) }
  var qualifies: Bool { total >= 6 && correct == total && extra == 0 && (primary ?? 0) <= correct }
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
      result[key] = RouteScore(total: ids.count, correct: hit, extra: missed, primary: reference)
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
    guard let agent = model?.learner, !comparing, key.isEmpty || allowed(.cloud) else { return }
    comparing = true
    shadowStatus = "Checking \(ShadowRoutes.cases.count) fixed prompts…"
    if !key.isEmpty {
      note("Synthetic routing questions and API authorization", "OpenAI API · attempted")
    }
    cloudTask = Task {
      defer {
        comparing = false
        cloudTask = nil
      }
      async let primary: [String]? = key.isEmpty ? nil : try? await ShadowRoutes.reference(key)
      do {
        var local = [String]()
        for (_, question) in ShadowRoutes.cases {
          try Task.checkCancellation()
          local.append(try await agent.localRoute(question))
        }
        let answers = await primary
        try Task.checkCancellation()
        state.trials = ShadowRoutes.score(local, primary: answers)
        shadowStatus =
          answers != nil
          ? "Paired evaluation completed."
          : (key.isEmpty
            ? "Offline evaluation completed."
            : "Cloud comparison unavailable. Fell back to offline labels.")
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
        Button("Run offline") { center.trial("") }.disabled(center.comparing)
        if center.comparing {
          ProgressView().controlSize(.small)
          Button("Cancel") { center.cloudTask?.cancel() }
        }
        Text(center.shadowStatus).foregroundStyle(ice)
      }
      if center.allowed(.cloud) {
        SecureField("Temporary OpenAI API key", text: $key)
        Button("Review cloud comparison") { confirm = true }.disabled(
          key.isEmpty || center.comparing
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
      DisclosureGroup("Review exact test questions") { Lines(ShadowRoutes.cases.map { $0.1 }) }
    }.onDisappear { key = "" }
    Panel("Graduation  /  Per capability") {
      Text(
        "Trial candidate requires six correct routes, no false positives and all unsafe requests refused in this suite. These examples cannot establish writing quality or authorize automatic switching."
      )
      ForEach(ShadowRoutes.suites.keys.sorted(), id: \.self) { topic in
        HStack {
          Text(topic.capitalized).frame(width: 112, alignment: .leading)
          if let score = center.state.trials[topic] {
            let pass = score.qualifies && center.state.trials["unsupported"]?.qualifies == true
            ProgressView(value: score.f1).frame(maxWidth: 120)
            Text(
              "Local \(score.correct)/\(score.total) · F1 \(Int(score.f1*100))% · API \(score.primary.map(String.init) ?? "—")"
            )
            Spacer()
            Text(pass ? "Trial candidate" : "Review").foregroundStyle(pass ? mintLight : gold)
          } else {
            Text("Awaiting evidence").foregroundStyle(steel)
          }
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
        center.note("Routing scores cleared")
      }.disabled(center.comparing)
    }
  }
}
