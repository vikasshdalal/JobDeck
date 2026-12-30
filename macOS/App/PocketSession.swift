import CryptoKit
import Network
import SwiftUI

@MainActor final class PocketSession: ObservableObject {
  enum Target {
    case job(String, String)
    case routine(UUID, String, [String])
  }
  struct Grant: Identifiable {
    let id = UUID()
    let target: Target
    var ticket: PocketTicket
  }
  @Published var clientBuild: Int?
  @Published var reviewBaseline: [String:Int]?
  static func changes(since before:[String:Int], current:[String:Int]) -> [String] {
    Set(before.keys).union(current.keys).sorted().compactMap { label in
      guard before[label] != current[label] else {return nil}
      return label + " · " + (before[label].map(String.init) ?? "—") + " → " + (current[label].map(String.init) ?? "—")
    }
  }
  @Published var diagnostics = false
  @Published var morning = false { didSet { if !morning { clear() } } }
  @Published var outgoing: PocketFile?
  @Published var incoming: PocketFile?
  @Published var receiveID: UUID?
  @Published var beacon: UUID?
  let nearby = NearbyMonitor()
  var fileExpiry = Date.distantPast
  var lastDiagnosis = Date.distantPast
  func discardFiles() {
    incoming = nil
    outgoing = nil
    receiveID = nil
    fileExpiry = .distantPast
  }
  func receive(_ file: PocketFile, model: Dashboard) -> Bool {
    guard !CareMonitor.isHidden, model.controls.allowed(.handoffFiles), file.valid,
      file.id == receiveID, fileExpiry > Date(), incoming == nil
    else { return false }
    receiveID = nil
    incoming = file
    model.controls.note("Received one file for review", "Paired Pocket")
    return true
  }
  func brief(_ model: Dashboard) -> String {
    let report = model.horizon(at:.now)
    let meetings = report.counts.meetings.map(String.init) ?? "—"
    let tasks =
      model.controls.state.deadlines?.filter {
        $0.completed == nil
          && $0.due < (Calendar.current.dateInterval(of: .day, for: .now)?.end ?? Date())
      }.count ?? 0
    return
      "\(meetings) appointments left · \(report.counts.due.map(String.init) ?? "—") reminders due · \(report.counts.unread.map(String.init) ?? "—") unread · \(tasks) deadlines due or overdue · " + model.makePlan(report).brief
  }
  @Published var taskID: UUID?
  @Published var returnRequested=false
  func shareTask(_ id:UUID, model:Dashboard, now:Date = .now) {
    update(now:now)
    guard handoff, model.controls.allowed(.pocket), !CareMonitor.isHidden,
      let task=model.controls.state.deadlines?.first(where:{$0.id==id && $0.completed==nil}) else{return}
    clear()
    taskID=id
    expiry=min(shareUntil,now.addingTimeInterval(300))
    turns=["Mac task · \(task.minutes) min · due \(task.due.formatted()). Ask “resume task” to return it to the Mac."]
    model.controls.note("Owner shared one task duration and due time","Paired Pocket · five minute limit")
  }
  private(set) var shareUntil = Date.distantPast
  @Published var handoff = false {
    didSet {
      if handoff && !oldValue { shareUntil = Date().addingTimeInterval(300) }
      if !handoff { shareUntil = .distantPast; clear() }
    }
  }
  @Published var acceptHealth = false { didSet { if !acceptHealth { wellness = nil } } }
  @Published var wellness: Wellness?
  @Published var proposed: Data?
  @Published var pinned: Data?
  @Published var grants = [Grant]()
  @Published var turns = [String]()
  @Published var expiry = Date.distantPast
  @Published var status = ""
  private var context = Conversation()
  private var running = false
  func clear() {
    taskID=nil
    returnRequested=false
    reviewBaseline = nil
    context = Conversation()
    turns = []
    expiry = .distantPast
  }
  func reset() {
    clientBuild = nil
    revoke()
    diagnostics = false
    morning = false
    discardFiles()
    beacon = nil
    nearby.stop()
    proposed = nil
    handoff = false
    acceptHealth = false
    status = ""
  }
  func revoke() {
    pinned = nil
    grants = []
    proposed = nil
  }
  func update(now: Date = Date()) {
    if handoff && (now >= shareUntil || now < shareUntil.addingTimeInterval(-300)) { handoff = false }
    if fileExpiry <= now && (incoming != nil || outgoing != nil || receiveID != nil) {
      discardFiles()
    }
    if expiry <= now && !turns.isEmpty { clear() }
    if let wellness, !wellness.valid { self.wellness = nil }
    if grants.contains(where: { $0.ticket.pending && $0.ticket.expires <= now }) {
      grants.removeAll { $0.ticket.pending && $0.ticket.expires <= now }
    }
    for i in grants.indices where grants[i].ticket.expires <= now {
      grants[i].ticket = PocketTicket(title: grants[i].ticket.title, pending: false)
    }
  }
  func access() -> PocketAccess {
    update()
    return PocketAccess(
      tickets: grants.map(\.ticket), enrolled: pinned.map(PocketAccess.fingerprint),
      handoff: handoff, diagnostics: diagnostics, proximity: beacon, offer: outgoing?.offer,
      receiveID: receiveID, acceptHealth: acceptHealth, turns: turns,
      expiry: turns.isEmpty ? nil : expiry)
  }
  func offer(_ job: Job, pending: Bool) {
    guard pinned != nil, grants.count < 10, job.status == "loaded",
      let digest = RecoveryApproval.stamp(job)
    else {
      status = "Select an idle, managed user agent and verify its definition."
      return
    }
    let title = "Run job · " + String(job.name.prefix(80)) + " · " + String(digest.prefix(8))
    guard !grants.contains(where: { $0.ticket.title == title }) else {
      status = "Already offered"
      return
    }
    grants.append(
      Grant(target: .job(job.id, digest), ticket: PocketTicket(title: title, pending: pending)))
    status =
      pending
      ? "Waiting for a decision for two minutes." : "Available until revoked or sharing stops."
  }
  func offer(_ rule: RoutineRule, pending: Bool) {
    guard pinned != nil, grants.count < 10 else { return }
    let title =
      "Run routine · " + rule.title + " · "
      + [
        rule.health ? "Health" : nil, rule.cleanup ? "Inventory" : nil,
        rule.backup ? "Backups" : nil, rule.notify ? "Alert" : nil, rule.pocket ? "Pocket" : nil,
      ].compactMap { $0 }.joined(separator: ", ")
    guard !grants.contains(where: { $0.ticket.title == title }) else {
      status = "Already offered"
      return
    }
    grants.append(
      Grant(
        target: .routine(rule.id, rule.title, rule.steps),
        ticket: PocketTicket(title: title, pending: pending)))
    status =
      pending
      ? "Waiting for a decision for two minutes." : "Available until revoked or sharing stops."
  }
  // Only publish canonical topics and locally generated aggregate answers.
  func question(_ raw: String, model: Dashboard, fromPhone: Bool) -> String? {
    update()
    guard handoff, !CareMonitor.isHidden, model.controls.allowed(.pocket) else { return nil }
    if fromPhone && Thought.key(raw)=="resume task" {
      guard let taskID, expiry>Date(),model.controls.state.deadlines?.contains(where:{$0.id==taskID && $0.completed==nil})==true else{return nil}
      returnRequested=true
      turns=Array((turns+["Pocket · Request waiting in Flight Deck. No task changed."]).suffix(4))
      return "resume task"
    }
    var next = context
    let resolved = next.resolve(raw)
    let topic = next.topic
    var canonical = topic
    let answer: String
    switch topic {
    case "memory", "disk", "cpu", "whatsapp quota":
      if topic == "whatsapp quota" {
        for n in 1...2 where resolved.lowercased().contains("account \(n)") {
          canonical += " account \(n)"
        }
      }
      answer = model.liveAnswer(canonical)?.speech ?? "Reading unavailable"
    case "calendar", "my day", "unread mail", "reminders":
      guard morning else { return nil }
      if resolved.lowercased().contains("tomorrow") {
        canonical = "tomorrow"
        answer =
          "Appointments tomorrow · " + (model.day.tomorrow.map { String($0.meetings.count) } ?? "—")
      } else {
        answer = brief(model)
      }
    case "jobs":
      answer =
        "\(model.active.filter(\.running).count) running · \(model.active.filter(\.issue).count) exit issues"
    case "sentinel":
      answer =
        model.sentinel.stale || model.sentinel.state.paused
        ? "No fresh assessment" : "\(model.sentinel.priorities) priority findings"
    default: return nil
    }
    context = next
    expiry = min(shareUntil,Date().addingTimeInterval(300))
    turns = Array(
      (turns + [(fromPhone ? "Pocket" : "Mac") + " · " + canonical + "\n" + answer]).suffix(4))
    return resolved
  }
  func handle(_ req: PocketRequest, model: Dashboard) async -> String {
    switch req.kind {
    case .homeSnapshot:
      guard model.controls.allowed(.pocket), !CareMonitor.isHidden, let packet = req.home,
        model.dwelling.receive(packet) else {return "Snapshot declined. Enable one room in Smart Home on the Mac and try again."}
      return "Room snapshot visible on the Mac for five minutes."
    case .reviewCard: return "Authenticate in Pocket to request a current review."
    case .fetch: return "Check the transfer on Mac."
    case .diagnose:
      guard diagnostics, !CareMonitor.isHidden, model.controls.allowed(.pocket),
        Date().timeIntervalSince(lastDiagnosis) > 15
      else { return "Diagnostics disabled or cooling down. Wait 15 seconds." }
      lastDiagnosis = Date()
      let summary = await Task.detached(priority: .utility) {
        var sample = Readout()
        sample.sample()
        try? await Task.sleep(for: .milliseconds(450))
        sample.sample()
        return
          "CPU \(pct(sample.cpu)) · RAM \(pct(sample.memory)) · \(sample.free.map(capacity) ?? "—") free · \(sample.temperatureText) · \(sample.pressure ? "Under pressure":"No pressure flag")"
      }.value
      guard diagnostics, !CareMonitor.isHidden, model.controls.allowed(.pocket) else {
        return "Diagnostics stopped."
      }
      model.controls.note("Fresh resource report", "Paired Pocket")
      return summary
    case .enroll:
      guard pinned == nil, let key = req.bytes,
        (try? P256.Signing.PublicKey(x963Representation: key)) != nil
      else { return "Revoke current permissions on Mac before enrolling again." }
      proposed = key
      return "Compare the key on your Mac and confirm there."
    case .ask:
      guard let text = req.text, text.utf8.count <= 300,
        question(text, model: model, fromPhone: true) != nil
      else { return "Ask about CPU, memory, disk, jobs, Sentinel or WhatsApp quota." }
      return "Shared briefing updated"
    case .clear:
      clear()
      return "Context cleared"
    case .wellness:
      guard acceptHealth else { return "Health summaries disabled on Mac" }
      guard let sample = req.wellness else {
        wellness = nil
        return "Health summary cleared"
      }
      guard sample.valid else { return "Refresh Health first" }
      wellness = sample
      return "Today's totals added to Briefing"
    case .approve, .decline: break
    }
    let consent = req.kind == .approve
    guard !running, let id = req.id, let sig = req.bytes, let key = pinned,
      let i = grants.firstIndex(where: { $0.ticket.id == id }),
      grants[i].ticket.verifies(sig, key: key, accept: consent)
    else { return "Request expired, changed or unavailable. Refresh before continuing." }
    let grant = grants[i]
    if grant.ticket.pending || !consent {
      grants.remove(at: i)
    } else {
      grants[i].ticket = PocketTicket(title: grant.ticket.title, pending: false)
    }
    if !consent {
      status = "Declined · " + grant.ticket.title
      return "Declined"
    }
    running = true
    defer { running = false }
    let answer: String
    switch grant.target {
    case .job(let id, let digest):
      guard !model.busy, model.warning == nil, let refreshed = model.refreshed,
        Date().timeIntervalSince(refreshed) < 120,
        let job = model.active.first(where: { $0.id == id }), job.status == "loaded",
        RecoveryApproval.stamp(job) == digest
      else {
        grants.removeAll { $0.id == grant.id }
        status = "Job changed or unavailable. Review on Mac."
        return status
      }
      do {
        try await model.mutate(["operation": "pocket_run", "id": id, "digest": digest])
        answer = "Job start requested · check exit status on Mac"
      } catch { answer = "Could not confirm job start. Check on Mac before retrying." }
    case .routine(let id, let title, let steps):
      guard model.care.level.rawValue >= 2, !model.care.executing,
        let rule = model.care.journal.approvals.first(where: {
          $0.id == id && $0.title == title && $0.steps == steps
        })
      else {
        status = "Routine busy, changed or suspended."
        return status
      }
      let prior = model.care.journal.lastRoutine
      await model.care.execute(rule, automatic: false)
      answer =
        prior != model.care.journal.lastRoutine
        ? "Report ready on Mac" : "Check routine status on Mac"
    }
    model.pulse.log("Companion", answer)
    if pinned == key { status = answer }
    return answer
  }
}

struct PocketControls: View {
  @ObservedObject var session: PocketSession
  @ObservedObject var model: Dashboard
  @ObservedObject var care: CareMonitor
  @State private var chosen = ""
  @State private var pending = true
  @State private var confirm = false
  var body: some View {
    PocketExchange(model: model, session: session, controls: model.controls)
    Toggle("Share aggregate assistant topics and review counts for five minutes", isOn: $session.handoff)
    Toggle("Accept today’s step and exercise totals in Briefing", isOn: $session.acceptHealth)
    if let key = session.proposed {
      Text("Compare this fingerprint in Pocket before trusting it.").foregroundStyle(gold)
      Text(PocketAccess.fingerprint(key)).monospaced()
      HStack {
        Button("Trust matching key") {
          session.pinned = key
          session.proposed = nil
        }
        Button("Reject") { session.proposed = nil }
      }
    }
    if let key = session.pinned {
      Text("Phone approvals · " + PocketAccess.fingerprint(key)).foregroundStyle(ice)
      Button("Revoke key and all actions") { session.revoke() }
      let jobs = model.active.filter {
        $0.status == "loaded" && $0.scope == "user" && $0.managed && $0.controllable
          && $0.manualRun != true
      }
      let routines = care.journal.approvals
      let job = jobs.first { $0.id == chosen }
      let rule = routines.first { $0.id.uuidString == chosen }
      Picker("Offer an action", selection: $chosen) {
        Text("Select an action").tag("")
        ForEach(jobs) { Text($0.name).tag($0.id) }
        ForEach(routines) {
          Text($0.title + " · " + $0.steps.joined(separator: ", ")).tag($0.id.uuidString)
        }
      }
      if job != nil || rule != nil {
        Text(job?.command ?? rule?.steps.joined(separator: "\n") ?? "").font(.body.monospaced())
        Picker("Permission", selection: $pending) {
          Text("Ask once · 2 min").tag(true)
          Text("Allow during session").tag(false)
        }.pickerStyle(.segmented)
        Text(
          "The phone sees the job name. Choose only repeatable, non-sensitive tasks. The definition check cannot detect changes inside a script."
        ).foregroundStyle(gold)
        Button("Offer to Pocket…") { confirm = true }.disabled(session.grants.count >= 10)
          .alert("Allow this action with biometric confirmation?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Offer") {
              if let job {
                session.offer(job, pending: pending)
              } else if let rule {
                session.offer(rule, pending: pending)
              }
            }
          } message: {
            Text(
              (job?.command ?? rule?.steps.joined(separator: "\n") ?? "")
                + (pending ? "\nOnce" : "\nRepeatable until sharing stops"))
          }
      }
      ForEach(session.grants) { grant in
        HStack {
          Text(grant.ticket.title)
          if grant.ticket.pending { Text(grant.ticket.expires, style: .timer) }
          Spacer()
          Button("Revoke") { session.grants.removeAll { $0.id == grant.id } }
        }
      }
    } else {
      Text("Use Enable approvals in Pocket to register a biometric signing key for this session.")
        .foregroundStyle(steel)
    }
    Text(session.status).foregroundStyle(ice)
  }
}

struct HandoffStrip: View {
  @ObservedObject var model:Dashboard
  @ObservedObject var hub:Communications
  @ObservedObject var session: PocketSession
  var body: some View {
    if let h = session.wellness, h.valid {
      Label(h.briefing, systemImage: "heart.text.square").foregroundStyle(mintLight)
    }
    if session.handoff {
      Panel("Pocket  /  Shared briefing") {
        Text("Only aggregate system topics sync. Last four answers · five minutes.")
          .foregroundStyle(steel)
        if let before = session.reviewBaseline {
          let changes = PocketSession.changes(since:before,current:model.reviewCounts())
          Text(changes.isEmpty ? "No count changes since Pocket review." : "Since Pocket review · — means unavailable")
          Lines(changes)
        }
        Lines(session.turns)
        Button("Clear shared context") { session.clear() }
      }
    }
  }
}
