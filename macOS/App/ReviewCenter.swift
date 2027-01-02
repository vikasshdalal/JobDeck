import SwiftUI

enum Destination: String, CaseIterable {
  case today = "Today", messages = "Messages", jobs = "Jobs", mac = "Mac", safety = "Safety", assistant = "Assistant", studio = "Studio"
  var pages: [NexusPage] {
    switch self {
    case .today: return [.horizon,.planner,.personal,.foresight]
    case .messages: return [.wa]
    case .jobs: return [.operations,.timeline]
    case .mac: return [.health,.trends,.analysis,.network,.storage,.clean]
    case .safety: return [.privacy,.shield,.identity,.trust,.security,.remedy,.redact,.rules]
    case .assistant: return [.brief,.chief,.learning,.lab]
    case .studio: return [.studio,.flight,.smartHome,.devices,.phone]
    }
  }
}

struct UseTrial: Codable {
  enum Event: String { case opened, accepted, completed, edited, dismissed, corrected, reversed, useful, missed, minutes, interruptionMinutes }
  enum Outcome: String, CaseIterable {
    case justified = "Correct hold", excessive = "Needless hold", missed = "Missed hold"
    case accepted = "Accepted", edited = "Edited", dismissed = "Dismissed"
  }
  var started: Date
  var buckets = [String:[String:Int]]()
  var expiry: Date { started.addingTimeInterval(14*86400) }
  func active(_ now: Date) -> Bool { started <= now && now < expiry }
  mutating func log(_ page:NexusPage, _ event:Event, at now:Date, value:Int = 1) {
    guard active(now), value > 0, value <= 120 else { return }
    let week = Int(now.timeIntervalSince(started)/604800)
    buckets["\(week).\(page.rawValue)", default:[:]][event.rawValue,default:0] += value
  }
  mutating func rate(slot:Int, outcome:Outcome, at now:Date, undo:Bool = false) {
    guard active(now), (1...2).contains(slot) else { return }
    let key = "\(Int(now.timeIntervalSince(started)/604800)).slot\(slot)"
    let before = buckets[key]?[outcome.rawValue] ?? 0
    guard !undo || before > 0 else {return}
    buckets[key,default:[:]][outcome.rawValue] = before + (undo ? -1 : 1)
  }
  func ratings(slot:Int,week:Int) -> [String:Int] {
    buckets["\(week).slot\(slot)"] ?? [:]
  }
  func count(_ page:NexusPage,_ event:Event,week:Int) -> Int {
    buckets["\(week).\(page.rawValue)"]?[event.rawValue] ?? 0
  }
}
struct SpaceReading: Codable {
  var date = Date()
  let groups: [String:Int64]
  let free: Int64?
  let partial: Bool
  var accessGaps: Int? = nil
}
@MainActor extension ControlRoom {
  func rate(slot:Int, outcome:UseTrial.Outcome, undo:Bool) {
    guard !CareMonitor.isHidden, state.useTrial?.active(.now) == true else {return}
    state.useTrial?.rate(slot:slot,outcome:outcome,at:.now,undo:undo)
    save()
  }
  func observe(_ page:NexusPage, _ event:UseTrial.Event, value:Int = 1) {
    if event == .completed && page == .personal { learnRoutine("done") }
    if event == .opened { learnRoutine(page.rawValue) }
    guard state.useTrial != nil, !CareMonitor.isHidden else { return }
    guard state.useTrial?.active(Date()) == true else { state.useTrial = nil; save(); return }
    state.useTrial?.log(page,event,at:Date(),value:value)
    save()
  }
  func expireTrial() {
    if let trial = state.useTrial, !trial.active(Date()) { state.useTrial = nil; save() }
  }
  func decision(_ page:NexusPage,_ event:UseTrial.Event) {
    observe(page,event)
    guard allowed(.adapt), model?.learner.learning == true else { return }
    let positive = event == .completed || event == .accepted || event == .useful || event == .edited
    let key = page.rawValue
    var votes = state.usefulness ?? [:]
    votes[key] = max(-10,min(10,votes[key,default:0] + (positive ? 1 : -1)))
    state.usefulness = votes
    save()
  }
}

struct ReviewNavigation: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var controls: ControlRoom
  @State private var panic = false
  var body: some View {
    VStack(alignment:.leading,spacing:7) {
      Button { model.navigate(.overview) } label: { Label("Overview",systemImage:"chevron.left") }
        .buttonStyle(ControlStyle(tint:ice))
      Text("J O B D E C K   /   08").micro().foregroundStyle(ice).padding(.vertical,8)
      ScrollView {
        VStack(alignment:.leading,spacing:5) {
          ForEach(Destination.allCases,id:\.self) { section in
            let selected = section.pages.contains(model.panel)
            Button {
              show(section.pages[0])
            } label: {
              HStack {
                Image(systemName:section.pages[0].symbol).frame(width:20)
                Text(section.rawValue).fontWeight(.medium)
                Spacer()
                Image(systemName:selected ? "chevron.down" : "chevron.right").font(.caption)
              }.padding(9).background(selected ? ice.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:9))
            }.buttonStyle(.plain).foregroundStyle(selected ? ice : Color.white)
            if selected {
              ForEach(section.pages,id:\.self) { page in
                Button { show(page) } label: {
                  HStack {
                    Text(page.rawValue)
                    Spacer()
                    if model.panel == page { Circle().fill(ice).frame(width:5,height:5) }
                  }.padding(.leading,24).padding(.vertical,5).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(model.panel == page ? ice : steel)
              }
              if section == .jobs { Button("Job inventory") { model.navigate(.all) } }
              if section == .messages { Button("Chat controls") { model.area = .whatsapp } }
            }
          }
        }
      }
      if controls.allowed(.adapt), model.learner.learning,
         let top = controls.state.usefulness?.filter({$0.value >= 3}).max(by:{$0.value < $1.value}),
         let page = NexusPage(rawValue:top.key) {
        Button { show(page) } label: { Label(page.rawValue,systemImage:"star") }.help("Helpful based on your choices")
      }
      Button("Emergency pause…") { panic = true }.buttonStyle(ControlStyle(tint:danger))
        .alert("Pause automation and conceal?",isPresented:$panic) {
          Button("Pause and conceal",role:.destructive) { controls.panic() }
          Button("Cancel",role:.cancel) {}
        } message:{ Text("Requests both reply pauses and scheduler pause, stops sharing and suspends automation permissions. Already submitted actions and independent jobs may continue. Verify each result in Policies.") }
    }.padding(16).padding(.top,25).frame(width:205).background(deck.opacity(0.68))
  }
  func show(_ page:NexusPage) {
    controls.observe(page,.opened)
    model.open(page)
  }
}

struct ValueReview: View {
  @ObservedObject var controls: ControlRoom
  @State private var week = 0
  @State private var saved = 5
  @State private var page = NexusPage.horizon
  var body: some View {
    Panel("Usefulness  /  14-day local review") {
      Text("Only explicit Nexus selections, supported actions and your ratings count. No names, message text, background refreshes or commands. Counts expire after 14 days or next launch. Review before expiry. Adaptive preferences are separate.").foregroundStyle(steel)
      if let trial = controls.state.useTrial, trial.active(.now) {
        HStack {
          Text("Expires " + trial.expiry.formatted())
          Spacer()
          Button("Stop and erase counts"){ controls.state.useTrial=nil;controls.save() }
        }
        Picker("Weekly counts",selection:$week) { Text("Week 1").tag(0);Text("Week 2").tag(1) }.pickerStyle(.segmented)
        ForEach(NexusPage.allCases,id:\.self) { p in
          if let events = trial.buckets["\(week).\(p.rawValue)"] {
            Text(p.rawValue + "   ·   " + events.keys.sorted().map { "\($0) \(events[$0] ?? 0)" }.joined(separator:"   ")).textSelection(.enabled)
          }
        }
        HStack {
          Picker("Feature",selection:$page) { ForEach(NexusPage.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
          Stepper("\(saved) min",value:$saved,in:1...120)
          Button("Saved"){ controls.observe(page,.minutes,value:saved) }
          Button("Interrupted"){ controls.observe(page,.interruptionMinutes,value:saved) }
        }.disabled(week != Int(Date().timeIntervalSince(trial.started)/604800))
        let net = trial.count(page,.minutes,week:week) - trial.count(page,.interruptionMinutes,week:week)
        Text("Estimated net time saved in selected week for \(page.rawValue) · \(net) min from your entries")
        ForEach(1...2,id:\.self) { slot in
          let counts = trial.ratings(slot:slot,week:week)
          let good = counts["Correct hold",default:0], extra = counts["Needless hold",default:0]
          let summary = good+extra < 10 ? "Insufficient rated holds" : "\(100*good/(good+extra))% of rated holds justified"
          Text("Account \(slot) · " + summary).foregroundStyle(ice)
          Text(UseTrial.Outcome.allCases.map { "\($0.rawValue) \(counts[$0.rawValue] ?? 0)" }.joined(separator:" · ")).font(.caption)
        }
        Text("Rate examples under Messages. These are manual samples. No calibrated probabilities or estimate of unreported errors.").foregroundStyle(steel)
      } else {
        Button("Start private 14-day review"){ controls.state.useTrial=UseTrial(started:.now);controls.save() }
      }
      if controls.state.usefulness != nil {
        Button("Reset adaptive shortcuts"){ controls.state.usefulness = nil;controls.save() }
      }
    }
  }
}

struct ReviewHeader: View {
  @ObservedObject var model:Dashboard
  @ObservedObject var hub:Communications
  @ObservedObject var controls:ControlRoom
  @ObservedObject var host:PhoneHost
  var body: some View {
    HStack {
      Label(model.panel.rawValue,systemImage:model.panel.symbol).font(.title2.bold())
      Spacer()
      if controls.state.useTrial != nil || controls.allowed(.adapt) {
        Menu("Feedback") {
          Button("Helpful"){ controls.decision(model.panel,.useful) }
          Button("Missed"){ controls.decision(model.panel,.missed) }
          Button("Corrected"){ controls.decision(model.panel,.corrected) }
        }
      }
      if model.panel != .flight {Button("Flight Deck"){model.open(.flight)}}
      Button("Sentinel"){ model.area = .security }
      Button("WhatsApp"){ hub.open(.overview);model.area = .whatsapp }
      Button(host.enabled ? "Pocket · on" : "Pocket"){ model.open(.phone) }
    }.buttonStyle(ControlStyle(tint:ice))
    StaffRibbon(model:model, center:controls)
  }
}

struct AccountRatings: View {
  @ObservedObject var controls:ControlRoom
  var body:some View {
    if let trial = controls.state.useTrial, trial.active(.now) {
      Panel("WhatsApp  /  Private feedback") {
        Text("Rate one observed decision at a time. Only weekly counts are kept. This never changes a chat or sends a reply.")
        ForEach(1...2,id:\.self) { slot in
          let week = Int(Date().timeIntervalSince(trial.started)/604800)
          let counts = trial.ratings(slot:slot,week:week)
          HStack {
            Text("Account \(slot) · \(counts.values.reduce(0,+)) ratings this week")
            ForEach([false,true],id:\.self) { undo in
              Menu(undo ? "Undo one" : "Rate outcome") {
                ForEach(UseTrial.Outcome.allCases,id:\.self) { outcome in
                  Button("\(outcome.rawValue) · \(counts[outcome.rawValue] ?? 0)") {
                    controls.rate(slot:slot,outcome:outcome,undo:undo)
                  }.disabled(undo && counts[outcome.rawValue,default:0] == 0)
                }
              }
            }
          }
        }
      }
    }
  }
}

struct ComponentReview: View {
  @ObservedObject var hub: Communications
  @ObservedObject var host: PhoneHost
  @ObservedObject var session: PocketSession
  var body: some View {
    let fresh = (0..<120).contains(Date().timeIntervalSince(hub.lastCheck))
    Panel("Compatibility  /  Jobdeck 10.0.1 · build 47") {
      ForEach(1...2,id:\.self){ i in
        if let row = hub.account[i],fresh {
          HStack {
            Text("Account \(i) · " + row.stateLabel).bold()
            Text((row.safeguards ?? 0) >= 2 ? "Writer source · v2" : "Update writer · evidence checks missing")
              .foregroundStyle((row.safeguards ?? 0) >= 2 ? ice : gold)
          }
          Text("Needs you · \(row.needsOwner.map(String.init) ?? "—")   /   7 days · \(row.beforeHolds.map(String.init) ?? "—") held before generation · \(row.afterHolds.map(String.init) ?? "—") after")
        } else { Text("Account \(i) · check freshness or installation") }
      }
      Text(fresh && hub.queue?.queueProtocol == 1 ? "Scheduler · queue interface v1 available" : "Scheduler · connection or interface unverified")
      Text(host.enabled && host.last.map({ abs($0.timeIntervalSinceNow)<120 }) == true ?
        (session.clientBuild.map { $0 >= 12 ? "Pocket · compatible build \($0)" : "Update Pocket" } ?? "Pocket · send an 8.1 request to verify") :
        "Pocket · unverified or inactive")
      Text("Source checks cannot confirm code already loaded by a daemon. Reload running assistants after updates. Watch delivery requires device verification.").font(.caption).foregroundStyle(steel)
      Button("Refresh components"){ Task { await hub.check() } }
    }
  }
}

struct StorageReview: View {
  @ObservedObject var controls:ControlRoom
  @ObservedObject var pulse:Pulse
  var body: some View {
    let log = controls.state.spaceLog ?? []
    let latest = log.last
    let previous = log.dropLast().last
    Panel("Space changes  /  restore evidence") {
      Text(pulse.book.freePrediction).foregroundStyle(ice)
      if let latest {
        let coverage = latest.accessGaps.map { $0 > 0 ? " · \($0) access or read issues" : "" } ?? ""
        Text("Last scan · " + latest.date.formatted() + (coverage.isEmpty && latest.partial ? " · incomplete" : coverage)).foregroundStyle(steel)
        if let previous, !latest.partial && !previous.partial {
          if let a = latest.free, let b = previous.free {
            Text("Free space since previous scan · " + capacity(Double(a-b)))
          }
          let groups = latest.groups.keys.filter { previous.groups[$0] != nil }
          let ranked = groups.sorted { delta($0,latest,previous) > delta($1,latest,previous) }
          ForEach(Array(ranked.prefix(5)),id:\.self) { group in
            let change = delta(group,latest,previous)
            HStack {
              Text(group).lineLimit(1).truncationMode(.middle)
              Spacer()
              Text(change > 0 ? "+" + capacity(Double(change)) : capacity(Double(change)))
                .foregroundStyle(change > 0 ? gold : ice)
            }
          }
        } else { Text("Two complete scans are needed to compare allocated space.") }
      }
      if let before = controls.state.trashFree, let free = pulse.reading.free {
        Text("Observed volume change since the last Trash move · " + capacity(free - Double(before)))
      }
      Text("Only comparable folders are ranked. Trash does not release space until emptied. Other apps also affect free space. Projects, backups and rollback bundles stay outside cleanup.").font(.caption).foregroundStyle(steel)
      if let m = controls.model {
        let journal = m.care.journal
        Text("Restore sample · " + (journal.testDate.map { $0.formatted() + " · " + (journal.testResult ?? "Unknown") } ?? "Unverified"))
        if m.refreshed.map({(0..<120).contains(Date().timeIntervalSince($0))}) == true, m.warning == nil {
          let jobs = m.active.filter { job in
            let words = Set(Conversation.words(job.name.lowercased()))
            return words.contains("backup") || words.contains("mirror")
          }
          Text("Possible backup jobs by name · \(jobs.count)")
          ForEach(jobs.prefix(5)) { job in
            Text(job.name + " · " + job.phase.rawValue + " · last exit " + (job.lastExit ?? "unknown"))
          }
        } else { Text("Backup job inventory unavailable or stale") }
        Text("Cloud upload · no independent confirmation from the local mirror")
        Button("Review backup tests"){ m.open(.shield) }
      }
    }
  }
  func delta(_ key:String,_ a:SpaceReading,_ b:SpaceReading)->Int64 {
    (a.groups[key] ?? 0) - (b.groups[key] ?? 0)
  }
}
