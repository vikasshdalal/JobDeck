import AppKit
import SwiftUI

enum Authority: String, Codable, CaseIterable {
  case files = "Inspect selected folders"
  case trash = "Move and restore reviewed cache files"
  case workspace = "Launch approved workspace apps and position windows"
  case cloud = "Allow one-shot synthetic OpenAI comparisons"
  case upgrades = "Stage verified releases and roll back"
  case routines = "Allow Operations routines within existing approvals"
  case adapt = "Learn from suggestion feedback and activity patterns"
  case workItems = "Permit read-only GitHub issues and pull requests via gh"
  case providers = "Permit user-configured breach and drive checks"
  case maps = "Permit weather and travel lookups when requested"
  case handoffFiles = "Permit selected file transfers with paired Pocket"
  case workflows = "Allow approved workspace workflows within Operations authority"
  case pocket = "Permit explicitly started Pocket sharing"
  case probes = "Allow optional DNS timing alongside internet tests"
  case offline = "Keep shadow routing offline"
}
struct AccessNote: Codable, Identifiable {
  var id = UUID(), date = Date()
  let action: String, destination: String
}
struct Thought: Codable, Identifiable {
  var id = UUID()
  var subject: String, relation: String, object: String
  var fromKind: NodeKind?, toKind: NodeKind?, source: String?, expires: Date?, access: FactScope?
}
struct Checkpoint: Codable {
  var date = Date()
  let use: [String: [Int]]
  let charge, plugged: Int?
  var dns: Double?
}
struct ControlState: Codable {
  var flight: FlightSettings?
  var chief: ChiefState?
  var dwelling: HomePreferences?
  var skills: [SkillScore]?
  var promoted: Set<String>?
  var useTrial: UseTrial?
  var usefulness: [String:Int]?
  var spaceLog: [SpaceReading]?
  var trashFree: Int64?
  var planner: PlanSettings?
  var triage: TriagePreferences?
  var flows:[WorkspaceFlow]?
  var deadlines: [LifeTask]?
  var reconnect: [String:Int]?
  var resolvedPromises: [String]?
  var rules: Set<Authority> = [.routines, .offline, .providers, .maps, .pocket]
  var receipts = [AccessNote]()
  var memories = [Thought]()
  var samples = [Checkpoint]()
  var feedback = [String: Int]()
  var trials = [String: RouteScore]()
  var trialDate: Date?
  var pairedDate: Date?
  var votes: [String: AdvisorVote]?
  var bin = [BinReceipt]()
  var batches = [Int]()
  var spaces = [WorkspaceApp]()
  var previous = [WorkspaceApp]()
  var network = [String]()
  var networkAt: Date?
  var lastGrants = [String: String]()
  var rollback: ReleaseStamp?
}
@MainActor final class ControlRoom: ObservableObject {
  @Published var state = ControlState()
  var lastBusyEnd:Date?
  var lastFlowCheck:Date?
  @Published var teaching=false
  @Published var demo=[WorkspaceApp]()
  var demoToken:NSObjectProtocol?
  var demoStart=Date.distantPast
  @Published var survey = StorageSurvey()
  @Published var scanning = false
  @Published var moving = false
  @Published var diskStatus = ""
  @Published var issue = ""
  @Published var emergency = ""
  @Published var delay = 0
  @Published var peakDelay = 0
  @Published var busy = false
  @Published var status = ""
  @Published var inspection: InspectionResult?
  @Published var comparison: NetworkComparison?
  @Published var networkStatus = ""
  @Published var releaseStatus = ""
  @Published var containing = false
  @Published var pauseRequested = Date.distantPast
  var previewToken = UUID()
  var inspectionToken = UUID()
  var releaseToken = UUID()
  func clearPreviews() {
    stopConsult()
    finishDemo(clear:true)
    previewToken = UUID()
    inspectionToken = UUID()
    inspection = nil
    networkStatus = ""
    comparison = nil
    invalidateRelease()
  }
  func invalidateRelease() {
    releaseToken = UUID()
    offered = nil
    releaseStatus = ""
  }
  @Published var comparing = false
  @Published var shadowStatus = ""
  @Published var offered: ReleaseStamp?
  var scanTask: Task<StorageSurvey, Never>?
  @Published var consultTask:Task<Void,Never>?
  var consultToken=UUID()
  @Published var consultResult:(StaffPoll,String)?
  var cloudTask: Task<Void, Never>?
  var localTrial: LocalTrial?
  weak var model: Dashboard?
  private var started = false
  let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/share/mac-job-dashboard/controls/v1.json")
  var home: URL { FileManager.default.homeDirectoryForCurrentUser }
  func allowed(_ key: Authority) -> Bool {
    issue.isEmpty && state.rules.contains(key) && !(key == .cloud && state.rules.contains(.offline))
  }
  func start(_ model: Dashboard) {
    guard !started else { return }
    self.model = model
    started = true
    do {
      let fm = FileManager.default
      let dir = file.deletingLastPathComponent()
      try fm.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      guard DeepClean.direct(dir) else { throw CocoaError(.fileReadNoPermission) }
      try check(dir, .typeDirectory, 0o700)
      if fm.fileExists(atPath: file.path) {
        try check(file, .typeRegular, 0o600)
        let decoded = try JSONDecoder().decode(ControlState.self, from: Data(contentsOf: file))
        guard decoded.batches.allSatisfy({ (1...200).contains($0) }), decoded.batches.count <= 1000,
          decoded.batches.reduce(0, +) == decoded.bin.count,
          decoded.samples.allSatisfy({ $0.use.values.allSatisfy { $0.count == 2 } })
        else { throw CocoaError(.fileReadCorruptFile) }
        state = decoded
        expireTrial()
        expireChief()
      }
    } catch {
      issue =
        "Control storage unavailable. Changes are suspended. Verify the private folder and history permissions."
    }
    model.dwelling.start(model)
    model.flight.start(model)
    model.communications.receipt = { [weak self] event in
      self?.note("WhatsApp control · " + event, "Local adapter · delivery managed separately")
    }
    Task { [weak self] in
      while !Task.isCancelled {
        let start = ProcessInfo.processInfo.systemUptime
        try? await Task.sleep(for: .seconds(10))
        guard let self else { return }
        let late = max(0, Int((ProcessInfo.processInfo.systemUptime - start - 10) * 1000))
        expireTrial()
        expireChief()
        self.model?.flight.tick()
        if late < 30000 {
          delay = late
          peakDelay = max(peakDelay, late)
        }
      }
    }
  }
  private func check(_ url: URL, _ type: FileAttributeType, _ mode: Int) throws {
    let a = try FileManager.default.attributesOfItem(atPath: url.path)
    guard a[.type] as? FileAttributeType == type,
      (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
      (a[.posixPermissions] as? NSNumber)?.intValue == mode
    else { throw CocoaError(.fileReadNoPermission) }
  }
  func note(_ action: String, _ destination: String = "On this Mac") {
    guard started, issue.isEmpty else { return }
    state.receipts.insert(AccessNote(action: action, destination: destination), at: 0)
    state.receipts = Array(state.receipts.prefix(400))
    save()
  }
  private var batching = false
  func save() {
    guard started, issue.isEmpty, !batching else { return }
    do {
      try check(file.deletingLastPathComponent(), .typeDirectory, 0o700)
      try JSONEncoder().encode(state).write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    } catch {
      issue =
        "Control history could not be saved. Further changes suspended. Use Finder for Trash recovery."
    }
  }
  func set(_ key: Authority, _ on: Bool) {
    if on { state.rules.insert(key) } else { state.rules.remove(key) }
    if !on && [.workflows,.workspace,.routines].contains(key){finishDemo(clear:true);lastBusyEnd=nil}
    if key == .offline && on { stopConsult(); state.chief?.permitCloud = false }
    if !allowed(.cloud) && (key == .cloud || key == .offline) { cloudTask?.cancel() }
    if key == .providers && !on {
      model?.providers.stop()
      model?.providers.cancel()
    }
    if key == .handoffFiles && !on {model?.pulse.phone.session.discardFiles()}
    if key == .pocket && !on { model?.pulse.phone.stop() }
    if key == .maps && !on { model?.personal.cancelWeather() }
    if !allowed(.files) {
      inspectionToken = UUID()
      scanTask?.cancel()
      survey = StorageSurvey()
      inspection = nil
    }
    if key == .upgrades && !on { invalidateRelease() }
    if key == .routines && !on { model?.care.recovery = nil }
    note(key.rawValue + (on ? " · on" : " · off"))
  }
  static func freeSpace(_ base:URL) -> Int64? {
    let values = try? FileManager.default.attributesOfFileSystem(forPath:base.path)
    return (values?[.systemFreeSize] as? NSNumber)?.int64Value
  }
  func scan() {
    guard allowed(.files), !moving, !scanning, !busy else {
      diskStatus = "Enable folder inspections in Policies first."
      return
    }
    scanning = true
    diskStatus = "Scanning local cache metadata…"
    let base = home
    let task = Task.detached(priority: .utility) { DeepClean.scan(home: base) }
    scanTask = task
    Task {
      let result = await task.value
      scanning = false
      scanTask = nil
      if allowed(.files) && !task.isCancelled {
        survey = result
        let reading = SpaceReading(groups:result.groupTotals, free:Self.freeSpace(base),partial:result.partial)
        state.spaceLog = Array(((state.spaceLog ?? []) + [reading]).suffix(30))
        observe(.clean,.completed)
      }
      diskStatus =
        task.isCancelled
        ? "Scan stopped · results incomplete"
        : "\(result.items.count) candidates found · nothing moved"
      note("Storage scan · \(result.examined) file entries")
    }
  }
  func move(_ rows: [DiskCandidate]) {
    guard allowed(.trash), allowed(.files), !moving, !scanning, (1...200).contains(rows.count),
      state.bin.count + rows.count <= 1000,
      rows.allSatisfy({ survey.items.contains($0) && $0.disposable })
    else {
      diskStatus = "Review permissions or clear old recovery records in Policies."
      return
    }
    let open = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    moving = true
    let base = home
    Task {
      let beforeMove = Self.freeSpace(home)
      var done = [BinReceipt]()
      for row in rows {
        guard allowed(.trash), allowed(.files) else { break }
        if (row.group == "Chrome" && open.contains("com.google.Chrome"))
          || (row.group == "Xcode" && open.contains("com.apple.dt.Xcode"))
        {
          continue
        }
        if let receipt = await Task.detached(
          priority: .utility, operation: { try? DeepClean.trash(row, home: base) }
        ).value {
          done.append(receipt)
        }
      }
      if !done.isEmpty {
        state.trashFree = beforeMove
        state.bin += done
        state.batches.append(done.count)
      }
      survey = StorageSurvey()
      diskStatus =
        "\(done.count) confirmed in Trash · \(rows.count-done.count) skipped or unconfirmed. Check Finder before retrying."
      note(diskStatus)
      moving = false
    }
  }
  func restore() {
    guard allowed(.trash), !moving, !scanning, let count = state.batches.last else { return }
    let batch = Array(state.bin.suffix(count))
    moving = true
    let base = home
    Task {
      var failed = [BinReceipt]()
      for item in batch {
        let ok = allowed(.trash)
        let result = await Task.detached(priority: .utility) { () -> Bool in
          guard ok else { return false }
          do {
            try DeepClean.restore(item, home: base)
            return true
          } catch { return false }
        }.value
        if !result { failed.append(item) }
      }
      if failed.count < count { observe(.clean,.reversed) }
      state.bin.removeLast(count)
      state.batches.removeLast()
      if !failed.isEmpty {
        state.bin += failed
        state.batches.append(failed.count)
      }
      diskStatus =
        "Restored \(count-failed.count) · \(failed.count) unresolved. Use Finder if needed."
      note(diskStatus)
      moving = false
    }
  }
  func panic() {
    guard let model, !containing else { return }
    model.dwelling.disconnect()
    containing = true
    pauseRequested = Date()
    model.care.conceal()
    clearPreviews()
    model.care.journal.packetTest = false
    if model.pulse.probe { model.pulse.toggleProbe() }
    batching = true
    set(.routines, false)
    set(.offline, true)
    set(.cloud, false)
    set(.trash, false)
    set(.workspace, false)
    set(.files, false)
    set(.probes, false)
    set(.providers, false)
    set(.workItems,false)
    set(.maps, false)
    set(.handoffFiles,false)
    set(.workflows,false)
    set(.pocket, false)
    set(.upgrades, false)
    batching = false
    save()
    model.care.changeLevel(.observe)
    model.pulse.voice.stop()
    model.reply.stop()
    emergency = "Pause requested. Recheck each account before resuming."
    note("Emergency cover · Pocket stopped · Operations held")
    Task {
      defer { containing = false }
      let hub = model.communications
      // A concurrent single-service pause must not swallow the emergency request.
      while hub.pausing { try? await Task.sleep(for: .milliseconds(150)) }
      emergency = await hub.pause(.both, refreshAfter: false)
      pauseRequested = Date()
      note("Emergency pause result · " + emergency, "Local adapters")
      while hub.checking { try? await Task.sleep(for: .milliseconds(150)) }
      await hub.check()
    }
  }
}
