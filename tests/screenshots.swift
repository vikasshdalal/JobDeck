#if JOBDECK_SCREENSHOTS
  import SwiftUI
  import AppKit

  // Render real views from deterministic sample records. No app startup, accounts,
  // permissions, persistence, service workers or inventory are involved.
  @main struct Screenshots {
    @MainActor static func main() throws {
      let app = NSApplication.shared
      app.setActivationPolicy(.prohibited)
      let model = Dashboard()
      let now = Date()
      model.refreshed = now
      model.day.populateExample()
      model.refreshed = model.day.now
      model.sentinel.populateExample()
      model.pins = []
      model.jobs = [
        "Archive design exports", "Build documentation", "Check backup status",
        "Generate test report", "Index project notes", "Prepare weekly digest",
        "Render preview images", "Sync product catalog", "Update local cache",
      ].enumerated().map { i, name in
        let running = [0, 2, 4].contains(i)
        let stamp = String(format: "%02d:00", i * 2 + 4)
        return Job(
          id: "demo-\(i)", name: name, kind: "launchd", scope: "user", command: "/usr/bin/true",
          cwd: "", status: running ? "running" : i == 6 ? "disabled" : "scheduled",
          schedule: "Daily", scheduleData: Schedule(type: "daily", time: stamp), stdout: "",
          stderr: "", label: "example.\(i)", path: nil, lastExit: "0", pid: running ? 100 + i : nil,
          archivedAt: nil, managed: true, controllable: true, running: running, keepAlive: false,
          manualRun: false)
      }
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "yyyy-MM-dd"
      f.timeZone = TimeZone(identifier: "America/Toronto")
      for slot in 1...2 {
        let u = DailyUsage(
          records: slot * 42, incoming: slot * 9, outgoing: slot * 5, sent: slot * 4, capped: 0,
          used: slot * 8, limit: 120, contactLimit: 30, zone: "America/Toronto",
          day: f.string(from: now))
        model.communications.account[slot] = AccountHealth(
          slot: slot, contacts: slot * 3, ending: slot == 1 ? "0101" : "0102", away: "Off",
          connected: true, verified: true, running: true, paused: false, latency: 12, usage: u)
      }
      model.communications.queue = QueueHealth(
        armed: 0, count: 3, enabled: false, paused: true, tick: nil)
      model.pulse.reading = Readout(
        cpu: 17, memory: 48, free: 245e9, total: 512e9, swap: 0, down: 3.2e6, up: 421e3,
        temperature: 43, thermal: "Nominal")
      model.personal.digest = PersonalDigest(
        morning:"Clear · 12 °C. Three appointments left today. The next starts in 40 minutes. 12 unread · 3 reminders due. One overnight warning observed.",
        evening:"Three timed events ended. Two reminders completed. Two appointments tomorrow.",
        focus:"30 min from 10:20 AM · 3 items due · 1 recent alert",
        prep:"In 40 min · 30 min scheduled. Review the agenda and open commitments.",
        alert:["Two busy appointments overlap. Review your calendar."],
        next:model.day.plan?.next(model.day.now))
      model.care.journal.last = MachineCheck(
        crashes:["Video Editor":2],crashSources:2,
        resources:["Preview":[8,231],"Video Editor":[44,1700],"Music":[5,192]],
        battery:["health":96,"cycles":88,"charging":1])
      model.care.journal.points = [CarePoint(date:now,health:96,charge:72,plugged:1,cycles:88,
        latency:22,loss:0,signal:-56,noise:-91)]
      for (name, area) in [
        ("overview", Dashboard.Area.jobs), ("briefing", .nexus), ("studio", .nexus), ("mac-insights", .nexus), ("privacy-desk", .nexus), ("galaxy", .nexus), ("timeline", .nexus), ("operations", .nexus), ("shield", .nexus), ("intelligence", .nexus), ("sentinel", .security),
        ("whatsapp", .whatsapp), ("life", .nexus),
      ] {
        model.area = area
        model.panel = name == "operations" ? .operations : name == "shield" ? .shield : name == "studio" ? .studio : name == "intelligence" ? .personal : .brief
        if name == "mac-insights" {model.panel = .analysis}
        if name == "privacy-desk" {model.panel = .privacy}
        if name == "timeline" {
          model.panel = .timeline
          var history = [Moment]()
          for i in 1...48 {
            let stamp = now.addingTimeInterval(Double(i) * -1690.0)
            let source = i % 3 == 0 ? "System" : "Jobs"
            let message = source == "System" ? "Memory sample recorded" : "Build documentation finished"
            history.append(Moment(date: stamp, group: source, text: message, warning: i == 13))
          }
          model.pulse.book.events = history
        }
        if name == "galaxy" {model.panel = .devices}
        if name == "life" {
          model.panel = .personal
          model.day.populateExample(conflict:true)
          model.personal.tab = .life
          model.controls.state.deadlines = [
            LifeTask(title:"Review project outline",kind:.task,due:model.day.now.addingTimeInterval(3600),minutes:25),
            LifeTask(title:"Prepare design handoff",kind:.task,due:model.day.now.addingTimeInterval(14400),minutes:60),
            LifeTask(title:"Check subscription renewal",kind:.renewal,due:model.day.now.addingTimeInterval(18000),minutes:15)
          ]
        }
        let view = NSHostingView(
          rootView: Workspace(model: model).frame(width: 1280, height: 900).preferredColorScheme(
            .dark
          ).tint(ice))
        try capture(view, name: name)
        if name == "mac-insights" {model.panel = .analysis}
        if name == "privacy-desk" {model.panel = .privacy}
        if name == "timeline" {model.pulse.book.events=[]}
      }
      f.timeZone = TimeZone(identifier:"UTC")
      let rows = ["Design team","Project group","Reading club","Workshop"].enumerated().map { index, label in
        TurnReport.Row(id: String(index), label: label, score: 30, minutes: 220, pending: 2,
          questions: 1, incoming: 8, outgoing: 4, replies: 4, commitment: false,
          last: Int(now.timeIntervalSince1970)-864000, typical: 35, token: String(index),
          recent: index == 1 ? 2 : 0, prior: index == 1 ? 12 : 1, delayed: index == 0)
      }
      model.controls.state.reconnect = ["2":7]
      let radar = RadarDesk(model:model,hub:model.communications,controls:model.controls,slot:1,
        report:TurnReport(rows:rows, median:35,replies:16))
      var days = [Insights.Day]()
      for index in 0..<15 {
        let key = f.string(from:now.addingTimeInterval(-86400.0 * Double(index)))
        let observed = index == 0 ? 0 : 6
        let continued = index == 0 ? 0 : 4
        let day = Insights.Day(day:key,
          manual:3,scheduled:1,automation:4,imported:0,external:0,bridge:0,incoming:9,outgoing:8,
          other:0,attempts:8,verified:4,backoff:0,withheld:2,aborted:0,uncertain:0,drafts:2,
          edits:index == 2 ? 1:0,answered:index<7 ? 6:4,waitMinutes:120,later:4,observed:observed,continued:continued)
        days.append(day)
      }
      let insights = Insights(watchdog:.init(verified:0,gap:0,drops:0,continuous:nil,changes:[]),
        scheduleKnown:true,days:days,activity:[:],held:0,uncertain:0,paused:0,drafts:2,zone:"UTC")
      let review = VStack(alignment:.leading,spacing:16){
        Panel("Conversation desk  /  Radar"){radar}
        WeeklyCommunication(report:insights,usage:DailyUsage(records:42,incoming:9,outgoing:8,sent:4,capped:0,used:8,limit:120,contactLimit:30,zone:"UTC",day:f.string(from:now)))
      }.padding(24).frame(width:990).background(space).preferredColorScheme(.dark)
        .tint(ice).buttonStyle(ControlStyle(tint:ice))
      try capture(NSHostingView(rootView:review), name:"radar")
      let editor=WorkspaceApp(id:"sample.editor",name:"Editor",rect:CGRect(x:0,y:0,width:640,height:800))
      let terminal=WorkspaceApp(id:"sample.terminal",name:"Terminal",rect:nil)
      let workflow=WorkspaceFlow(id:UUID(uuidString:"ABCD1234-0000-0000-0000-000000000001")!,
        title:"Development workspace",apps:[editor,terminal],job:"demo-1")
      let followUp=WorkspaceFlow(id:UUID(uuidString:"ABCD5678-0000-0000-0000-000000000002")!,
        title:"Return to focus",trigger:.meeting,apps:[editor],service:.link)
      let desk=FlowDesk(center:model.controls,care:model.care,model:model)
      let flows=VStack(alignment:.leading,spacing:14){
        Panel("Operations  /  Workflow dependencies"){
          HStack(alignment:.top){desk.map(workflow);desk.map(followUp)}
        }
        Panel("Pocket  /  Connected tools"){
          PocketExchange(model:model,session:model.pulse.phone.session,controls:model.controls)
          HandoffStrip(session:model.pulse.phone.session)
        }
      }.padding(20).frame(width:960).background(space).preferredColorScheme(.dark).tint(ice)
      model.pulse.phone.session.morning=true
      model.pulse.phone.session.diagnostics=true
      model.pulse.phone.session.handoff=true
      model.pulse.phone.session.turns=["Pocket · jobs\n3 running · 1 exit issue","Mac · memory\n48% of memory in use"]
      try capture(NSHostingView(rootView:flows),name:"workflows")
      model.day.populateExample()
      f.timeZone = TimeZone(identifier:"America/Toronto")
      for slot in 1...2 {
        let u = DailyUsage(records:80,incoming:5,outgoing:6,sent:0,capped:0,used:8*slot,limit:120,contactLimit:30,zone:"America/Toronto",day:f.string(from:model.day.now))
        model.communications.account[slot] = AccountHealth(slot:slot,contacts:4,ending:"0101",away:"Off",connected:true,verified:true,running:true,paused:false,latency:12,usage:u)
      }
      model.panel = .horizon
      model.bookmark = HorizonBookmark(now:model.day.now.addingTimeInterval(-1200),until:model.day.now.addingTimeInterval(300),note:"Continue the design review",counts:HorizonCounts(unread:9,due:4,issues:0,meetings:3,left:222,deadlines:3))
      let horizon = Nexus(model:model,pulse:model.pulse,monitor:model.sentinel,hub:model.communications)
        .frame(width:1280,height:960).background(space).preferredColorScheme(.dark).tint(ice)
      try capture(NSHostingView(rootView:horizon),name:"horizon")
      model.bookmark=nil
      let pretend=model.day.now
      _=try FocusChange.start(25).apply(model,now:pretend)
      precondition(model.personal.focusUntil==pretend.addingTimeInterval(1500))
      _=try FocusChange.pause(pretend.addingTimeInterval(1500)).apply(model,now:pretend.addingTimeInterval(300))
      precondition(model.bookmark?.remaining==1200)
      _=try FocusChange.resume(pretend.addingTimeInterval(300)).apply(model,now:pretend.addingTimeInterval(600))
      precondition(model.bookmark==nil && model.personal.focusUntil==pretend.addingTimeInterval(1800))
      model.personal.focusUntil=nil
      model.pulse.book.history=(0..<4032).reversed().map { n -> Sample in
        let time=model.day.now.addingTimeInterval(-Double(n)*300)
        let hour=Calendar.current.component(.hour,from:time)
        let base=hour<8 ? 12 : hour<13 ? 22 : hour<16 ? 66:33
        let cpu=n%290<4 ? 91 : Double(base+n%11+(n>=2016 ? 8:0))
        return Sample(date:time,cpu:cpu,memory:43+Double(n%24),free:240e9+Double(n)*1e6)
      }
      for (section,name) in [(NexusPage.planner,"planner"),(.trends,"history"),(.redact,"redact")] {
        model.panel=section
        let page=Nexus(model:model,pulse:model.pulse,monitor:model.sentinel,hub:model.communications)
          .frame(width:1260,height:1040).background(space).preferredColorScheme(.dark).tint(ice)
        try capture(NSHostingView(rootView:page),name:name)
      }
      let sampleQueue=["Design team","Studio desk","Project group","Planning circle"].enumerated().map { index,name in
        TurnReport.Row(id:"sample-\(index)",label:name,score:50,minutes:[96,82,45,18][index],pending:index+1,questions:index%2,incoming:14,outgoing:11,replies:6,commitment:false,last:nil,typical:30+10*index,token:"sample-\(index)",recent:12,prior:10,delayed:false)
      }
      let queue=TriageView(model:model,controls:model.controls,day:model.day,report:TurnReport(rows:sampleQueue,median:32,replies:24),slot:1,stamp:model.day.now)
        .padding(26).frame(width:920).background(space).preferredColorScheme(.dark).tint(ice)
      try capture(NSHostingView(rootView:queue),name:"triage")
      let startup=LaunchSequence()
      startup.mode = .full
      startup.stage = .whatsapp
      startup.report.readings = [
        .system: .value("CPU 17% · RAM 48%", ""),
        .calendar: .value("3 upcoming", ""),
        .mail: .value("12 unread", ""),
        .reminders: .value("3 due", ""),
        .whatsapp: .accounts(model.communications.account,complete:true)
      ]
      startup.caption=startup.report[.whatsapp].spoken
      let launch=Boot(sequence:startup,reply:model.reply).frame(width:1240,height:820)
        .preferredColorScheme(.dark).tint(ice)
      try capture(NSHostingView(rootView:launch),name:"startup")
      let voice = VoiceReply(defaults: UserDefaults(suiteName: UUID().uuidString)!)
      voice.refresh()
      let settings = NSHostingView(rootView: AssistantVoiceSettings(reply: voice).background(space))
      try capture(settings, name: "voice")
    }
    @MainActor static func capture<Content: View>(_ view: NSHostingView<Content>, name: String)
      throws
    {
      view.appearance = NSAppearance(named: .darkAqua)
      view.frame = NSRect(origin: .zero, size: view.fittingSize)
      let window = NSWindow(
        contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.contentView = view
      window.appearance = view.appearance
      view.layoutSubtreeIfNeeded()
      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: bitmap)
      // A window capture can inherit the monitor's ICC profile and hardware name.
      guard let standard = bitmap.converting(to: .sRGB, renderingIntent: .default),
        let png = standard.representation(using: .png, properties: [:])
      else { throw CocoaError(.fileWriteUnknown) }
      try png.write(
        to: URL(fileURLWithPath: "docs/images/" + name + ".png"))
      window.contentView = nil
    }
  }
#endif
