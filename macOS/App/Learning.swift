import SwiftUI

struct LearningReport: Decodable {
  struct Account: Decodable, Identifiable {
    let slot, size, tested, verified, review, failures: Int
    let inputDigest: String?
    let accuracy, baseline, recall: Double?
    let comparison: [Scorecard]
    let influence: [Factor]
    let weights: [Double]
    let cutoff: Double?
    let tuned: Int
    var id: Int { slot }
  }
  let comparison: [Scorecard]
  let actionTests: Int
  let actionTop, actionThree, actionBaseline: Double?
  let routes: [String: [String: Int]]
  let accounts: [Account]
  let actions, positive, negative: Int
  let next: String?
  let ready: Bool
}

@MainActor final class LocalAgent: ObservableObject {
  var workerRunning: Bool { pipe.running }
  // All live and test classifications share one worker. Only identical in-flight
  // requests are joined. No personal prompt is retained in the test cache.
  private var routing = [String: Task<String, Error>]()
  func localRoute(_ text: String) async throws -> String {
    let query = String(text.prefix(420))
    if let pending = routing[query] { return try await pending.value }
    let task = Task {
      struct Output: Decodable { let intent: String }
      let data = try await call("/classify", ["question": query])
      return try JSONDecoder().decode(Output.self, from: data).intent
    }
    routing[query] = task
    defer { routing.removeValue(forKey: query) }
    return try await task.value
  }
  private let pipe = LocalChannel(4)
  private var started = false
  private var epoch = 0
  @Published private(set) var learning = !UserDefaults.standard.bool(forKey: "learningOff")
  @Published var report: LearningReport?
  @Published var last: Date?
  @Published var issue: String?
  @Published var training = false
  @Published var reasoning = false
  @Published var result = ""
  @Published var canRate = false

  private(set) var spokenResult = ""
  private var lastIntent = "unsupported"
  @Published var testing = false
  @Published var test: TopicTest?
  func benchmark(_ center: ControlRoom) async {
    guard !center.comparing && !testing && !reasoning else { return }
    testing = true
    defer { testing = false }
    do {
      let out = try await call("/benchmark", [:])
      test = try JSONDecoder().decode(TopicTest.self, from: out)
    } catch { issue = "Local routing test failed. Check the MLX runtime." }
  }
  func start(_ model: Dashboard) {
    guard !started else { return }
    started = true
    model.communications.controlEvent = { [weak self] kind in self?.record(kind) }
    model.sentinel.event = { [weak self] kind in if kind != "assessment" { self?.record(kind) } }
    // Background observations belong to Pulse, never to the user decision stream.
    model.pulse.event = nil
    Task {
      await update("/status", [:])
      try? await Task.sleep(for: .seconds(6))
      while !Task.isCancelled {
        if learning { await sync(model.communications) }
        try? await Task.sleep(for: .seconds(180))
      }
    }
  }
  func setLearning(_ enabled: Bool) {
    epoch += 1
    learning = enabled
    UserDefaults.standard.set(!enabled, forKey: "learningOff")
  }
  func forget() async {
    setLearning(false)
    clearQuestion()
    last = nil
    await update("/reset", [:])
  }
  func record(_ name: String) {
    guard started && learning else { return }
    let key = epoch
    Task { if learning && key == epoch { await update("/action", ["event": name]) } }
  }
  struct Evaluation: Decodable {
    let answers:[String]
    let ms,memory:Int
  }
  func staffChoice(_ poll:StaffPoll) async throws -> String {
    let data=try await call("/challenges",["instruction":StaffPoll.instruction,"examples":[poll.prompt]])
    let result=try JSONDecoder().decode(Evaluation.self,from:data)
    guard result.answers.count==1 else{throw URLError(.badServerResponse)}
    return result.answers[0]
  }
  func skillAnswers(_ batch:SkillBatch) async throws -> Evaluation {
    let content=try await call("/challenges",["instruction":SkillBatch.instruction,"examples":batch.examples.map(\.question)])
    return try JSONDecoder().decode(Evaluation.self,from:content)
  }
  func compareAnswers() async throws -> ModelTrial {
    let data=try await call("/comparison",[:])
    return try JSONDecoder().decode(ModelTrial.self,from:data)
  }
  func screenAdvice(_ text:String,question:String="") async throws ->String {
    struct Advice:Decodable {let text:String}
    let data=try await call("/screen",["text":String(text.prefix(2400)),"question":String(question.prefix(400))])
    return try JSONDecoder().decode(Advice.self,from:data).text
  }
  private func call(_ path: String, _ data: [String: Any]) async throws -> Data {
    let input = String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
    let value = try await pipe.request(path, body: input)
    return try JSONSerialization.data(withJSONObject: value)
  }
  private func update(_ path: String, _ data: [String: Any]) async {
    do {
      let out = try await call(path, data)
      report = try JSONDecoder().decode(LearningReport.self, from: out)
    } catch {
      issue = "Local worker unavailable. Check the MLX installation and folder permissions."
    }
  }
  func sync(_ hub: Communications) async {
    guard learning && !training else { return }
    training = true
    defer { training = false }
    let key = epoch
    issue = nil
    for i in 1...2 {
      do {
        guard learning, key == epoch else { return }
        let digest = report?.accounts.first { $0.slot == i }?.inputDigest
        var path = "/api/patterns?version=2"
        if let digest, digest.count == 64, digest.allSatisfy(\.isHexDigit) {
          path += "&known=" + digest
        }
        let packet = try await hub.request(i, path) as? [String: Any]
        guard learning, key == epoch else { return }
        if packet?["unchanged"] as? Bool == true, digest != nil { continue }
        guard let samples = packet?["samples"] as? [[Int]] else {
          throw Engine.failure("Missing samples")
        }
        await update("/train", ["slot": i, "samples": samples])
      } catch { issue = "Account \(i) journal unavailable · previous model retained" }
    }
    if issue == nil && key == epoch { last = Date() }
  }
  private var revision = 0
  func clearQuestion() {
    revision += 1
    reasoning = false
    result = ""
    spokenResult = ""
    canRate = false
  }
  func preview(_ answer: LiveAnswer) {
    // A typing pause is not a user decision. No model call, event or feedback.
    clearQuestion()
    result = answer.text
    spokenResult = answer.speech
  }
  func classify(_ text: String, model: Dashboard) async {
    guard !text.isEmpty else { return }
    clearQuestion()
    if let memory = model.controls.recall(text) {
      model.flight.record("Approved memory lookup")
      result = memory
      spokenResult = "Review the memory results on your Mac."
      model.controls.note("Approved memory lookup")
      return
    }
    if let answer = model.liveAnswer(text) {
      model.flight.record("Verified local answer")
      spokenResult = answer.speech
      result = answer.text
      lastIntent = answer.intent
      canRate = learning
      record("question")
      return
    }
    reasoning = true
    let request = revision
    defer { if request == revision { reasoning = false } }
    let key = epoch
    do {
      model.flight.record("Local inference requested")
      let intent = try await localRoute(text)
      model.flight.record("Local inference returned")
      guard !Task.isCancelled, key == epoch, request == revision else { return }
      lastIntent = intent
      let routes = [
        "jobs": "jobs", "running": "running", "paused": "paused", "stopped": "stopped",
        "scheduled": "scheduled",
        "failures": "failed jobs", "upcoming": "upcoming", "security": "sentinel",
        "whatsapp": "quota", "storage": "disk",
        "backup": "backup", "network": "network", "performance": "cpu", "timeline": "timeline",
        "advice": "recommend", "calendar": "calendar", "mail": "unread mail",
        "reminders": "reminders", "day": "my day",
      ]
      let query = intent == "recent" ? "failures recent " + text : routes[intent] ?? text
      let answer = model.liveAnswer(query)
      spokenResult =
        answer?.speech ?? "Try asking about your Mac, appointments, unread mail, jobs or WhatsApp."
      result = answer?.text ?? model.dashboardAnswer(query)
      canRate = learning
      record("question")
    } catch {
      if !Task.isCancelled, key == epoch, request == revision {
        spokenResult =
          "Local inference is unavailable. Try asking about memory, Calendar or unread mail."
        result = model.answer(text)
      }
    }
  }
  func rate(_ helpful: Bool, center:ControlRoom? = nil) {
    guard canRate && learning else { return }
    canRate = false
    let intent = lastIntent
    if !helpful, let center, center.allowed(.adapt),
      let skill=["mail":"Mail","whatsapp":"Quota","jobs":"Jobs","travel":"Travel","unsupported":"Silence"][intent] {
      center.revise{$0.misses.insert(skill)}
    }
    let key = epoch
    Task { if learning && key == epoch { await update("/rate", ["helpful": helpful, "intent": intent]) } }
  }
}

struct LearningView: View {
  @ObservedObject var agent: LocalAgent
  let model: Dashboard
  @State var confirm = false
  var body: some View {
    Panel("Local learning  /  shadow mode") {
      HStack {
        Image(systemName: "brain.head.profile").font(.largeTitle).foregroundStyle(ice)
        VStack(alignment: .leading) {
          Button("Evaluate read-only skills"){model.open(.lab)}
          Text("ChatGPT remains the WhatsApp writer").font(.title3.bold())
          Text(
            agent.report?.ready == true
              ? "Qwen3 4B · local question routing · MLX" : "Checking local runtime…"
          ).foregroundStyle(steel)
        }
        Spacer()
        Toggle("Learn", isOn: Binding(get: { agent.learning }, set: agent.setLearning)).toggleStyle(
          .switch)
      }
      if let error = agent.issue { Text(error).foregroundStyle(gold) }
      Values(items: [
        ("Recorded categories · includes legacy events", "\(agent.report?.actions ?? 0)"),
        ("Rated helpful", "\(agent.report?.positive ?? 0)"),
        ("Rated unhelpful", "\(agent.report?.negative ?? 0)"),
      ])

      Text(
        "Only action categories, timing buckets, recent activity counts and outcomes train the local predictor. No message text, identity, typed question, audio or command is saved by this agent. The Qwen weights stay fixed."
      ).foregroundStyle(steel)
      HStack {
        Button(agent.training ? "Updating…" : "Update now") {
          Task { await agent.sync(model.communications) }
        }.disabled(!agent.learning || agent.training)
        Button("Ask a question") { model.open(.brief) }
        Spacer()
        Text(agent.last.map { "Updated " + $0.formatted() } ?? "Waiting for journal scan").font(
          .caption)
      }.buttonStyle(ControlStyle(tint: ice))
    }
    if let report = agent.report {
      Comparison(report: report)
      RoutingPanel(model: model, report: report)
    }
    Panel("Switching criteria") {
      Text("No automatic takeover").foregroundStyle(gold).bold()
      Text(
        "Outcome accuracy cannot measure wording, privacy or judgment. Test local replies separately and approve a provider change before retiring ChatGPT. This agent has no send or job execution tools."
      )
      Button("Erase learned counts and pause…") { confirm = true }.buttonStyle(
        ControlStyle(tint: danger))
    }.alert("Erase local learning?", isPresented: $confirm) {
      Button("Erase and pause", role: .destructive) { Task { await agent.forget() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Deletes learned counts and feedback only. Re-enabling rebuilds patterns from existing local journals."
      )
    }
  }
}
