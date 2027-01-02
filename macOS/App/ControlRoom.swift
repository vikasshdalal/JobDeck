import AppKit
import SwiftUI

enum Authority: String, Codable, CaseIterable {
  case files = "Inspect selected folders"
  case clutter = "Move and restore reviewed installers, duplicate downloads and archived logs"
  case personalTrash = "Move and restore individually reviewed personal files"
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
extension DiskCandidate {
  var movePermission: Authority { manual ? .personalTrash : (cache ? .trash : .clutter) }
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
// One settings file across releases. Refuse lossy schema downgrades and stale
// writes from a second copy instead of replacing a newer configuration.
struct ControlStore {
  private var baseline: Data?
  private var loaded = false

  mutating func load(_ file: URL) throws -> ControlState {
    loaded = false
    let fm = FileManager.default
    let dir = file.deletingLastPathComponent()
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard DeepClean.direct(dir) else { throw CocoaError(.fileReadNoPermission) }
    try check(dir, .typeDirectory, 0o700)
    guard fm.fileExists(atPath: file.path) else {
      baseline = nil
      loaded = true
      return ControlState()
    }
    try check(file, .typeRegular, 0o600)
    let bytes = try Data(contentsOf: file)
    let decoded = try JSONDecoder().decode(ControlState.self, from: bytes)
    guard decoded.batches.allSatisfy({ $0 > 0 && $0 <= decoded.bin.count }),
      decoded.batches.reduce(0, +) == decoded.bin.count,
      decoded.samples.allSatisfy({ $0.use.values.allSatisfy { $0.count == 2 } }),
      let old = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      let current = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded))
        as? [String: Any],
      Self.recognizes(old, current)
    else { throw CocoaError(.fileReadCorruptFile) }
    baseline = bytes
    loaded = true
    return decoded
  }
  private static func recognizes(_ old: [String: Any], _ current: [String: Any]) -> Bool {
    for (key, value) in old where !(value is NSNull) {
      guard let existing = current[key] else { return false }
      if let source = value as? [String: Any], let target = existing as? [String: Any],
        !recognizes(source, target)
      {
        return false
      }
    }
    return true
  }
  private func check(_ url: URL, _ type: FileAttributeType, _ mode: Int) throws {
    let a = try FileManager.default.attributesOfItem(atPath: url.path)
    guard a[.type] as? FileAttributeType == type,
      (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
      (a[.posixPermissions] as? NSNumber)?.intValue == mode
    else { throw CocoaError(.fileReadNoPermission) }
  }
  mutating func write(_ state: ControlState, to file: URL) throws {
    guard loaded else { throw CocoaError(.fileWriteNoPermission) }
    let dir = file.deletingLastPathComponent()
    try check(dir, .typeDirectory, 0o700)
    let lock = open(
      dir.appendingPathComponent(".settings.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
      0o600)
    guard lock >= 0 else { throw CocoaError(.fileWriteNoPermission) }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw CocoaError(.fileWriteNoPermission) }
    if let baseline {
      try check(file, .typeRegular, 0o600)
      guard try Data(contentsOf: file) == baseline else { throw CocoaError(.fileWriteFileExists) }
    } else if FileManager.default.fileExists(atPath: file.path) {
      throw CocoaError(.fileWriteFileExists)
    }
    let data = try JSONEncoder().encode(state)
    try data.write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    baseline = data
  }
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
  @Published var scanProgress: StorageProgress?
  private var scanID = UUID()
  @Published var moving = false
  @Published var cleanProgress = 0.0
  @Published var cleanupReport: CleanupReport?
  @Published var stoppingCleanup = false
  private var currentFile: Task<CleanOutcome, Never>?
  func stopCleanup() {
    stoppingCleanup = true
    currentFile?.cancel()
  }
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
  #if JOBDECK_TEST
  var fixtureHome:URL?
  var home:URL { fixtureHome ?? FileManager.default.homeDirectoryForCurrentUser }
  #else
  var home: URL { FileManager.default.homeDirectoryForCurrentUser }
  #endif
  func allowed(_ key: Authority) -> Bool {
    issue.isEmpty && state.rules.contains(key) && !(key == .cloud && state.rules.contains(.offline))
  }
  func start(_ model: Dashboard) {
    guard !started else { return }
    self.model = model
    started = true
    do {
      state=try store.load(file)
      expireTrial()
      expireChief()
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
  private var store=ControlStore()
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
      try store.write(state,to:file)
    } catch {
      issue="Settings changed elsewhere or could not be saved. Close other copies and reopen Jobdeck. Further changes are suspended."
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
      if moving { stopCleanup() }
      cleanupReport = nil
      scanProgress = nil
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
  func scan(_ options: CleanOptions = CleanOptions()) {
    guard allowed(.files), !moving, !scanning, !busy else {
      diskStatus = "Enable folder inspections in Policies first."
      return
    }
    scanning = true
    diskStatus = "Scanning local storage…"
    scanProgress = nil
    scanID = UUID()
    let base = home, token = scanID
    let callback: @Sendable (StorageProgress) -> Void = { [weak self] progress in
      Task { @MainActor [weak self] in
        guard let self, self.scanID == token, self.scanning, self.allowed(.files) else { return }
        self.scanProgress = progress
      }
    }
    let task = Task.detached(priority: .utility) {
      DeepClean.scan(home: base, options: options, volume: URL(fileURLWithPath: "/", isDirectory: true), progress: callback)
    }
    scanTask = task
    Task {
      let result = await task.value
      scanning = false
      scanTask = nil
      scanProgress = nil
      if allowed(.files) && !task.isCancelled {
        cleanupReport = nil
        survey = result
        // Keep private folder names out of storage history.
        let groups = result.groupTotals.filter {
          result.options.fullMac ? ["Home","Downloads","Desktop","Documents","Movies","Library/Caches","Library/Logs","Library/Developer/Xcode/DerivedData","/Applications","/System","/Library","/private"].contains($0.key) : !$0.key.hasPrefix("Other caches / ")
        }
        let gaps = result.blocked + result.errors
        let reading = SpaceReading(groups:groups,free:Self.freeSpace(base),partial:result.partial || gaps > 0,accessGaps:gaps)
        state.spaceLog = Array(((state.spaceLog ?? []) + [reading]).suffix(30))
        observe(.clean,.completed)
      }
      diskStatus =
        task.isCancelled
        ? "Scan stopped · no new results applied"
        : ""
      note("Storage scan · \(result.examined) file entries")
    }
  }
  func permitsMove(_ row: DiskCandidate) -> Bool {
    row.selectable && allowed(row.movePermission)
  }
  var canRestoreLast: Bool {
    guard let count = state.batches.last else { return false }
    return state.bin.suffix(count).allSatisfy { permitsMove($0.original) }
  }
  static func activeCaches() -> Set<String> {
    Set(DeepClean.browsers.compactMap { key,id in
      NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty ? nil : key
    })
  }
  func clean(_ rows:[DiskCandidate], permanently:Bool, scanID:UUID) {
    let candidates = Dictionary(uniqueKeysWithValues:survey.items.map { ($0.id,$0) })
    guard allowed(.files), !moving, !scanning, !rows.isEmpty, survey.id == scanID,
      Set(rows.map(\.id)).count == rows.count,
      rows.allSatisfy({ candidates[$0.id] == $0 && (permanently ? survey.recommended.contains($0.id) && $0.cache : permitsMove($0)) })
    else {
      diskStatus = "Selection or permissions changed. Review the files and try again."
      return
    }
    moving = true
    stoppingCleanup = false
    cleanProgress = 0
    diskStatus = ""
    cleanupReport = nil
    let base = home, keepers = survey.keepers
    Task {
      let before = Self.freeSpace(base)
      var report = CleanupReport(permanent:permanently)
      var completed = Set<String>()
      var pending = [BinReceipt]()
      var last = Date.distantPast
      var committed = false
      for (index,row) in rows.enumerated() {
        guard !stoppingCleanup, allowed(.files), permanently || permitsMove(row) else {
          report.skipped["Stopped or permission withdrawn",default:0] += rows.count-index
          break
        }
        if let id = DeepClean.browsers[row.group],
          !NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty {
          report.skipped["Quit \(row.group) and retry.",default:0] += 1
        } else {
          let file = Task.detached(priority:.utility) {
            DeepClean.perform(row,home:base,permanent:permanently,keeper:keepers[row.id])
          }
          currentFile = file
          let outcome = await file.value
          currentFile = nil
          switch outcome {
          case .skipped(let reason):
            report.skipped[reason,default:0] += 1
          case .completed(let receipt):
            if let receipt {pending.append(receipt)}
            completed.insert(row.id)
            report.bytes += row.allocated
          }
        }
        // Checkpoint recovery in batches without making the user split a selection.
        if pending.count >= 100 || (index == rows.count - 1 && !pending.isEmpty) {
          checkpoint(pending,continuing:committed)
          pending.removeAll(keepingCapacity:true)
          committed = true
        }
        if Date().timeIntervalSince(last) > 0.15 {
          cleanProgress = Double(index+1)/Double(rows.count)
          last = Date()
          await Task.yield()
        }
      }
      if !pending.isEmpty { checkpoint(pending,continuing:committed) }
      if !permanently && !completed.isEmpty {state.trashFree = before}
      report.count = completed.count
      if let before, let after = Self.freeSpace(base) {report.delta = after-before}
      survey.removeCompleted(completed)
      cleanupReport = report
      note(report.summary)
      moving = false
    }
  }
  private func checkpoint(_ receipts:[BinReceipt], continuing:Bool) {
    state.bin += receipts
    if continuing && !state.batches.isEmpty {
      state.batches[state.batches.count-1] += receipts.count
    } else {state.batches.append(receipts.count)}
    save()
  }
  func restore() {
    guard canRestoreLast, !moving, !scanning, let count = state.batches.last else { return }
    cleanProgress = 0
    stoppingCleanup = false
    cleanupReport = nil
    let batch = Array(state.bin.suffix(count))
    moving = true
    let base = home
    Task {
      var failed = [BinReceipt]()
      for (index,item) in batch.enumerated() {
        if stoppingCleanup { failed += batch[index...];break }
        if index % 20 == 0 {cleanProgress = Double(index)/Double(count)}
        let ok = permitsMove(item.original)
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
        "Restored \(count-failed.count) · \(failed.count) unresolved. Rescan to update the list."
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
    set(.clutter, false)
    set(.personalTrash, false)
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
