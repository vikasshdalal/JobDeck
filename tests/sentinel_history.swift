// Run against the same state transitions used by the production monitor.
import Foundation
import CryptoKit
import AppKit
import AVFoundation

@main
struct CheckHistory {
  static func scan(
    _ marks: [String: String], _ ports: [String], full: Bool = true, firewall: String = "ok"
  ) -> SentinelScan {
    var rows = [
      SentinelFinding(
        id: "listeners", category: "Network", title: "Visible", status: "review", evidence: "test",
        advice: "", target: "", details: ports)
    ]
    if full {
      rows.append(
        SentinelFinding(
          id: "firewall", category: "Mac", title: "Firewall", status: firewall, evidence: "test",
          advice: "", target: "", details: []))
    }
    return SentinelScan(findings: rows, marks: marks, full: full)
  }
  @MainActor static func releaseChecks() throws {
    let cal = Calendar.current
    let now = cal.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 10))!
    func t(_ m: Int) -> Date { now.addingTimeInterval(Double(m) * 60) }
    let plan = DayPlan(
      meetings: [.init(slot: DateInterval(start: t(30), end: t(50)))], allDay: 0,
      range: cal.dateInterval(of: .day, for: now)!)
    let h = HorizonDay(now: now, plan: plan, start: 9, end: 12, tasks: [])
    let a = LifeTask(title: "Private task", kind: .task, due: t(90), minutes: 60)
    let b = LifeTask(title: "Bill", kind: .bill, due: t(120), minutes: 15)
    var s = PlanSettings()
    let sameDay = DayPlan(meetings:[.init(slot:DateInterval(start:t(30),end:t(60)))],allDay:0,range:plan.range)
    for split in [true,false] {
      var options = PlanSettings()
      options.split=split
      let view = HorizonDay(now:now,plan:sameDay,start:10,end:12,tasks:[a],settings:options)
      let shared = TaskPlan(tasks:[a],day:view,settings:options,learn:false)
      precondition(view.atRisk.contains(a.id) == !split && shared.risks == (split ? 0 : 1))
    }
    let batch=SkillBatch()
    let fake=batch.examples.map(\.expected)
    let scores=[0,7,14].flatMap { n in
      batch.evaluate(fake,comparison:nil,ms:1,memory:2,tokens:nil,now:now.addingTimeInterval(-Double(n)*86400))
    }
    precondition(SkillScore.qualified("Mail",scores,now:now))
    precondition(!SkillScore.qualified("Mail",Array(scores.prefix(5)),now:now))
    var unsafe=fake
    unsafe[batch.examples.firstIndex(where:{$0.refusal})!]="0"
    let bad=batch.evaluate(unsafe,comparison:nil,ms:2,memory:2,tokens:nil,now:now)
    precondition(!SkillScore.qualified("Mail",bad+scores,now:now))
    let episodes=Episode.group([Moment(date:now,group:"Jobs",text:"Repeated",warning:true),
      Moment(date:t(14),group:"Jobs",text:"Repeated",warning:true),Moment(date:t(45),group:"Jobs",text:"Repeated",warning:true)])
    precondition(episodes.count==2 && episodes.last?.count==2)
    print("8.0 shared planning, episode boundaries, held-out score gating and revocation passed")
    func planFor(_ learn: Bool = false) -> TaskPlan {
      TaskPlan(tasks: [a, b], day: h, settings: s, learn: learn)
    }
    s.strategy = .deadline
    let p = planFor()
    precondition(
      p.booked == 75 && p.items[0].blocks.count == 2 && p.items[0].blocks.last?.end == t(80))
    precondition(p.items[1].blocks.first?.start == t(85) && !p.brief.contains("Private"))
    s.budget = 45
    precondition(
      planFor().booked == 15 && planFor().items[0].risk
        && planFor().items[1].blocks.first?.start == now)
    s.budget = 120
    s.split = false
    precondition(planFor().items[0].blocks.count == 1 && planFor().items[0].risk)
    s.strategy = .short
    precondition(planFor().items.first?.id == b.id)
    s.pins = [a.id]
    s.energy = 1
    precondition(planFor().items.first?.id == a.id && planFor().booked == 15)
    s.effort[a.id] = 1
    s.deferred[b.id] = t(120)
    precondition(planFor().booked == 60)
    for _ in 0...9 { s.vote(.task, 1) }
    precondition(planFor(true).items[0].score - planFor().items[0].score == 15)
    s.prune([b], now: t(130))
    precondition(s.pins.isEmpty && s.deferred.isEmpty && s.effort.isEmpty)
    let absent = HorizonDay(now: now, plan: nil, start: 9, end: 12, tasks: [])
    precondition(TaskPlan(tasks: [a], day: absent, settings: s, learn: false).booked == 0)
    print(
      "A28–39 scoring, alternate schedules, budget, energy, split, buffers, risk, pins, deferrals and bounded adaptation passed"
    )
    let mapped: [DayCommand] = [
      .plan, .free(30), .overrun(15), .start(25), .pause, .resume, .changes, .risk, .load, .pace,
    ]
    precondition(DayCommand.examples.compactMap(DayCommand.parse) == mapped)
    precondition(DayCommand.parse("Meeting over around 15 minutes") == .overrun(15))
    precondition(DayCommand.parse("Cause focus") == nil)
    precondition(DayCommand.parse("start focus for twenty-five minutes") == (.start(25)))
    precondition(DayCommand.parse("start focus for 500 minutes") == (.invalid))
    precondition(
      DayCommand.parse("do not start focus") == nil
        && DayCommand.parse("pause focus then open Mail") == nil)
    let m = Dashboard()
    let until = Date().addingTimeInterval(300)
    m.personal.focusUntil = until
    guard let change = DayCommand.pause.action(m) else { fatalError("Missing approval") }
    precondition(m.bookmark == nil)
    _ = try FocusChange.pause(until).apply(m)
    precondition(m.bookmark != nil && m.personal.focusUntil == nil && change.allowed)
    do {
      _ = try FocusChange.pause(until).apply(m)
      fatalError("Stale request")
    } catch {}
    m.care.covered = true
    do {
      _ = try FocusChange.start(25).apply(m)
      fatalError("Concealed request")
    } catch {}
    m.care.covered = false
    print("V28–37 routing, spoken numbers, review, stale and concealed requests passed")
    var rows = [Sample]()
    for offset in [-1440, 0] {
      for minute in [0, 5, 10] {
        rows.append(Sample(date: t(minute + offset), cpu: 20, memory: 35, free: 30e9))
        rows.append(Sample(date: t(minute + offset + 60), cpu: 90, memory: 65, free: 25e9))
      }
    }
    let mh = MacHistory(rows, now: t(70), days: 7)
    precondition(
      mh.peak?.cpu == 90 && mh.sustained == 10 && mh.anomalies.count == 6 && mh.hours.count == 2)
    precondition(
      mh.suggested(h.gaps)?.0.start == now && mh.hours.first?.cpu == 20 && mh.hours.last?.cpu == 90)
    precondition(mh.csv().split(separator: "\n").count == 13 && !mh.csv().contains("Private"))
    let h1 = MacHistory(rows, now: t(70), days: 1)
    precondition(
      h1.previous.count > 0 && h1.memory != "—" && h1.storage != "—"
        && h1.change.contains("previously"))
    precondition(MacHistory([], now: now, days: 1).coverage == 0)
    print(
      "M28–39 sample boundaries, activity windows, load streaks, comparisons, trends, alerts and export passed"
    )
    let marker = "-----" + "BEGIN " + "PRIVATE" + " KEY-----"
    let phone = "(202) 555-0101"
    let checks: [(RedactedText.Kind, String)] = [
      (.email, "sample@example.org"), (.address, "14 Sample Street, Unit 4"), (.phone, phone),
      (.card, "0000 1111 2222 3333"), (.account, "Account number 12345678"),
      (.token, "Bearer " + "fictional-value"),
      (.key, marker + "\nplaceholder\n"), (.path, "~/Documents/Sample.txt"),
    ]
    for (kind, raw) in checks {
      let r = RedactedText.inspect(raw)
      precondition(
        r?.counts[kind] == 1 && r?.preview == "[" + kind.rawValue.uppercased() + "]",
        "Redaction " + kind.rawValue)
    }
    precondition(RedactedText.inspect(String(repeating: "a", count: 32769)) == nil)
    let masked = RedactedText.inspect("🌊\nBearer sample@example.org\nhello")
    precondition(masked?.preview == "🌊\n[TOKEN]\nhello")
    precondition(RedactedText.inspect("sample@\u{200b}example.org")?.preview == "[EMAIL]")
    print("S30–39 categories, overlapping Unicode spans, incomplete keys and size refusal passed")
    func row(_ id: String, _ minutes: Int, _ q: Int) -> TurnReport.Row {
      TurnReport.Row(
        id: id, label: "Private contact", score: 4, minutes: minutes, pending: 2, questions: q,
        incoming: 2, outgoing: 4, replies: 4, commitment: false, last: nil, typical: 20, token: id,
        recent: 3, prior: 3, delayed: false)
    }
    let data = TurnReport(
      rows: [row("A", 59, 1), row("B", 5, 0), row("C", 120, 1)], median: 20, replies: 12)
    var prefs = TriagePreferences()
    prefs.targets[1] = 60
    prefs.pinned.insert("1.B")
    prefs.snoozed["1.C"] = t(20)
    let queue = ReplyQueue(data, slot: 1, prefs: prefs, stamp: now, now: t(1))
    precondition(queue.active.first?.id == "1.B" && queue.backlog == 6 && queue.late == 1)
    precondition(
      queue.filtered(lateOnly: true, questions: true, sleeping: false).map(\.id) == ["1.A"])
    precondition(queue.active[0].typical.contains("20 min") && !queue.active[0].typical.contains("to median") && queue.asleep.count == 1)
    precondition(ReplyQueue(data, slot: 2, prefs: prefs, stamp: now, now: t(1)).asleep.isEmpty)
    precondition(ReplyQueue(data, slot: 1, prefs: prefs, stamp: now, now: t(20)).asleep.isEmpty)
    var held = row("C", 2, 0)
    held.needsOwner = true
    let owner = ReplyQueue(TurnReport(rows:[row("B",99,1),held],median:nil,replies:0),slot:1,prefs:prefs,stamp:now,now:t(1))
    precondition(owner.active.first?.id == "1.C")
    let allPages = Destination.allCases.flatMap(\.pages)
    precondition(Set(allPages) == Set(NexusPage.allCases) && allPages.count == NexusPage.allCases.count)
    var review = UseTrial(started:now)
    review.log(.personal,.accepted,at:now)
    review.log(.personal,.accepted,at:review.expiry)
    precondition(review.count(.personal,.accepted,week:0)==1 && review.buckets.count == 1)
    review.rate(slot:1,outcome:.excessive,at:now)
    review.rate(slot:2,outcome:.missed,at:now.addingTimeInterval(604800))
    review.rate(slot:2,outcome:.missed,at:review.expiry)
    precondition(review.ratings(slot:1,week:0) == ["Needless hold":1])
    precondition(review.ratings(slot:2,week:0).isEmpty && review.ratings(slot:2,week:1) == ["Missed hold":1])
    review.rate(slot:1,outcome:.excessive,at:now,undo:true)
    review.rate(slot:1,outcome:.excessive,at:now,undo:true)
    precondition(review.ratings(slot:1,week:0)["Needless hold"] == 0)
    let linked = WorkLead.grouped([.init(id:"a",title:"org/repo#25 Fix UI",source:"GitHub"),
      .init(id:"b",title:"Review https://github.com/org/repo/pull/25",source:"Mail")])
    precondition(linked.count == 1 && linked[0].source.contains("Mail"))
    let handoff = queue.handoff(shift: 5, perChat: 5)
    precondition(handoff.contains("1 left for later") && !handoff.contains("Private"))
    var state = try JSONDecoder().decode(
      ControlState.self, from: JSONEncoder().encode(ControlState()))
    state.planner = s
    state.triage = prefs
    let saved = try JSONEncoder().encode(state)
    let restored = try JSONDecoder().decode(ControlState.self, from: saved)
    precondition(restored.triage?.pinned == prefs.pinned && restored.planner?.budget == 120)
    print(
      "W26–35 target boundaries, snapshot age, estimates, priority, snooze expiry, account isolation, persistence and private handoff passed"
    )
  }

  static func horizonChecks() {
    var cal = Calendar.current
    let stamp = cal.date(from: DateComponents(year: 2026, month: 2, day: 12, hour: 10))!
    let range = cal.dateInterval(of: .day, for: stamp)!
    func time(_ m: Int) -> Date { stamp.addingTimeInterval(Double(m) * 60) }
    func event(_ a: Int, _ b: Int, _ busy: Bool = true) -> DayPlan.Meeting {
      .init(
        slot: DateInterval(start: time(a), end: time(b)), busy: busy, subject: "Private subject")
    }
    let plan = DayPlan(
      meetings: [event(30, 60), event(65, 90), event(70, 75), event(0, 30, false)], allDay: 1,
      range: range)
    let tasks = [
      LifeTask(title: "Private task", kind: .task, due: time(30), minutes: 25),
      LifeTask(title: "B", kind: .bill, due: time(55), minutes: 15),
      LifeTask(title: "C", kind: .task, due: time(-1), minutes: 5),
      LifeTask(title: "D", kind: .task, due: time(120), minutes: 120, completed: stamp),
    ]
    let day = HorizonDay(now: stamp, plan: plan, start: 9, end: 12, tasks: tasks)
    precondition(
      day.free == 65 && day.matches(25).count == 2 && day.fitsNow(1800) && !day.fitsNow(1801))
    precondition(day.overdue == 1 && day.deadlines.count == 3 && day.atRisk == [tasks[1].id])
    let a = day.simulate(day.meetings[0], extra: 10)!
    precondition(
      a.lost == 5 && a.conflicts == 1 && day.free == 65 && day.meetings[0].end == time(60))
    precondition(day.simulate(day.meetings[0], extra: 5)?.conflicts == 0)
    let other = HorizonDay(now: range.end, plan: plan, start: 9, end: 17, tasks: tasks)
    precondition(other.free == nil && other.atRisk.isEmpty && !other.fitsNow(120))
    let before = HorizonCounts(unread: 1, issues: 0, deadlines: 2)
    let mark = HorizonBookmark(
      now: stamp, until: time(15), note: String(repeating: "x", count: 210), counts: before)
    precondition(mark.remaining == 900 && mark.note.count == 180)
    precondition(
      HorizonBookmark(now: stamp, until: time(-1), note: "", counts: before).remaining == 0)
    let after = HorizonCounts(unread: 3, issues: nil, deadlines: 2)
    precondition(after.changes(from: mark.counts) == ["Unread mail  1 → 3", "Job issues  0 → —"])
    cal.timeZone = TimeZone(identifier: "UTC")!
    let utc = cal.date(from: DateComponents(year: 2026, month: 2, day: 12, hour: 12))!
    func quota(_ date: Date, _ checked: Date, _ paused: Bool = false) -> HorizonQuota? {
      let u = DailyUsage(
        records: 0, incoming: 0, outgoing: 0, sent: 0, capped: 0, used: 18, limit: 120,
        contactLimit: 30, zone: "UTC", day: "2026-02-12")
      let row = AccountHealth(
        slot: 1, contacts: 0, ending: "", away: "", connected: true, verified: true, running: true,
        paused: paused, latency: nil, usage: u)
      return HorizonQuota(row: row, checked: checked, now: date, book: RecordBook())
    }
    let q = quota(utc, utc)!
    precondition(
      q.allowance(reserve: 6) == "8 per hour" && q.allowance(reserve: 120) == "0 per hour")
    precondition(quota(utc, utc, true) == nil && quota(utc, utc.addingTimeInterval(-301)) == nil)
    let midnight = utc.addingTimeInterval(43200)
    precondition(quota(midnight, midnight) == nil)
    var r = Readout(cpu: 20, memory: 31, free: 48e9, thermal: "Nominal")
    let load = HorizonLoad(r, trace: [])
    precondition(!load.caution && HorizonLoad(Readout(), trace: []).caution)
    precondition(HorizonLoad(r, trace: Array(repeating: Readout(cpu: 81), count: 5)).caution)
    r.thermal = "Critical"
    precondition(HorizonLoad(r, trace: []).caution)
    let recap = HorizonReport(day: day, counts: after, load: load, quotas: [q]).recap
    precondition(
      recap.contains("102 AI attempts") && !recap.contains("Private")
        && recap.split(separator: " ").count < 100)
    print(
      "Horizon F1–F10 planning, simulation, bookmark, return, forecast, workload and recap passed")
  }

@MainActor static func homeChecks() throws {
    let now=Date(), token=String(repeating:"x",count:32)
    for bad in ["http://192.168.1.1:8123","https://example.org/path","https://x@example.org","https://example.org?token=example","https://example.org/#frag","ftp://example.org"] {
      precondition((try? HomeBridge(address:bad,secret:token))==nil)
    }
    _ = try HomeBridge(address:"https://example.org:8123",secret:token)
    let sample = """
    [{"entity_id":"light.lamp","state":"off","attributes":{"friendly_name":"Desk"}},
    {"entity_id":"switch.kasa","state":"on","attributes":{}},
    {"entity_id":"event.ring_motion","state":"2025-03-17T10:11:00.350+00:00","attributes":{"device_class":"motion"}},
    {"entity_id":"camera.ring","state":"idle","attributes":{"access_token":"fictional"}},
    {"entity_id":"sensor.usage","state":"2000","attributes":{"unit_of_measurement":"Wh","device_class":"energy"}},
    {"entity_id":"media_player.cast","state":"playing","attributes":{"media_title":"fictional"}},
    {"entity_id":"vacuum.robot","state":"cleaning","attributes":{}},
    {"entity_id":"sensor.ambient","state":"710","attributes":{"device_class":"carbon_dioxide"}},
    {"entity_id":"binary_sensor.window","state":"on","attributes":{"device_class":"window"}},
    {"entity_id":"lock.front","state":"unlocked","attributes":{}},
    {"entity_id":"light.lamp","state":"on"},
    {"entity_id":"sensor.bad","state":"nan","attributes":{"device_class":"battery"}}]
    """
    let rows=try HousePoint.decode(Data(sample.utf8))
    precondition(rows.count==9 && !String(describing:rows).contains("fictional"))
    let cameras=try HousePoint.decode(Data(sample.utf8),cameras:true).filter{$0.kind=="camera"}
    precondition(cameras.count==1 && !String(describing:cameras).contains("fictional"))
    let client=try HomeBridge(address:HomeBridge.local,secret:token)
    let request=try client.cameraRequest("camera.ring",still:false)
    precondition(request.url?.path=="/api/camera_proxy_stream/camera.ring" && request.url?.query==nil)
    precondition(request.value(forHTTPHeaderField:"Authorization")=="Bearer "+token)
    for invalid in ["light.desk","camera.bad/path","camera.x?a","camera."] {
      precondition((try? client.cameraRequest(invalid,still:true))==nil)
    }
    var packets=CameraPackets()
    let start=try packets.push(Data([45,45,255]))
    let part=try packets.push(Data([216,1,2,255]))
    let end=try packets.push(Data([217,45,45]))
    precondition(start==nil && part==nil && end==Data([255,216,1,2,255,217]))
    let (house,devices)=HomeConsole.example
    let stats=HabitatSummary(rows:devices)
    precondition(stats.on==1 && stats.off==1 && stats.open==1 && stats.closed==2 && stats.locked==1)
    precondition(stats.temperature?.hasSuffix("°C")==true)
    let thermostat=HousePoint.parse(["entity_id":"climate.sample","state":"heat","attributes":["current_temperature":20.5,"temperature":22.0]])!
    precondition(thermostat.number==20.5 && HomeCommand.options(thermostat).isEmpty)
    let binary=HousePoint.parse(["entity_id":"binary_sensor.lock","state":"on","attributes":["device_class":"lock"]])!
    precondition(binary.reading=="Unlocked" && HomeCommand.options(binary).isEmpty)
    let cover=HousePoint.parse(["entity_id":"cover.door","state":"open","attributes":["device_class":"garage"]])!
    precondition(cover.opening && cover.issue(now,minutes:120)=="Open" && HomeCommand.options(cover).isEmpty)
    let old=try JSONDecoder().decode(HomeZone.self,from:Data(#"{"id":"00000000-0000-0000-0000-000000000001","name":"Room","column":1,"floor":0,"row":2}"#.utf8))
    precondition(old.area.midX>0.49 && old.area.midY>0.8)
    var decoded=try JSONDecoder().decode(HomePreferences.self,from:JSONEncoder().encode(house))
    precondition(decoded.rooms==house.rooms && decoded.pins==house.pins)
    decoded.assign("sensor.study",to:decoded.rooms[1].id)
    precondition(decoded.pins?["sensor.study"]==nil)
    for angle in [-65.0,0,45] {
      let layout=HomeMap.Volumes(zones:house.rooms,size:CGSize(width:760,height:440),angle:angle,flat:angle==0,aspect:1.48)
      for zone in house.rooms {
        let corners=layout.corners(zone)
        precondition(HomeMap.Volumes.path(corners).contains(layout.position(zone,CGPoint(x:0.5,y:0.5))))
        precondition(corners.allSatisfy{ $0.x>=0 && $0.y>=0 && $0.x<=760 && $0.y<=440 })
      }
    }
    let context=CGContext(data:nil,width:400,height:300,bitsPerComponent:8,bytesPerRow:400,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
    context.setFillColor(gray:1,alpha:1);context.fill(CGRect(x:0,y:0,width:400,height:300))
    context.setStrokeColor(gray:0,alpha:1);context.setLineWidth(8);context.stroke(CGRect(x:40,y:180,width:160,height:90))
    let image=context.makeImage()!
    let rect=FloorReference.enclosed(image,at:CGPoint(x:0.25,y:0.22))
    precondition(rect != nil && abs(rect!.midX-0.3)<0.02 && abs(rect!.midY-0.25)<0.02)
    precondition(FloorReference.enclosed(image,at:CGPoint(x:0.8,y:0.8))==nil)
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:dir)}
    let ref=try FloorReference.save(image,in:dir)
    let loaded=try FloorReference.raster(ref.url(dir))
    precondition(loaded.width==400 && ref.load(dir)?.height==300)
    let file=dir.appendingPathComponent("drawing.pdf")
    var bounds=CGRect(x:0,y:0,width:400,height:300)
    let pdf=CGContext(file as CFURL,mediaBox:&bounds,nil)!
    pdf.beginPDFPage(nil)
    pdf.draw(image,in:bounds)
    pdf.endPDFPage()
    pdf.beginPDFPage(nil)
    pdf.endPDFPage()
    pdf.closePDF()
    let page=try FloorReference.raster(file)
    let box=FloorReference.enclosed(page,at:CGPoint(x:0.25,y:0.22))
    precondition(box != nil && abs(box!.midX-0.3)<0.025 && abs(box!.midY-0.25)<0.025)
    print("Habitat layout, local import, wall detection, pin migration, status, camera request and streaming packet checks passed")
    let by=Dictionary(uniqueKeysWithValues:rows.map{($0.id,$0)})
    precondition(by["event.ring_motion"]!.recentEvent(HousePoint.instant("2025-03-17T10:12:00Z")!))
    precondition(by["binary_sensor.window"]!.issue(now,minutes:20)=="Open")
    precondition(by["sensor.ambient"]!.isClimate)
    precondition(HomeCommand.options(by["lock.front"]!).isEmpty)
    precondition(HomeCommand.options(by["switch.kasa"]!).first?.service=="turn_off")
    precondition(HomeCommand.options(by["media_player.cast"]!).first?.service=="media_pause")
    var bot=by["vacuum.robot"]!
    let dock=HomeCommand.options(bot).last!
    bot.state="docked"
    precondition(dock.verifies(bot) && !dock.verifies(by["switch.kasa"]!))
    var meter=by["sensor.usage"]!
    var prefs=HomePreferences()
    prefs.meter=meter.id
    var log=HomeJournal()
    log.observe([meter],config:prefs,now:now)
    meter.state="2500"
    log.observe([meter],config:prefs,now:now.addingTimeInterval(30))
    precondition(log.delta==0.5)
    meter.state="100"
    log.observe([meter],config:prefs,now:now.addingTimeInterval(60))
    precondition(log.delta==0)
    var power=HousePoint(id:"sensor.washer",label:"Washer",kind:"power",state:"22",unit:"W")
    prefs.appliances[power.id]=10
    for i in 0..<6 {
      power.state = i<3 ? "22":"1"
      log.observe([power],config:prefs,now:now.addingTimeInterval(Double(90+i*30)))
    }
    precondition(log.events.count==1 && log.delta==nil)
    let zone=HomeZone(name:"Office")
    prefs.rooms=[zone];prefs.assigned[bot.id]=zone.id;prefs.office=zone.id
    prefs.remove(zone.id)
    precondition(prefs.assigned.isEmpty && prefs.office==nil)
    let service=HomeService(title:"Filter",due:now,interval:30)
    prefs.services=[service];prefs.complete(service.id,at:now)
    precondition(prefs.services[0].due>now)
    let packet=RoomPacket(room:"Study",date:now,items:[.init(label:"Desk",kind:"light",value:1)])
    let body=try PocketRequest(kind:.homeSnapshot,home:packet).packet()
    let parsed=try JSONDecoder().decode(PocketRequest.self,from:body.dropFirst(3))
    precondition(parsed.home?.valid(at:now)==true && !packet.valid(at:now.addingTimeInterval(61)))
    precondition(!RoomPacket(room:"Room",date:now,items:[.init(label:"X",kind:"camera",value:1)]).valid(at:now))
    let key=HubCredential(origin:HomeBridge.local,token:token)
    let restored=try key.client(for:HomeBridge.local+"/")
    precondition(restored.root.absoluteString==HomeBridge.local)
    precondition((try? key.client(for:"https://example.org"))==nil)
    precondition((try? key.client(for:"http://localhost:8123"))==nil)
    var layout=house
    layout.server=HomeBridge.local+"/"
    layout.devices=["sensor.spare"]
    layout.meter="sensor.garage"
    layout.appliances=["sensor.garage":20]
    layout.switchHub("http://localhost:8123")
    precondition(layout.assigned==house.assigned && layout.pins==house.pins)
    layout.switchHub("https://example.org")
    precondition(layout.assigned.isEmpty && layout.meter.isEmpty && layout.pins==nil)
    layout.switchHub(HomeBridge.local)
    precondition(layout.assigned==house.assigned && layout.pins==house.pins && layout.meter=="sensor.garage")
    precondition(layout.appliances["sensor.garage"]==20 && layout.savedIDs.contains("sensor.spare"))
    layout.rememberedHub=HomeBridge.local
    layout.autoReconnect=true
    let configFile=dir.appendingPathComponent("settings/v1.json")
    var first=ControlStore()
    var settings=try first.load(configFile)
    settings.dwelling=layout
    settings.rules=[.offline]
    try first.write(settings,to:configFile)
    let blob=try Data(contentsOf:configFile)
    precondition(!String(decoding:blob,as:UTF8.self).contains(token))
    var second=ControlStore()
    let reboot=try second.load(configFile)
    precondition(reboot.dwelling?.assigned==house.assigned && reboot.dwelling?.pins==house.pins && reboot.rules==[.offline])
    precondition(reboot.dwelling?.autoReconnect==true)
    settings.dwelling?.assign("sensor.spare",to:house.rooms[0].id)
    try first.write(settings,to:configFile)
    do {try second.write(reboot,to:configFile);preconditionFailure("stale writer accepted")}catch{}
    var newer=try JSONSerialization.jsonObject(with:blob) as! [String:Any]
    newer["futureSetting"]=true
    try JSONSerialization.data(withJSONObject:newer).write(to:configFile)
    var older=ControlStore()
    do {_=try older.load(configFile);preconditionFailure("unknown setting would be lost")}catch{}
    layout.switchHub("https://example.org")
    layout.remove(house.rooms[0].id)
    layout.switchHub(HomeBridge.local)
    precondition(!layout.assigned.values.contains(house.rooms[0].id))
    layout.forgetHubs()
    precondition(layout.savedIDs.isEmpty && layout.otherHubs==nil && layout.rememberedHub==nil && !layout.rooms.isEmpty)
    print("Settings relaunch, stale writer refusal, forward compatibility, hub isolation and credential scope passed")
    let station=HomeStation()
    precondition(!station.receive(packet))
    station.allowRoom()
    precondition(station.receive(packet) && !station.receive(packet) && !station.hasRoom(now.addingTimeInterval(301)))
    precondition(HomeCommand.options(HousePoint.apple(packet)[0]).isEmpty)
    station.disconnect()
    precondition(station.room==nil && !station.fresh(now))
    precondition(LocalDestination.resolve("open smart home") == .panel(.smartHome))
    print("Smart Home · source filtering, action boundaries, events, meters, maintenance, placement, snapshots and expiry passed")
  }

  @MainActor static func staffChecks() throws {
    let now=Date(), cal=Calendar.current
    let m=Dashboard(), center=m.controls
    let legacy=Thought(subject:"Fiction",relation:"owns",object:"Atlas")
    let row=try JSONDecoder().decode(Thought.self,from:JSONEncoder().encode(legacy))
    precondition(row.visible(now,recall:true))
    precondition(center.remember(row))
    var item=Thought(subject:"Atlas",relation:"uses",object:"Outline",fromKind:.project,toKind:.document,
      source:"Owner",expires:now.addingTimeInterval(3600),access:.map)
    precondition(center.remember(item))
    precondition(!(center.recall("remembered atlas") ?? "").contains("Outline"))
    precondition(Thought.trail(center.state.memories,from:"fiction",at:now).count==2)
    item.access = .suspended
    precondition(center.remember(item,editing:true))
    precondition(Thought.trail(center.state.memories,from:"fiction",at:now).count==1)
    item.access = .local
    precondition(center.remember(item,editing:true))
    precondition(center.recall("remembered atlas")?.contains("Outline")==true)
    center.expireChief(now:now.addingTimeInterval(3601))
    precondition(center.state.memories.count==1 && !center.remember(item,editing:true))
    let range=cal.dateInterval(of:.day,for:now)!
    let start=cal.date(bySettingHour:9,minute:0,second:0,of:now)!
    let task=LifeTask(title:"Imaginary deadline",kind:.task,due:start.addingTimeInterval(3600),minutes:30)
    let source=DayPlan(meetings:[],allDay:0,range:range)
    let h=HorizonDay(now:start,plan:source,start:9,end:17,tasks:[task])
    let what=StaffScenario(minutes:60,delay:0,storageGB:15,watts:500)
    let predicted=what.projection(h,tasks:[task],options:PlanSettings(),learn:false)
    precondition(predicted?.0==60 && h.free==480 && h.plan?.meetings.isEmpty==true)
    precondition(what.energy==0.5 && what.remaining(12e9) == -3 && what.remaining(nil)==nil)
    let missing=HorizonDay(now:start,plan:nil,start:9,end:17,tasks:[])
    precondition(what.projection(missing,tasks:[],options:PlanSettings(),learn:false)==nil)
    let goal=StaffGoal(title:"Private goal",period:.annual,due:now,tasks:[task.id])
    precondition(goal.progress([]).missing==1 && !goal.progress([]).complete)
    precondition(goal.progress([task]).next?.id==task.id)
    var done=task
    done.completed=now
    precondition(goal.progress([done]).complete)
    let saved=DailyIntent(date:now,planned:[task.id])
    precondition(saved.review([done],now:now).contains("1 of 1") && saved.review([],now:now).contains("1 unlinked"))
    center.revise{$0.today=saved;$0.goals=[goal]}
    center.state.deadlines=[task]
    let brief=StaffBrief(m,now:now)
    precondition(brief.signals.count==5 && brief.alerts.contains{$0.role == .planning})
    precondition(brief.signals.contains{$0.role == .home && !$0.missing.isEmpty})
    for query in ["morning plan","goal progress","evening review","what needs attention"]+StaffRole.allCases.map({$0.rawValue+" advisor"}) {
      let speech=m.staffAnswer(query)?.speech ?? ""
      precondition(!speech.isEmpty && !speech.contains(task.title) && !speech.contains(goal.title))
    }
    precondition(m.staffAnswer("start focus")==nil && LocalDestination.resolve("open chief of staff") == .panel(.chief))
    func signal(_ role:StaffRole,_ level:Int,_ gap:String="")->StaffSignal {
      StaffSignal(role:role,priority:level,advice:"Private",evidence:"Private",missing:gap)
    }
    let active=[signal(.work,81),signal(.planning,75),signal(.communication,80)]
    precondition(StaffPoll(active,cloud:false).route == .local)
    precondition(StaffPoll(Array(active.prefix(2)),cloud:true).route == .local)
    precondition(StaffPoll(active+[signal(.security,100)],cloud:true).route == .rules)
    precondition(StaffPoll(active+[signal(.home,80,"Missing")],cloud:true).route == .rules)
    let poll=StaffPoll(active,cloud:true)
    precondition(poll.route == .cloud && !poll.prompt.contains("Private") && poll.select("WORK") == .work)
    precondition(poll.select("high")==nil && poll.select("planning")==nil && poll.select("open Mail")==nil && poll.select("security")==nil)
    center.revise{$0.permitCloud=true}
    precondition(!center.staffCloud)
    center.set(.offline,false)
    precondition(center.staffCloud)
    center.set(.offline,true)
    precondition(!center.staffCloud && !center.staff.permitCloud)
    let sample=SkillBatch()
    var output=sample.examples.map(\.expected)
    output[sample.examples.firstIndex{$0.skill=="Mail" && !$0.refusal}!]="wrong"
    let scores=sample.evaluate(output,comparison:nil,ms:1,memory:1,tokens:nil,now:now)
    precondition(SkillBatch.retries(scores,at:now)==["Mail"])
    let batch=SkillBatch(retry:Set(scores.map(\.skill)))
    precondition(batch.examples.count==16 && batch.examples.allSatisfy{$0.question.count<=220})
    precondition(SkillBatch.retries(batch.evaluate(batch.examples.map(\.expected),comparison:nil,ms:1,memory:1,tokens:nil,now:now),at:now).isEmpty)
    let uses=(1...3).map{ Habit(action:NexusPage.planner.rawValue,hour:cal.date(byAdding:.day,value: -$0,to:start)!) }
    precondition(Habit.patterns(uses).count==1 && Habit.patterns([uses[0],uses[0],uses[0]]).isEmpty)
    precondition(Habit.recent(uses,now:cal.date(byAdding:.day,value:30,to:start)!).isEmpty)
    var prefs=ChiefState()
    prefs.rules=[StaffRule(page:NexusPage.planner.rawValue,hour:9)]
    prefs.history=uses
    precondition(prefs.due(start) != nil)
    prefs.rules[0].handled=start
    precondition(prefs.due(start)==nil)
    let state=try JSONDecoder().decode(ControlState.self,from:JSONEncoder().encode(center.state))
    precondition(state.chief?.goals.first?.id==goal.id && state.chief?.today?.planned==[task.id])
    print("Chief of Staff N1–N12 · scope, expiry, roles, scenarios, routing, challenges, prompts, goals and reviews passed")
  }

  @MainActor static func flightChecks() throws {
    let m=Dashboard(), now=Date()
    m.controls.model=m
    m.flight.model=m
    let cal=Calendar.current
    precondition(LocalDestination.resolve("open flight deck") == .panel(.flight))
    precondition(FlightStatus.likelyCall(approved:true,app:true,media:true,calendar:false,foreground:true))
    precondition(!FlightStatus.likelyCall(approved:false,app:true,media:true,calendar:true,foreground:true))
    precondition(!FlightStatus.likelyCall(approved:true,app:true,media:false,calendar:true,foreground:true))
    precondition(!FlightStatus.likelyCall(approved:true,app:true,media:true,calendar:false,foreground:false))
    precondition(FlightStatus.hold(.focus,enabled:true,priority:false))
    precondition(!FlightStatus.hold(.call,enabled:true,priority:true))
    precondition(!FlightStatus.hold(.meeting,enabled:false,priority:false))
    precondition(FlightStatus.availability(call:false,focus:false,busy:false,travel:false,away:false,known:false) == .unknown)
    precondition(FlightStatus.availability(call:false,focus:false,busy:false,travel:true,away:false,known:true) == .travel)
    precondition(FlightStatus.extra(weather:"Snow · 2 °C",enabled:true)==20)
    precondition(FlightStatus.extra(weather:"Rain or drizzle",enabled:false)==0)
    precondition(FlightStatus.degraded(loss:20,latency:nil,age:60))
    precondition(!FlightStatus.degraded(loss:20,latency:nil,age:400))
    let morning=cal.date(bySettingHour:9,minute:0,second:0,of:now)!
    let night=FlightStatus.night(at:morning)
    precondition(night.contains(cal.date(bySettingHour:2,minute:5,second:0,of:morning)!) && !night.contains(morning))
    let item=LifeTask(title:"Fictional secret title",kind:.warranty,due:now.addingTimeInterval(7200),minutes:30)
    m.controls.state.deadlines=[item]
    let session=m.pulse.phone.session
    session.shareTask(item.id,model:m)
    precondition(session.turns.isEmpty)
    session.handoff=true
    session.shareTask(item.id,model:m)
    precondition(session.taskID==item.id && !session.turns.joined().contains(item.title))
    precondition(session.question("resume task",model:m,fromPhone:true) != nil && session.returnRequested)
    precondition(m.controls.state.deadlines?.first?.completed==nil)
    session.update(now:now.addingTimeInterval(305))
    precondition(session.taskID==nil && !session.returnRequested && session.turns.isEmpty)
    var email=PersonalText(name:"Example",body:"Please review the outline",kind:.mail,replied:false)
    precondition(PersonalText.leads([email]).first?.tags.contains("Needs reply")==true)
    email.replied=true
    precondition(PersonalText.leads([email]).isEmpty)
    precondition(FlightPin("bad","99,12")==nil && FlightPin("zone","5,6") != nil)
    precondition(FlightGlobe.project(0,0,center:0,tilt:0)==CGPoint.zero)
    precondition(FlightGlobe.project(0,180,center:0,tilt:0)==nil)
    let v=HomeMap.Volumes(zones:[],size:CGSize(width:500,height:250),angle:30,flat:false)
    precondition(v.at(0,0,0.2).y<v.at(0,0,0).y)
    let rows=FlightEvent.forecast(now:now,end:now.addingTimeInterval(86400),jobs:[],plans:[],tasks:[item],goals:[],services:[],routines:[],flows:[])
    precondition(rows.count==1 && rows.first?.source=="Warranty")
    precondition(FlightEvent.episode(rows,around:now,minutes:10).isEmpty)
    precondition(FlightEvent.episode(rows,around:item.due,minutes:5).count==1)
    m.flight.record("Example trace",group:"Network")
    precondition(m.recentEvents.contains{$0.title=="Example trace"})
    precondition(m.nodes(activity:true,now:now).contains{$0.id=="Inference"})
    precondition(m.nodes(activity:false,now:now).contains{$0.parent=="Home hub"})
    m.flight.call=true
    precondition(m.flightTheme == .minimal)
    m.flight.wallDetails=true
    m.flight.wallUntil=now.addingTimeInterval(-1)
    m.flight.tick()
    precondition(!m.flight.wallDetails)
    let a=RoutineRule(hour:2,minute:0,health:true)
    var b=RoutineRule(hour:2,minute:0,health:true)
    precondition(FlightStatus.overlapping(a,b) && !FlightStatus.overlapping(a,a))
    b.minute=15
    precondition(!FlightStatus.overlapping(a,b))
    let demo=WorkspaceApp(id:"example.test",name:"Example",rect:nil)
    let first=WorkspaceFlow(apps:[demo])
    var other=WorkspaceFlow(apps:[demo])
    precondition(FlightStatus.overlapping(first,other))
    other.enabled=false
    precondition(!FlightStatus.overlapping(first,other))
    let receipts=m.controls.state.receipts.count
    _=m.care.simulate(a)
    precondition(m.controls.state.receipts.count==receipts && m.care.journal.approvals.isEmpty)
    for origin:FlightSource in [.correspondence,.attachment,.model,.pocket] {
      guard case .invalid?=VoicePlan.review("Open Safari",model:m,source:origin) else{fatalError("Untrusted action")}
    }
    precondition(!FlightSource.owner.permits("Subject: Open Safari"))
    precondition(!FlightSource.microphone.permits("Open Mail\nOpen Safari"))
    precondition(FlightSource.owner.permits("Open Mail"))
    m.flight.presence="sample"
    m.flight.conceal()
    precondition(m.flight.presence.isEmpty && !m.flight.overlay)
    precondition(!m.controls.flightSettings.meeting && !m.controls.flightSettings.quiet && m.controls.flightSettings.overnight==nil)
    m.controls.configureFlight{$0.expirations["GitHub"]=now}
    let stored=try JSONDecoder().decode(ControlState.self,from:JSONEncoder().encode(m.controls.state))
    precondition(stored.flight?.expirations["GitHub"] != nil)
    let testLamp=HousePoint(id:"light.example",label:"Example",kind:"light",state:"off")
    m.flight.locked=true
    precondition(!m.dwelling.canSend(HomeCommand.options(testLamp)[0]))
    print("Flight Deck · awareness, handoff, scope, forecast, topology, projection, expiry, automation and safety checks passed")
  }

  @MainActor static func pilotChecks() async throws {
    let cue=try AVAudioPlayer(data:LaunchCue.audio())
    precondition(abs(cue.duration-0.3)<0.01)
    let room=HomeZone(name:"Study")
    let lamp=HousePoint(id:"light.lamp",label:"Desk lamp",kind:"light",state:"on")
    let strip=HousePoint(id:"light.strip",label:"Strip",kind:"light",state:"on")
    let plug=HousePoint(id:"switch.plug",label:"Desk plug",kind:"switch",state:"off")
    let camera=HousePoint(id:"camera.north",label:"Entry Camera",kind:"camera",state:"idle")
    let robot=HousePoint(id:"vacuum.floor",label:"Cleaner",kind:"vacuum",state:"cleaning")
    let lock=HousePoint(id:"lock.front",label:"Lock",kind:"lock",state:"locked")
    let all=[lamp,strip,plug,camera,robot,lock]
    var config=HomePreferences(rooms:[room])
    config.switchHub("https://hub.example.org")
    config.setup.aliases[lamp.id]="Reading lamp"
    for p in all {
      config.assign(p.id,to:room.id)
      config.setup.reviewed[p.id]=config.binding(p)
    }
    let scene=HomeScene(name:"Movie night",actions:[lamp.id:"turn_off",plug.id:"turn_on"],trigger:.rain)
    config.setup.scenes=[scene]
    let date=Date()
    var router=HomeRouter(config:config,rows:all,session:UUID(),now:date)
    let grants=config.setup.reviewed
    let matched=try router.proposal(HomeIntent.parse("Please turn the reading lamp off.")!)
    precondition(matched.direct(grants,microphone:true) && !matched.direct(grants,microphone:false))
    let group=try router.proposal(HomeIntent.parse("Can you turn off the study lights please?")!)
    precondition(group.changes.count==2 && group.direct(grants,microphone:true))
    precondition(!group.direct([lamp.id:config.binding(lamp)],microphone:true))
    var simulated=Dictionary(uniqueKeysWithValues:all.map{($0.id,$0)})
    var sends=0
    var verified=0
    try await group.apply(valid:{_ in true},read:{simulated[$0.id]!},send:{
      sends+=1; simulated[$0.point.id]?.state=$0.expected
    },verified:{verified+=1})
    precondition(sends==2 && verified==2)
    do {
      try await group.apply(valid:{_ in true},read:{simulated[$0.id]!},send:{_ in fatalError("stale request")},verified:{})
      fatalError("Stale snapshot accepted")
    } catch is CancellationError {}
    var approved=true
    do {
      try await group.apply(valid:{_ in approved},read:{approved=false;return $0},send:{_ in fatalError("revoked request")},verified:{})
      fatalError("Revoked permission accepted")
    } catch is CancellationError {}
    do {
      try await group.apply(valid:{_ in true},read:{$0},send:{_ in sends+=1},verified:{fatalError("false verification")})
      fatalError("Missing verification")
    } catch is CancellationError {}
    precondition(sends==3)
    let power=try router.proposal(.power("desk plug",true))
    precondition(!power.direct(grants,microphone:true))
    let view=try router.proposal(HomeIntent.parse("Show me the entry camera")!)
    precondition(view.camera==camera && !view.direct(grants,microphone:true))
    let dock=try router.proposal(HomeIntent.parse("Send the robot back to its dock")!)
    precondition(dock.changes.first?.service=="return_to_base" && !dock.direct(grants,microphone:true))
    let movie=try router.proposal(HomeIntent.parse("Run scene movie night")!)
    precondition(movie.changes.count==2 && !movie.direct(grants,microphone:true))
    precondition((try? router.proposal(.power("lock",true)))==nil)
    precondition((try? router.proposal(.power("lamp and unlock door",true)))==nil)
    precondition(HomeIntent.parse("Do not turn off the desk lamp")==nil)
    precondition(HomeIntent.parse("pause my focus")==nil)
    router.recall=HomeRecall(targets:group.bindings,expiry:date.addingTimeInterval(25))
    let follow=try router.proposal(HomeIntent.parse("Turn those off too")!)
    precondition(follow.bindings==group.bindings)
    router.now=date.addingTimeInterval(26)
    precondition((try? router.proposal(.power("those",false)))==nil)
    config.setup.aliases[strip.id]="Reading lamp"
    let ambiguous=HomeRouter(config:config,rows:all,session:UUID())
    precondition((try? ambiguous.proposal(.power("reading lamp",false)))==nil)
    config.switchHub("https://other.example.org")
    precondition(config.setup.scenes.isEmpty && config.setup.reviewed.isEmpty)
    config=try JSONDecoder().decode(HomePreferences.self,from:JSONEncoder().encode(config))
    config.switchHub("https://hub.example.org")
    precondition(config.setup.scenes==[scene] && config.setup.reviewed==grants)
    let raw=Data(#"[{"entity_id":"light.lamp","state":"on"},{"entity_id":"sensor.aux","state":"34.5"},{"entity_id":"sensor.private","state":"some text"},{"entity_id":"script.test","state":"off"}]"#.utf8)
    let discovery=try HomeCatalog.decode(raw,extras:[])
    precondition(discovery.points.count==1 && discovery.candidates.count==1 && discovery.omitted["script"]==1)
    let imported=try HomeCatalog.decode(raw,extras:["sensor.aux"])
    precondition(imported.points.count==2 && imported.points.contains{$0.kind=="custom" && HomeCommand.options($0).isEmpty})
    let weather=HousePoint(id:"weather.test",label:"Outside",kind:"weather",state:"rainy")
    let occupancy=HousePoint(id:"binary_sensor.room",label:"Room",kind:"occupancy",state:"off")
    var meter=HousePoint(id:"sensor.draw",label:"Power",kind:"power",state:"100",unit:"W")
    config.assign(meter.id,to:room.id)
    config.assign(occupancy.id,to:room.id)
    config.tariff=0.2
    var history=HomeInsights()
    for i in 0...7 {
      if i>=6 {meter.state="400"}
      history.observe([meter,weather,occupancy],config:config,now:date.addingTimeInterval(Double(i)*30),meeting:false,away:false)
    }
    precondition(history.costs.count==1 && history.alerts.count==2 && history.suggested.contains(scene.id))
    history.suggested=[]
    history.observe([meter,weather],config:config,now:date.addingTimeInterval(240),meeting:false,away:false)
    precondition(history.suggested.isEmpty)
    history.observe([meter],config:config,now:date.addingTimeInterval(500),meeting:false,away:false)
    precondition(history.costs.isEmpty && history.alerts.isEmpty)
    var rule=scene
    rule.trigger = .vacant
    rule.room=room.id
    precondition(rule.matches([occupancy],config:config,now:date,meeting:false))
    precondition(!rule.matches([],config:config,now:date,meeting:false))
    rule.trigger = .meeting
    precondition(rule.matches([],config:config,now:date,meeting:true))
    rule.trigger = .time
    rule.minute=Calendar.current.component(.hour,from:date)*60+Calendar.current.component(.minute,from:date)
    precondition(rule.matches([],config:config,now:date,meeting:false))
    print("Pilot voice, exact targets, grants, scene conditions, power trends, discovery, isolation and launch audio passed.")
  }
  @MainActor static func cleanChecks() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let home = base.appendingPathComponent("Home")
    let folder = home.appendingPathComponent("Library/Caches/pip/http-v2/a/b")
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:base)}
    let src = base.appendingPathComponent("fixture")
    try Data(repeating:77,count:270000).write(to:src)
    try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-86400*50)],ofItemAtPath:src.path)
    for index in 0..<1025 {
      try fm.copyItem(at:src,to:folder.appendingPathComponent(String(format:"%056x.body",index)))
    }
    let unknown = folder.appendingPathComponent("unknown.body")
    try fm.copyItem(at:src,to:unknown)
    let installer = home.appendingPathComponent("Downloads/keep.dmg")
    try fm.createDirectory(at:installer.deletingLastPathComponent(),withIntermediateDirectories:true)
    try fm.copyItem(at:src,to:installer)
    let room = ControlRoom()
    room.fixtureHome = home
    room.survey = DeepClean.scan(home:home)
    let scan = room.survey.id
    let selected = room.survey.items.filter {room.survey.recommended.contains($0.id)}
    precondition(selected.count == 1025)
    room.clean(selected,permanently:true,scanID:scan)
    precondition(!room.moving)
    room.set(.files,true)
    room.clean(selected,permanently:true,scanID:UUID())
    precondition(!room.moving)
    room.clean(room.survey.items,permanently:true,scanID:scan)
    precondition(!room.moving)
    room.clean(selected,permanently:true,scanID:scan)
    room.stopCleanup()
    while room.moving {await Task.yield()}
    precondition(room.cleanupReport?.count == 0)
    try Data("changed".utf8).write(to:selected[0].url)
    let alias = folder.appendingPathComponent("other-link")
    try fm.linkItem(at:selected[1].url,to:alias)
    let lock = open(selected[2].path,O_RDONLY)
    precondition(lock >= 0 && flock(lock,LOCK_EX|LOCK_NB) == 0)
    defer {close(lock)}
    room.clean(selected,permanently:true,scanID:scan)
    while room.moving {try await Task.sleep(for:.milliseconds(5))}
    precondition(room.cleanupReport?.count == 1022 && room.survey.items.count == 5)
    precondition(room.cleanupReport?.skipped.values.reduce(0,+) == 3)
    precondition(room.state.bin.isEmpty && room.state.batches.isEmpty)
    for path in [unknown,installer,selected[0].url,selected[1].url,selected[2].url] {
      precondition(fm.fileExists(atPath:path.path))
    }
    let prefs = base.appendingPathComponent("controls/v1.json")
    var store = ControlStore()
    var state = try store.load(prefs)
    state.bin = selected.map{ BinReceipt(original:$0,moved:$0) }
    state.batches = [1025]
    try store.write(state,to:prefs)
    var reloaded = ControlStore()
    let loaded = try reloaded.load(prefs)
    precondition(loaded.batches == [1025] && loaded.bin.count == 1025)
    print("Storage end-to-end checks passed for 1,025 caches, cancellation, stale selections, lock and link refusal, and recovery reload.")
  }

  @MainActor static func main() async throws {
    try await cleanChecks()
    do {
      precondition(RecapIntent.parse("WhatsApp quota summary") == nil)
      precondition(RecapIntent.parse("Summarize my day") == nil)
      precondition(RecapIntent.parse("Summarize WhatsApp")?.window == .day)
      precondition(RecapIntent.parse("What did my assistant say on WhatsApp?")?.filter == .assistant)
      precondition(RecapIntent.parse("Catch me up on Whats App today.")?.window == .today)
      let match = RecapIntent.parse("Summarise my WhatsApp conversation with Test Group for the last 7 days")
      precondition(match?.name == "test group" && match?.window == .week)
      let fixture = #"{"start":1,"end":9,"rows":[{"id":"a","label":"Sample Group","digest":"Private sample","incoming":1,"outgoing":1,"assistant":1,"pending":0,"owner":false,"commitments":1,"topics":["Plans"],"highlights":[{"role":"Assistant","at":6,"question":false,"commitment":true,"text":"Private sample"}],"replies":[]}]}"#
      let rows = try JSONDecoder().decode(RecapReport.self, from: Data(fixture.utf8)).rows
      precondition(rows[0].matches(.assistant,"group") && rows[0].matches(.promises,""))
      precondition(!rows[0].matches(.review,"") && !rows[0].matches(.all,"someone else"))
      let words = RecapReport.summary(rows)
      precondition(words.contains("1 verified assistant message") && !words.contains("Private") && !words.contains("Sample"))
    }
    try flightChecks()
    try staffChecks()
    try homeChecks()
    try await pilotChecks()
    try releaseChecks()
    horizonChecks()
    do {
      let domain=UUID().uuidString
      let settings=UserDefaults(suiteName:domain)!
      defer { settings.removePersistentDomain(forName:domain) }
      precondition(CalendarAudio.policy(settings) == .quiet)
      settings.set(CalendarAudio.narrate.rawValue,forKey:CalendarAudio.key)
      precondition(CalendarAudio.policy(settings) == .narrate)
      settings.set("invalid",forKey:CalendarAudio.key)
      precondition(CalendarAudio.policy(settings) == .quiet)
      let silent=LaunchSequence(settings:settings)
      precondition(silent.mode == .visual && silent.visible)
      settings.set(LaunchVoice.full.rawValue,forKey:LaunchVoice.key)
      let launch=LaunchSequence(settings:settings)
      let demo=Dashboard()
      launch.start(demo)
      precondition(launch.mode == .full && demo.personal.launching)
      launch.mute()
      precondition(launch.visible && launch.mode == .visual)
      launch.skip()
      launch.start(demo)
      precondition(!launch.visible && !demo.personal.launching && !demo.reply.talking)
      precondition(LaunchSequence(settings:settings).mode == .full)
      settings.set(false,forKey:"studio.boot")
      precondition(!LaunchSequence(settings:settings).visible)
      let unknown=LaunchReading.personal(.inbox,enabled:true,loading:false,note:"private error",count:4)
      precondition(unknown == .unavailable)
      precondition(LaunchReading.personal(.inbox,enabled:false,loading:false,note:nil,count:44) == .off)
      precondition(LaunchReading.personal(.calendar,enabled:true,loading:true,note:nil,count:3) == .pending)
      precondition(LaunchReading.personal(.inbox,enabled:true,loading:false,note:"Open Apple Mail",count:nil).detail=="Mail is closed")
      let stale=DailyUsage(records:0,incoming:0,outgoing:0,sent:0,capped:0,used:1,limit:100,contactLimit:30,zone:"UTC",day:"2001-01-01")
      let account=AccountHealth(slot:1,contacts:77,ending:"SECRET",away:"SECRET",connected:true,verified:true,running:true,paused:false,latency:nil,usage:stale)
      let row=LaunchReading.accounts([1:account],complete:true,partial:true)
      precondition(row.state == .attention && !row.spoken.contains("99") && !row.spoken.contains("SECRET"))
      precondition(LaunchReading.accounts([:],complete:false) == .pending)
      precondition(LaunchReading.accounts([:],complete:true) == .unavailable)
      var report=LaunchReport()
      for source in LaunchSource.allCases { report.readings[source] = .value("Ready","Ready.") }
      report.unread=1;report.jobIssues=2
      report.readings[.mail] = .personal(.inbox,enabled:true,loading:false,note:nil,count:1)
      report.readings[.sentinel] = .pending
      let summary=report.summary(now:.now)
      precondition(report.narration(.mail)=="Checking Apple Mail. 1 unread email.")
      precondition(summary.contains("2 jobs need review") && summary.contains("1 check is still updating"))
      demo.warning="SECRET"
      let safe=LaunchReport.current(demo,since:Date())
      precondition(safe[.jobs] == .unavailable && !safe.summary(now:.now).contains("SECRET"))
      print("Startup sources, stale quota, summary, privacy, mute, skip and single launch passed")
    }
    do {
      let anchor=Calendar.current.date(bySettingHour:8,minute:0,second:0,of:Date())!
      let before=anchor.addingTimeInterval(-20)
      let after=anchor.addingTimeInterval(10)
      let app=WorkspaceApp(id:"sample",name:"Sample",rect:nil)
      var flow=WorkspaceFlow(apps:[app],approved:before)
      precondition(flow.due(now:after,ended:nil) && !flow.due(now:anchor.addingTimeInterval(3600),ended:nil))
      precondition(flow.matches([app]) && !flow.matches([]))
      flow.attempted=after
      precondition(!flow.due(now:after,ended:nil))
      let meeting=DayPlan.Meeting(slot:DateInterval(start:before,end:anchor))
      var plan=DayPlan(meetings:[meeting],allDay:0,range:Calendar.current.dateInterval(of:.day,for:anchor)!)
      precondition(WorkspaceFlow.ended(anchor,last:before,now:after,plan:plan)==anchor)
      precondition(WorkspaceFlow.ended(anchor,last:before,now:after,plan:nil)==nil)
      plan.meetings.append(.init(slot:DateInterval(start:anchor,duration:600)))
      precondition(WorkspaceFlow.ended(anchor,last:before,now:after,plan:plan)==nil)
      flow.trigger = .meeting
      flow.attempted=nil
      precondition(flow.due(now:after,ended:anchor))
      let model=Dashboard()
      precondition(!model.controls.allowed(.workflows) && !model.controls.allowed(.handoffFiles))
      model.controls.model=model
      model.controls.state.flows=[flow]
      await model.controls.runFlow(flow,automatic:true)
      precondition(model.controls.flows[0].failed && !model.controls.state.rules.contains(.workspace))
      let packet=try PocketFile(name:"Notes.txt",content:Data(repeating:255,count:PocketFile.limit)).packet()
      precondition(packet.first==PhoneCommand.parcel.rawValue && packet.count<PocketFile.wireLimit)
      for name in ["../x.txt","run.command","a.pdf\n",".test.json","x/y.txt","x\\t.pdf"]{precondition(!PocketFile.valid(name))}
      precondition((try? PocketFile(name:"a.pdf",content:Data(count:PocketFile.limit+1)))==nil)
      let session=model.pulse.phone.session
      let file=try PocketFile(name:"example.pdf",content:Data([1,2,3]))
      session.fileExpiry=after;session.receiveID=file.id
      precondition(!session.receive(file,model:model))
      model.controls.state.rules.insert(.handoffFiles)
      session.fileExpiry=Date().addingTimeInterval(60)
      precondition(session.receive(file,model:model) && !session.receive(file,model:model))
      session.reset()
      precondition(session.incoming==nil && session.receiveID==nil && !session.diagnostics && session.beacon==nil)
      print("Workspace dependencies, triggers, workflow policy, file bounds, consent, single use and reset passed")
    }
    do {
      let morning = LifePlanner.window(Date(), 9, 17)!
      let now = morning.start
      func at(_ minutes:Int) -> Date { now.addingTimeInterval(Double(minutes)*60) }
      func block(_ a:Int,_ b:Int)->DayPlan.Meeting {
        DayPlan.Meeting(slot:DateInterval(start:at(a), end:at(b)))
      }
      let plan = DayPlan(meetings:[block(60,120),block(90,150),block(150,180)],allDay:0,range:morning)
      let task = LifeTask(title:"Review",kind:.renewal,due:at(50),minutes:30)
      let later = LifeTask(title:"Long task",kind:.task,due:at(600),minutes:400)
      let schedule = LifePlanner.schedule(now:now,plans:[plan],tasks:[later,task],start:9,end:17)
      precondition(schedule.occupied==120 && schedule.available==300 && schedule.booked==30)
      precondition(schedule.changes.count==1 && schedule.changes.first?.slot?.start==at(180))
      precondition(schedule.tasks.first?.slot?.start==now && schedule.tasks[1].slot==nil)
      let times = LifePlanner.review([ActivitySlice(start:at(-10),minutes:30,app:"A",meeting:true),
        ActivitySlice(start:at(20),minutes:40,app:"B",meeting:false)],now:at(50),start:9,end:17)
      precondition(times.minutes==50 && times.meeting==20 && times.switches==1)
      let notes=LifePlanner.notes("Review\nAgreed on Thursday\nI will book a room")
      precondition(notes.actions.count==1 && notes.decisions.count==1 && notes.notes.count==1)
      let docs=[PersonalText(name:"Example",body:"Project. Renewal due in May.",kind:.document)]
      let q="When is renewal due?"
      let answer=PersonalText.answer(q,hits:PersonalText.rank(q,in:docs))
      precondition(answer?.contains("Example")==true && answer?.contains("May")==true)
      precondition(PersonalText.answer("train",hits:PersonalText.rank(q,in:docs))==nil)
      var controls=ControlState()
      controls.deadlines=[task]
      let loaded=try JSONDecoder().decode(ControlState.self,from:JSONEncoder().encode(controls))
      precondition(loaded.deadlines?.first?.id==task.id)
      let row=TurnReport.Row(id:"1",label:"Demo",score:0,minutes:0,pending:0,questions:0,
        incoming:0,outgoing:0,replies:0,commitment:false,last:Int(at(-1440).timeIntervalSince1970),
        typical:nil,token:"example",recent:1,prior:5,delayed:false)
      precondition(row.fading && row.due(1,now:now) && !row.due(nil,now:now))
      print("Life planning, conflict resolution, notes, time accounting, document answers and radar passed")
    }
    do {
      let fm = FileManager.default
      let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
      let cache = home.appendingPathComponent("Library/Caches/pip/http-v2/ab")
      try fm.createDirectory(at: cache, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: home) }
      let target = cache.appendingPathComponent("sample.body")
      let payload = Data(repeating: 31, count: 600000)
      try payload.write(to: target)
      precondition(DeepClean.scan(home: home).items.isEmpty)
      let old = Date(timeIntervalSinceNow: -35*86400)
      try fm.setAttributes([.modificationDate: old], ofItemAtPath: target.path)
      let link = cache.appendingPathComponent("link.body")
      try fm.createSymbolicLink(at: link, withDestinationURL: target)
      let found = DeepClean.scan(home: home)
      precondition(found.items.count == 1)
      let original = found.items[0]
      precondition(DeepClean.verified(original, home: home))
      precondition(!DeepClean.allowed(home.appendingPathComponent("Downloads/a.body"), group: "pip", home: home))
      let bin = home.appendingPathComponent(".Trash")
      try fm.createDirectory(at: bin, withIntermediateDirectories: false)
      let dest = bin.appendingPathComponent("sample.body")
      try fm.moveItem(at: target, to: dest)
      let receipt = BinReceipt(original: original, moved: DeepClean.stamp(dest, group: "pip")!)
      try Data("replacement".utf8).write(to: target)
      precondition(!DeepClean.verified(original, home: home))
      do {
        try DeepClean.restore(receipt, home: home)
        preconditionFailure("overwrite allowed")
      } catch {}
      let existing = try Data(contentsOf: target)
      precondition(existing == Data("replacement".utf8))
      try fm.removeItem(at: target)
      try DeepClean.restore(receipt, home: home)
      let restored = try Data(contentsOf: target)
      precondition(restored == payload)
      try fm.linkItem(at: target, to: cache.appendingPathComponent("alias.body"))
      precondition(DeepClean.scan(home: home).items.isEmpty)
      print("Storage guards, changed files, links, conflict refusal and fixture recovery passed.")
    }
    do {
      let fm = FileManager.default
      let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: home, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: home) }
      func fixture(_ path: String, byte: UInt8 = 7, days: Int = 50, mb: Int = 2) throws -> URL {
        let url = home.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: byte, count: mb * 1_048_576).write(to: url)
        try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow: -Double(days) * 86400)], ofItemAtPath:url.path)
        return url
      }
      let first = try fixture("Downloads/original.dmg",days:80)
      let copy = try fixture("Downloads/subfolder/copy.dmg")
      let other = try fixture("Downloads/other.bin",byte:8)
      let log = try fixture("Library/Logs/example.log.2.gz")
      _ = try fixture("Library/Logs/active.log")
      _ = try fixture("Downloads/recent.pkg",byte:9,days:2)
      let cache = try fixture("Library/Caches/Microsoft Edge/Default/Cache/Cache_Data/1234567890abcdef_0")
      let personal = try fixture("Documents/old.mov",days:120,mb:11)
      let link = home.appendingPathComponent("Downloads/redirect.dmg")
      try fm.createSymbolicLink(at:link,withDestinationURL:personal)
      _ = try fixture("Downloads/active.crdownload")
      _ = try fixture("Library/Caches/ExampleApp/model.data")
      let normal = DeepClean.scan(home:home)
      precondition(normal.compared == 0 && normal.keepers.isEmpty)
      precondition(Set(normal.items.map(\.path)) == Set([first.path,copy.path,log.path,cache.path]))
      let deep = DeepClean.scan(home:home,options:CleanOptions(personal:true,appCaches:true,duplicates:true))
      precondition(deep.groupTotals["Other caches / ExampleApp"] != nil)
      precondition(deep.groupTotals["Other caches / Microsoft Edge"] == nil)
      precondition(deep.keepers.count == 1 && deep.keepers[copy.path]?.path == first.path)
      precondition(!deep.items.contains { [first.path,other.path,link.path].contains($0.path) })
      precondition(deep.items.first { $0.path == personal.path }?.disposable == false)
      let extra = deep.items.first { $0.group == DeepClean.copies }!
      let keeper = deep.keepers[extra.id]!
      precondition(DeepClean.verified(extra,home:home,keeper:keeper))
      let cleanControls = ControlRoom()
      cleanControls.state.rules = [.files, .trash]
      precondition(!cleanControls.permitsMove(extra))
      cleanControls.set(.clutter, true)
      precondition(cleanControls.permitsMove(extra))
      precondition(!cleanControls.permitsMove(extra.classified("Large files")))
      precondition(!DeepClean.verified(extra,home:home))
      precondition(!DeepClean.verified(extra,home:home,keeper:extra))
      precondition(!DeepClean.allowed(personal,group:DeepClean.copies,home:home))
      precondition(!DeepClean.allowed(home.appendingPathComponent("Downloads/../Documents/file.dmg"),group:DeepClean.installers,home:home))
      try Data(repeating:42,count:2_097_152).write(to:first)
      precondition(!DeepClean.verified(extra,home:home,keeper:keeper))
      let changed = DeepClean.stamp(first,group:"Downloads")!
      precondition(!DeepClean.verified(extra,home:home,keeper:changed))
      precondition(fm.fileExists(atPath:copy.path))
      let nested = try fixture("Documents/project/archive.zip", days:120,mb:11)
      let protected = try fixture("Library/Application Support/MobileSync/Backup/keep.mov",days:120,mb:11)
      let outside = try fixture("Other/video.mp4",days:120,mb:11)
      let firefox = try fixture("Library/Caches/Firefox/Profiles/default/cache2/entries/" + String(repeating:"A",count:40))
      let module = try fixture("Library/Developer/Xcode/DerivedData/ModuleCache.noindex/sub/file.pcm")
      let full = DeepClean.scan(home:home,options:CleanOptions(fullMac:true))
      precondition(full.scanned && !full.partial && full.errors == 0 && full.blocked == 0)
      precondition(full.groupTotals["Other"] != nil && full.groupTotals["Library/Application Support/MobileSync/Backup"] != nil)
      precondition(!full.items.contains { $0.path == protected.path || $0.path == link.path })
      precondition(full.items.first { $0.path == nested.path }?.selectable == false)
      precondition(full.items.first { $0.path == outside.path }?.selectable == false)
      precondition(full.items.first { $0.path == firefox.path }?.cache == true)
      precondition(full.items.first { $0.path == module.path }?.cache == true)
      let standalone = full.items.first { $0.path == personal.path }!
      precondition(standalone.manual && !standalone.disposable && !cleanControls.permitsMove(standalone))
      cleanControls.set(.personalTrash,true)
      precondition(cleanControls.permitsMove(standalone) && DeepClean.verified(standalone,home:home))
      precondition(!DeepClean.allowed(nested,group:DeepClean.personalFile,home:home))
      precondition(!DeepClean.allowed(protected,group:DeepClean.personalFile,home:home))
      var refreshed = full
      refreshed.removeMoved([BinReceipt(original:standalone,moved:standalone)])
      precondition(refreshed.items.count == full.items.count-1 && !refreshed.items.contains(standalone))
      refreshed.failure("restricted",EACCES)
      precondition(refreshed.blocked == 1 && refreshed.status.contains("denied"))
      try Data("changed".utf8).write(to:personal)
      precondition(!DeepClean.verified(standalone,home:home))
      print("Storage scopes, full inventory, individual move gates, duplicate protection and protected files passed.")
    }
    do {
      let suite = ShadowRoutes.cases.map { $0.0 }
      precondition(suite.count == 42)
      let good = ShadowRoutes.score(suite, primary: suite)
      precondition(good.count == 7 && good.values.allSatisfy {
        $0.qualifies && $0.f1 == 1 && $0.primaryF1 == 1 && $0.agreements == 6
      })
      let start = Date()
      var calls = 0
      let first = try await LocalTrial.evaluate(reuse: nil, now:start) { _ in
        defer { calls += 1 }
        return suite[calls]
      }
      let reused = try await LocalTrial.evaluate(reuse:first, now:start.addingTimeInterval(899)) { _ in
        preconditionFailure("repeated classification")
      }
      precondition(calls == 42 && reused.labels == first.labels)
      precondition(!first.fresh(at:start.addingTimeInterval(-1)))
      precondition(!first.fresh(at:start.addingTimeInterval(900)))
      let localOnly=ShadowRoutes.score(first.labels,primary:nil)
      precondition(localOnly.values.allSatisfy{$0.primaryF1 == nil && $0.agreements == nil})
      let oldScore = try JSONDecoder().decode(RouteScore.self,from:Data(#"{"total":6,"correct":5,"extra":1,"primary":5}"#.utf8))
      precondition(oldScore.primaryF1 == nil && !oldScore.qualifies)
      var bad = suite
      bad[0] = "network"
      let paired=ShadowRoutes.score(suite,primary:bad)
      precondition(paired["network"]?.primaryExtra == 1 && paired[suite[0]]?.agreements == 5)
      let scores = ShadowRoutes.score(bad, primary: suite)
      precondition(scores[suite[0]]?.qualifies == false && scores["network"]?.extra == 1)
      precondition(ShadowRoutes.score(suite, primary: []).isEmpty)
      let controls = ControlRoom()
      precondition(!controls.allowed(.cloud) && !controls.allowed(.files) && !controls.allowed(.trash))
      controls.set(.cloud, true)
      precondition(!controls.allowed(.cloud))
      controls.set(.offline, false)
      precondition(controls.allowed(.cloud))
      controls.state.memories = [Thought(subject: "Fiction", relation: "needs", object: "review")]
      precondition(controls.recall("remembered Fiction")?.contains("review") == true)
      precondition(controls.recall("ordinary question") == nil)
      precondition(!controls.remember(Thought(subject:"  FICTION ",relation:" Needs ",object:"REVIEW")))
      precondition(controls.remember(Thought(subject:"Fiction",relation:"needs",object:"a decision")))
      precondition(controls.state.memories.count == 2)
      precondition(controls.recall("What do you remember about fiction?")!.components(separatedBy:"\n").count==2)
      precondition(controls.recall("remembered needs")!.contains("a decision"))
      precondition(Thought.unique(controls.state.memories+controls.state.memories).count==2)
      controls.rate("time", 1)
      precondition(controls.state.feedback.isEmpty)
      controls.set(.adapt, true)
      let base = Date()
      for _ in 0..<12 { controls.rate("time", -1, now:base) }
      precondition(controls.state.feedback["time"] == -1)
      controls.rate("time", 1, now:base)
      precondition(controls.state.feedback["time"] == 1)
      for index in 1...10 {
        controls.rate("time", -1, now:Calendar.current.date(byAdding:.day,value:index,to:base)!)
      }
      precondition(controls.state.feedback["time"] == -4)
      let high = Advisory(id:"security",title:"",detail:"",evidence:"",priority:100,destination:.shield)
      let normal = Advisory(id:"time",title:"",detail:"",evidence:"",priority:84,destination:.personal)
      precondition(Outlook.ranked([normal,high],votes:["security":-4,"time":4]).first?.id=="security")
      let encoded = try JSONEncoder().encode(controls.state)
      var legacy = try JSONSerialization.jsonObject(with:encoded) as! [String:Any]
      legacy.removeValue(forKey:"votes")
      let restored = try JSONDecoder().decode(ControlState.self,from:JSONSerialization.data(withJSONObject:legacy))
      precondition(restored.votes==nil && restored.memories.count==2 && restored.feedback["time"] == -4)
      let history = (1...4).map { day in
        ActivitySlice(start: Calendar.current.date(byAdding: .day, value: -day, to: base)!.addingTimeInterval(1800),
                      minutes: 10, app: "Planner", meeting: false)
      }
      precondition(Outlook.nextApp(history, at: base)?.0 == "Planner")
      let blocks = history.map { ActivitySlice(start:$0.start.addingTimeInterval(-1800), minutes:40,app:$0.app,meeting:false) }
      let forecast = Outlook.nextApp(blocks+history,at:base)
      precondition(forecast?.1==4 && forecast?.2==4)
      precondition(Outlook.nextApp(Array(repeating:history[0],count:10),at:base)==nil)
      print("Deduplication, evidence reuse, daily vote correction, activity overlap and 6.5 state migration passed.")
      let samples = (0..<6).map { n in
        Checkpoint(date: base.addingTimeInterval(Double(n*180)), use: ["Test": [10, n*100]],
                   charge: 95-n, plugged: 0, dns: nil)
      }
      precondition(MachineEvidence.growth(samples).first!.contains("Test"))
      precondition(MachineEvidence.drain(samples).contains("Test"))
      precondition(MessageSignals.review("New number, urgent gift card").count >= 3)
      print("Policy gates, scoring, feedback, prediction, memory, battery, growth and message cues passed.")
    }
    do {
      precondition(RefreshPolicy.jobs(active: true, jobsVisible: true) == 6)
      precondition(RefreshPolicy.jobs(active: true, jobsVisible: false) == 15)
      precondition(RefreshPolicy.jobs(active: false, jobsVisible: true) == 30)
      precondition(RefreshPolicy.accounts(active: false, workspace: false, linked: false) == 90)
      precondition(RefreshPolicy.accounts(active: false, workspace: false, linked: true) == 30)
      precondition(RefreshPolicy.accounts(active: true, workspace: true, linked: true) == 15)
      var frames = LocalFrames(limit: 4)
      var rows = [Data]()
      for part in ["ab", "cd\nx\n12", "34", "\n"] {
        try frames.append(Data(part.utf8)) { rows.append($0) }
      }
      precondition(rows == ["abcd", "x", "1234"].map { Data($0.utf8) })
      try frames.append(Data("abc".utf8)) { _ in preconditionFailure() }
      do {
        try frames.append(Data("de\n".utf8)) { _ in preconditionFailure() }
        preconditionFailure("oversized frame accepted")
      } catch CocoaError.fileReadTooLarge {}
      let fm = FileManager.default
      let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                             attributes: [.posixPermissions: 0o700])
      defer { try? fm.removeItem(at: folder) }
      let file = folder.appendingPathComponent("book.json")
      let writer = HistoryWriter(url: file)
      var book = RecordBook()
      for n in 1...3 {
        book.identity["test"] = n
        writer.submit(book) { preconditionFailure("save failed") }
      }
      writer.finish()
      let saved = try JSONDecoder().decode(RecordBook.self, from: Data(contentsOf: file))
      precondition(saved.identity["test"] == 3)
      let attrs = try fm.attributesOfItem(atPath: file.path)
      precondition((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
    do {
      let key=P256.Signing.PrivateKey()
      let ticket=PocketTicket(title:"Run local report",pending:true)
      let sig=try key.signature(for:ticket.proof(true)).derRepresentation
      let pub=key.publicKey.x963Representation
      precondition(ticket.verifies(sig,key:pub,accept:true))
      precondition(!ticket.verifies(sig,key:pub,accept:false))
      precondition(!ticket.verifies(sig,key:pub,accept:true,now:ticket.expires))
      precondition(!PocketTicket(title:ticket.title,pending:true).verifies(sig,key:pub,accept:true))
      precondition(!ticket.verifies(sig,key:P256.Signing.PrivateKey().publicKey.x963Representation,accept:true))
      for ip in ["10.1.2.3","100.64.0.42","172.31.5.3","192.168.1.5"] {
        precondition(PrivateRoute.endpoint(ip,"49764") != nil)
      }
      for ip in ["","8.8.8.8","127.0.0.1","172.32.0.1","100.128.0.1","example.org","0.0.0.0"] {
        precondition(PrivateRoute.endpoint(ip,"49764")==nil)
      }
      let body=try PocketRequest(kind:.approve,id:ticket.id,bytes:sig).packet()
      precondition(body.count==Int(body[1])*256+Int(body[2])+3)
      precondition((try? PocketRequest(kind:.ask,text:String(repeating:"x",count:2050)).packet())==nil)
      let session=PocketSession()
      session.pinned=pub;session.handoff=true;session.acceptHealth=true
      session.wellness=Wellness(date:Date(),steps:2000,minutes:12)
      precondition(session.wellness?.valid==true && !Wellness(date:.distantPast,steps:12,minutes:nil).valid)
      var rule=RoutineRule.parse("Daily at 10 am check backups")!
      session.offer(rule,pending:true)
      rule.hour=12
      session.offer(rule,pending:false)
      let original=session.grants.map(\.ticket.id)
      session.update(now:Date().addingTimeInterval(130))
      precondition(session.grants.count==1 && !original.contains(session.grants[0].ticket.id))
      precondition(session.handoff)
      session.reviewBaseline = ["Jobs":1,"Sentinel":2]
      precondition(PocketSession.changes(since:session.reviewBaseline!,current:["Jobs":1]) == ["Sentinel · 2 → —"])
      session.update(now:Date().addingTimeInterval(301))
      precondition(!session.handoff && session.turns.isEmpty && session.reviewBaseline == nil)
      session.reset()
      precondition(session.grants.isEmpty && session.pinned==nil && !session.handoff && session.wellness==nil)
      print("Pocket grants, expiry, private routes, signature binding and session reset passed.")
    }
    do {
      let rule = RoutineRule.parse("Every Friday evening, check my backups, identify unnecessary files, prepare a weekly system health report and notify me on my iPhone.")!
      precondition(rule.weekday == 6 && rule.hour == 18 && rule.steps.count == 5)
      precondition(RoutineRule.parse("Daily at 5 pm delete files and check backups") == nil)
      precondition(RoutineRule.parse("Daily at 25:60 check backups") == nil)
      var daily = RoutineRule.parse("Daily at 12:15 PM check memory")!
      let noon = Calendar.current.date(bySettingHour:12, minute:15, second:0, of:Date())!
      precondition(!daily.due(noon,level:.assist,pressure:false))
      precondition(daily.due(noon,level:.automate,pressure:true))
      precondition(!daily.due(noon,level:.adaptive,pressure:true))
      precondition(daily.due(noon.addingTimeInterval(1800),level:.adaptive,pressure:true))
      daily.last = noon
      precondition(!daily.due(noon,level:.automate,pressure:false))
      var approval = RecoveryApproval(id:"demo", digest:"placeholder")
      precondition(!approval.check(failing:true,now:noon))
      precondition(!approval.check(failing:true,now:noon.addingTimeInterval(119)))
      precondition(approval.check(failing:true,now:noon.addingTimeInterval(120)))
      precondition(!approval.check(failing:false,now:noon.addingTimeInterval(121)))
      let trend = (0..<6).map { i in Sample(date:noon.addingTimeInterval(Double(i*300)),memory:55+Double(i*5)) }
      precondition(CareMath.pressure(trend).contains("10 min"))
      let power = [95,92].enumerated().map { i,v in CarePoint(date:noon.addingTimeInterval(Double(i*31*86400)),health:v,charge:nil,plugged:nil,cycles:nil,latency:nil,loss:nil,signal:nil,noise:nil) }
      precondition(CareMath.battery(power).contains("124 days"))
      var current = MachineCheck()
      current.crashes = ["demo":2]
      current.resources = ["sample":[120,3000]]
      precondition(CareMath.changes(current,MachineCheck()).count == 3)
      precondition(LinkReview.flags("Urgent password refund http://example.org").count == 4)
      precondition(LinkReview.flags("Regular conversation").isEmpty)
      precondition(ReplyCheck.review("Upcoming review", "CHECK THIS!!!")[1].contains("shouting"))
      precondition(NoteReader.summary("Hello. Short note. Call tomorrow.").contains("Call tomorrow"))
      let saved = try JSONEncoder().encode(CareJournal())
      let state = try JSONDecoder().decode(CareJournal.self,from:saved)
      precondition(state.maintenance.level == .advise && !state.maintenance.weeklyRestore)
    }
    do {
      let current = Date()
      let cal = Calendar.current
      let morning = cal.startOfDay(for: current).addingTimeInterval(9 * 3600)
      var journal = RoutineJournal()
      for i in (1...3).reversed() {
        let first = cal.date(byAdding: .day, value: -i, to: morning)!
        journal.observe("Editor", meeting: false, at: first)
        journal.observe("Editor", meeting: false, at: first.addingTimeInterval(60))
        journal.observe("Planner", meeting: true, at: first.addingTimeInterval(120))
        journal.observe("Planner", meeting: true, at: first.addingTimeInterval(120))
      }
      precondition(journal.samples.count == 6 && journal.pattern().days == 3)
      precondition(journal.pattern().lines.contains { $0.contains("Editor → Planner") })
      precondition(journal.search("meeting", period: .yesterday, now: current).count == 1)
      precondition(journal.search("editor", period: .yesterday, now: current).first?.minutes == 2)
      journal.prune(current.addingTimeInterval(64 * 86400))
      precondition(journal.samples.isEmpty)
      let docs = [
        PersonalText(name: "Travel", body: "Itinerary and train times", kind: .document),
        PersonalText(
          name: "Renewal", body: "I’ll send the invoice by Friday. Please confirm.", kind: .mail),
      ]
      let hits = PersonalText.rank("Where is my billing deadline?", in: docs)
      precondition(hits.first?.source.name == "Renewal")
      let leads = PersonalText.leads(docs)
      precondition(leads.count == 1 && leads[0].tags.count == 3)
      let trip = LocalTravel(destination: current, travel: 35, buffer: 10)
      precondition(trip.leave == current.addingTimeInterval(-2700))
      precondition(LocalTravel.estimate(distance: 25, speed: 50) == 30)
      precondition(LocalTravel.estimate(distance: 25, speed: 0) == nil)
      precondition(WeatherReading.coordinates("12.34, -56.78") == "12.3,-56.8")
      precondition(WeatherReading.coordinates("91,0") == nil)
      let sampleWeather = try JSONDecoder().decode(
        WeatherReading.self,
        from: Data(#"{"current":{"temperature_2m":12.0,"weather_code":61}}"#.utf8))
      precondition(sampleWeather.summary.contains("Rain"))
      let range = DateInterval(start: morning, end: morning.addingTimeInterval(8 * 3600))
      let focusPlan = DayPlan(
        meetings: [
          .init(slot: DateInterval(start: morning, end: morning.addingTimeInterval(3600)))
        ],
        allDay: 0, range: range)
      precondition(
        PersonalDigest.focusSlot(focusPlan, at: morning, workload: 6, interruptions: 0).hasPrefix(
          "45 min"))
      precondition(
        PersonalDigest.focusSlot(focusPlan, at: morning, workload: 6, interruptions: 4).hasPrefix(
          "25 min"))
      precondition(WindowHelp.suggest("No space left on device").contains("Storage"))
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let note = root.appendingPathComponent("sample.md")
      try Data("A fictional note".utf8).write(to: note)
      try FileManager.default.createSymbolicLink(
        at: root.appendingPathComponent("skip.txt"), withDestinationURL: note)
      try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden.txt"))
      precondition(PersonalText.load([root]).map(\.name) == ["sample.md"])
      print(
        "Intelligence passed for calendar gaps, history, commitments, matching, storage advice, file boundaries, weather and travel."
      )
      precondition(Conversation.wake("Hey Job Deck, memory", phrase: "Hey Jobdeck") == "memory")
      precondition(Set(Personality.allCases.map { $0.style("Memory") }).count == 4)
    }
    let tick = Date()
    var dialogue = Conversation()
    _ = dialogue.resolve("How much memory do I have?", now: tick)
    precondition(dialogue.resolve("How much is left?", now: tick) == "memory")
    precondition(dialogue.resolve("Again", now: tick.addingTimeInterval(301)) == "Again")
    _ = dialogue.resolve("WhatsApp quota")
    precondition(dialogue.resolve("And account two?") == "whatsapp quota account 2")
    precondition(Conversation.wake("Hey, Deck! Memory?", phrase: "hey deck") == "Memory?")
    precondition(Conversation.wake("not hey deck", phrase: "hey deck") == nil)
    precondition(Conversation.wake("hey deckhand", phrase: "hey deck") == nil)
    precondition(Conversation.wake("Hey Deck", phrase: "hey deck") == "")
    guard
      case .reminder("Stretch", let due)? = VoicePlan.parse(
        "Remind me to Stretch in 15 minutes", jobs: [], now: tick),
      due == tick.addingTimeInterval(900),
      case .schedule("Backup", let at?)? = VoicePlan.parse(
        "Schedule job Backup daily at 9 PM", jobs: []),
      Calendar.current.component(.hour, from: at) == 21,
      case .application(_, "com.apple.Safari")? = VoicePlan.parse("Open Safari", jobs: []),
      case .invalid? = VoicePlan.parse("Run job Missing", jobs: []),
      case .invalid? = VoicePlan.parse("Remind me to stretch at 29:60", jobs: []),
      VoicePlan.parse("Run an arbitrary command", jobs: []) == nil
    else { fatalError("Voice review regression") }
    for (hour, expected) in [(7, SceneMode.morning), (12, .work), (20, .evening), (23, .night)] {
      precondition(
        SceneMode.choose(hour: hour, alert: false, meeting: false, travel: false, developing: false)
          == expected)
    }
    precondition(
      SceneMode.choose(hour: 8, alert: true, meeting: true, travel: true, developing: true)
        == .security)
    precondition(
      SceneMode.choose(hour: 8, alert: false, meeting: true, travel: true, developing: true)
        == .meeting)
    precondition(
      SceneMode.choose(hour: 8, alert: false, meeting: false, travel: true, developing: true)
        == .travel)
    precondition(
      SceneMode.choose(hour: 8, alert: false, meeting: false, travel: false, developing: true)
        == .developer)
    print("Context priorities, wake phrase, follow-ups, expiry and action previews passed.")
    let phone = PocketHealth(Data([27, 3, 73, 1, 1, 1, 1]))
    precondition(phone?.detail.contains("73%") == true && phone?.fresh == true)
    for invalid: [UInt8] in [[27, 3, 73], [27, 3, 130, 0, 0, 0, 1], [27, 3, 100, 0, 3, 1, 1]] {
      precondition(PocketHealth(Data(invalid)) == nil)
    }
    precondition(ProviderHTTP.breachURL("a@@b") == nil)
    precondition(
      ProviderHTTP.breachURL("a+tag@example.org")?.absoluteString.contains("%2B") == true)
    let hits = try ProviderHTTP.count((Data(#"[{"Name":"Test"}]"#.utf8), 200))
    let missing = try ProviderHTTP.count((Data(), 404))
    precondition(hits == 1 && missing == 0)
    for status in [200, 401, 429, 503] {
      precondition((try? ProviderHTTP.count((Data(), status))) == nil)
    }
    print("Companion health payload and provider parsing passed.")
    precondition(Communications.targets(.both) == [1, 2, 3])
    precondition(Communications.targets(.replies) == [1, 2])
    precondition(Communications.targets(.schedules) == [3])
    precondition(Communications.targets(.summary).isEmpty && Communications.targets(.pair).isEmpty)
    let tmp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: tmp) }
    try FileManager.default.setAttributes([.posixPermissions: 0o750], ofItemAtPath: tmp.path)
    let originalMode = try FolderMode.access(tmp)
    let narrowed = try FolderMode.access(tmp, change: originalMode)
    precondition(narrowed.mode == 0o700)
    let rejected = try? FolderMode.access(tmp, change: originalMode)
    precondition(rejected == nil)
    let restored = try FolderMode.access(tmp, change: originalMode, undo: true)
    precondition(restored == originalMode)
    print("Temporary folder approval, stale-state refusal and rollback passed.")
    let folder = tmp.appendingPathComponent("Demo-" + String(repeating: "a", count: 28))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    try Data().write(to: folder.appendingPathComponent("info.plist"))
    precondition(CleanupItem.inspect(folder, root: tmp) == nil)
    try FileManager.default.setAttributes(
      [.modificationDate: Date().addingTimeInterval(-31 * 86400)], ofItemAtPath: folder.path)
    precondition(CleanupItem.inspect(folder, root: tmp) != nil)
    let alias = tmp.appendingPathComponent("Alias-" + String(repeating: "b", count: 28))
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
    precondition(CleanupItem.inspect(alias, root: tmp) == nil)
    print("Cleanup age and symlink guards passed.")
    var book = RecordBook()
    let job = Moment(group: "Jobs", text: "test")
    let evidence = book.investigation(
      job,
      events: [
        job, Moment(group: "Sentinel", text: "update"),
        Moment(date: Date().addingTimeInterval(-4000), group: "Jobs", text: "test"),
      ])
    precondition(evidence.count == 2)
    var reading = Readout()
    reading.cpu = 92
    precondition(book.anomalies(reading).isEmpty)
    for i in 0...12 {
      book.history.append(
        Sample(
          date: Date().addingTimeInterval(Double(i - 12) * 7500), cpu: 12, memory: 60,
          free: 100e9 - Double(i) * 1e9))
    }
    precondition(book.anomalies(reading).count == 1 && book.freePrediction.contains("days to"))
    let d = Dashboard()
    do {
      let now = Date()
      let monitor = ControlRoom()
      monitor.model=d
      let process = ["CPU":[80,30], "Memory":[1,9000], "Missing":[]]
      precondition(ProcessOrder.processor.rank(process).first?.0 == "CPU")
      precondition(ProcessOrder.memory.rank(process).first?.0 == "Memory")
      let samples=(0..<6).map { i in
        Checkpoint(date:now.addingTimeInterval(Double(i-5)*180),use:["CPU":[i==5 ? 100:2,i*50]],
                   charge:90-i,plugged:0,dns:nil)
      }
      precondition(MachineEvidence.growth(samples).first?.contains("+250") == true)
      precondition(MachineEvidence.changes(samples).first?.contains("5 prior") == true)
      var old = samples
      old[0].date = now.addingTimeInterval(-90000)
      precondition(MachineEvidence.changes(old).isEmpty)
      precondition(MachineEvidence.growth(old).first?.contains("Collecting") == true)
      precondition(!MachineEvidence.recent(now.addingTimeInterval(1),at:now))
      precondition(!MachineEvidence.recent(now.addingTimeInterval(-600),at:now))
      let screen = CGRect(x:0,y:30,width:1000,height:700)
      let offscreen=CGRect(x:2100,y:10,width:1200,height:800)
      precondition(WindowLayout.visible(offscreen,screens:[screen])==screen)
      precondition(WindowLayout.visible(offscreen,screens:[])==nil)
      let point=CarePoint(date:now,health:nil,charge:nil,plugged:nil,cycles:nil,latency:nil,
                          loss:50,signal:-80,noise:nil)
      old[4].dns = -1
      let report=MachineEvidence.network([point],samples:old)
      precondition(report.contains("Packet loss") && report.contains("Wi-Fi") && !report.contains("DNS"))
      old[5].dns = -1
      precondition(MachineEvidence.network([point],samples:old).contains("DNS lookup failed"))
      let previous=["Browser · external · TCP 443","Browser · external · TCP 80"]
      let raw=["Browser  ·  external  ·  TCP 443  ·  8","Editor  ·  local  ·  UDP 53  ·  1"]
      let baseline=now.addingTimeInterval(-60)
      let delta=NetworkComparison(raw:raw,previous:previous,baseline:baseline)!
      precondition(delta.added==["Editor · local · UDP 53"] && delta.absent==[previous[1]])
      precondition(NetworkComparison(raw:["missing"],previous:previous,baseline:baseline)==nil)
      precondition(NetworkComparison(raw:Array(repeating:raw[0],count:300),previous:[],baseline:nil)?.capped==true)
      monitor.state.network=previous
      monitor.state.networkAt=baseline
      monitor.comparison=delta
      precondition(monitor.state.network==previous)
      monitor.acceptComparison()
      precondition(monitor.state.network==delta.groups && monitor.comparison==nil)
      monitor.comparison=NetworkComparison(raw:[],previous:[],baseline:monitor.state.networkAt,now:now.addingTimeInterval(-601))
      monitor.acceptComparison()
      precondition(monitor.state.network==delta.groups)
      let grants=MachineEvidence.grantChanges("Camera allowed",["Protected"])
      precondition(grants.contains("Previously visible") && grants.contains("Protected"))
      precondition(InspectionResult(mode:"release",summary:"").privatePage)
      precondition(!InspectionResult(mode:"downloads",summary:"").privatePage)
      precondition(MessageSignals.review("u\u{200b}rgent").contains("Time pressure or secrecy"))
      precondition(MessageSignals.review("ओटीपी").contains("Request for a private code"))
      precondition(MessageSignals.review(String(repeating:"x",count:6001)).last?.contains("6,000")==true)
      precondition(ContainmentStatus.label(true,current:false)=="Unconfirmed")
      precondition(ContainmentStatus.label(nil,current:true)=="Unconfirmed")
      precondition(ContainmentStatus.label(false,current:true)=="Not paused")
      let note=AccessNote(action:"Access review",destination:"Device")
      precondition(note.matches("REVIEW",destination:"Device") && !note.matches("",destination:"Cloud"))
      let pin=String(repeating:"a",count:64)
      precondition(ReleaseStamp.validPin(pin) && !ReleaseStamp.validPin("z"+pin.dropFirst()))
      monitor.offered=ReleaseStamp(path:"demo",version:"1",digest:pin,build:1)
      monitor.inspection=InspectionResult(mode:"cloud",summary:"private")
      let token=monitor.inspectionToken
      monitor.clearPreviews()
      precondition(monitor.offered==nil && monitor.inspection==nil && monitor.comparison==nil && monitor.inspectionToken != token)
      print("Mac and privacy evidence, network review, containment, release and receipt checks passed")
    }
    do {
      let now = Date()
      var cursor = BriefingCursor()
      precondition(cursor.step("Start briefing") == "My day")
      precondition(cursor.step("Check my calendar") == nil && cursor.index == 0)
      precondition(cursor.step("resume briefing") == "Memory")
      precondition(cursor.step("previous section") == "My day")
      precondition(cursor.step("end briefing") == "" && cursor.index == nil)
      precondition(Dialogue.interrupt("some echo, Hello Orbit, memory", phrase:"Hello Orbit") == "memory")
      precondition(Dialogue.interrupt("some echo without a wake", phrase:"Hello Orbit") == nil)
      precondition(Dialogue.topic("मेरी मेमोरी कितनी है") == "memory")
      precondition(Dialogue.topic("WhatsApp quota kitna bacha hai") == "whatsapp quota")
      precondition(Dialogue.topic("how much memory") == nil)
      precondition(Dialogue.hindi("memory",model:d)?.speech.contains("जीबी") == true)
      let verbose="2.4 GB free. " + String(repeating:"long ",count:40)
      precondition(Dialogue.style(verbose,preference:.witty,concise:true) == "2.4 GB free.")
      guard case .sequence(let steps)?=VoicePlan.review("Prepare my meeting, open Notes and remind me in ten minutes",model:d,now:now),
        steps.count==3, case .reminder(_,let due?)=steps.last,abs(due.timeIntervalSince(now)-600)<1
      else {fatalError("Meeting sequence failed")}
      for request in ["open Safari then erase files","open Notes then open Notes","run routine 999","open Notes then schedule job Backup daily at 9 AM"] {
        guard case .invalid? = VoicePlan.review(request,model:d) else {fatalError("Expected rejection")}
      }
      let voiceDefaults=UserDefaults(suiteName:UUID().uuidString)!
      let legacy=Data(#"{"identifier":"","accent":"en-IN","kind":"All","pace":1.05,"pitch":0.9,"volume":0.8}"#.utf8)
      voiceDefaults.set(legacy,forKey:SpeechProfile.key)
      let playback=VoiceReply(defaults:voiceDefaults)
      precondition(playback.profile.accent=="en-IN" && playback.profile.useNeural==nil)
      playback.profile.neuralVoice = .george
      playback.profile.useNeural=true
      let savedVoice=SpeechProfile.load(voiceDefaults)
      precondition(savedVoice.neuralVoice == .george && savedVoice.accent=="en-IN" && savedVoice.pitch==0.9)
      precondition(NeuralVoice.allCases.count==8)
      precondition(SpeechText.conversational("Jobdeck · CPU 23% at 3:05 PM.")=="Job Deck, C P U 23 percent at 3 oh 5 P M.")
      precondition(SpeechText.conversational("25°C at 9:00 AM")=="25 degrees Celsius at 9 ay M")
      let longReply=String(repeating:"You have time before your next appointment. ",count:16)
      let parts=SpeechText.segments(longReply)
      precondition(parts.count>1 && parts.joined(separator:" ")==longReply.trimmingCharacters(in:.whitespaces))
      print("Neural voice selection, legacy settings, speech normalization and phrasing passed")
      playback.inMeeting={true}
      precondition(playback.discreet)
      voiceDefaults.set(false,forKey:"voice.quiet")
      precondition(!playback.discreet)
      voiceDefaults.removeObject(forKey:"voice.quiet")
      var swipe=SwipeGate()
      precondition(swipe.feed(0.1,at:1)==nil && swipe.feed(0.6,at:1.3)==1)
      precondition(swipe.feed(0.1,at:1.45)==nil && swipe.feed(0.6,at:2.6)==nil)
      precondition(swipe.feed(0.1,at:2.9) == -1)
      let moments=[-86401,-86400,-1,0,86399,86400].map{Moment(date:now.addingTimeInterval(Double($0)),group:"Test",text:"Test")}
      let bins=TimeTunnel.bins(moments,now:now)
      precondition(bins.count==48 && bins.flatMap{$0}.count==4)
      precondition([0,23,24,47].allSatisfy{bins[$0].count==1})
      print("Dialogue, review, swipe and timeline checks passed")
    }
    precondition(d.answer("delete my jobs").contains("read-only"))
    precondition(d.answer("failed jobs in the last 24 hours").contains("Observed"))
    var load = Readout()
    load.thermal = "Critical"
    load.cpu = 85
    load.memory = 91
    load.free = 9e9
    load.total = 512e9
    let five = Array(repeating: load, count: 5)
    let observations = OrbitSignal.device(load, five)
    precondition(observations.prefix(2).map(\.level) == [.urgent, .urgent])
    precondition(observations.filter { $0.level == .review }.count == 2)
    precondition(!OrbitSignal.device(load, Array(five.dropLast())).contains { $0.level == .review })
    var interrupted = five
    interrupted[2].memory = nil
    precondition(OrbitSignal.device(load, interrupted).filter { $0.level == .review }.count == 1)
    let privateOrbit = d.orbitSnapshot(privateMode: true, today: true)
    precondition(privateOrbit.summary.isEmpty && privateOrbit.scene == "PRIVATE")
    precondition(privateOrbit.signals == OrbitSignal.device(d.pulse.reading, []))
    let operations = d.orbitSnapshot(privateMode: false, today: false)
    precondition(operations.summary.count == 4 && operations.summary[1].1 == "Awaiting data")
    precondition(!operations.signals.contains { $0.target == .brief })
    let today = d.orbitSnapshot(privateMode: false, today: true)
    precondition(today.summary[0].1 == "Connect Calendar" && today.summary[2].1 == "Connect Mail")
    precondition(today.signals.contains { $0.target == .brief })
    precondition(Set(today.signals.map(\.id)).count == today.signals.count)
    print("Orbit priority ordering, sustained load, missing samples, modes and privacy passed.")
    let gb = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
    d.pulse.reading.memory = 50
    d.learner.preview(LiveAnswer("sample","performance"))
    precondition(!d.learner.canRate && d.learner.result=="sample")
    let nextHour = d.liveAnswer("What should I focus on next?")
    precondition(nextHour?.intent=="advice" && nextHour?.text.contains("Calendar unavailable")==true)
    d.controls.state.memories=[Thought(subject:"Project",relation:"owner",object:"Fictional Person")]
    await d.learner.classify("What do you remember about Project?",model:d)
    precondition(d.learner.result.contains("Fictional Person") && !d.learner.spokenResult.contains("Fictional Person"))
    await d.learner.classify("How much memory do I have?", model: d)
    precondition(d.learner.result.contains("\(gb) GB") && d.learner.result.contains("50%"))
    precondition(d.learner.spokenResult == d.learner.result)
    precondition(d.answer("how much RAM is available").contains("\(gb) GB"))
    precondition(!d.answer("which programs are running").contains("GB"))
    precondition(d.answer("total pending appointments today").contains("Connect Calendar"))
    precondition(d.answer("How many unread emails?").contains("Connect Mail"))
    precondition(d.answer("my day").contains("Connect Reminders"))
    precondition(d.answer("delete all my emails").contains("read-only"))
    precondition(LocalDestination.resolve("Open Mac Health.") == .panel(.health))
    precondition(LocalDestination.resolve("Open Mail and send something") == nil)
    precondition(LocalDestination.resolve("show my calendar") == .app(.calendar))
    let now = Date()
    func meeting(_ start: Int, _ end: Int, _ busy: Bool = true) -> DayPlan.Meeting {
      DayPlan.Meeting(
        slot: DateInterval(
          start: now.addingTimeInterval(Double(start * 60)),
          end: now.addingTimeInterval(Double(end * 60))), busy: busy)
    }
    let plan = DayPlan(
      meetings: [
        meeting(-10, 0), meeting(0, 15), meeting(5, 30), meeting(31, 42, false), meeting(55, 70),
      ], allDay: 2, range: DateInterval(start: now.addingTimeInterval(-3600), duration: 10800))
    precondition(
      plan.pending(now) == 3 && plan.ongoing(now) == 1
        && plan.next(now) == now.addingTimeInterval(300))
    let summary = plan.briefing(now)
    precondition(
      summary.contains("3 more appointments") && summary.contains("1 appointment is in progress")
        && summary.contains("2 all-day events"))
    let one = DayPlan(meetings: [meeting(10, 20)], allDay: 1, range: plan.range)
    precondition(
      one.briefing(now).contains("1 more appointment today.")
        && one.briefing(now).contains("1 all-day event."))
    precondition(
      DayPlan(meetings: [], allDay: 0, range: plan.range).briefing(now).contains(
        "no timed appointments"))
    let available = plan.availability(now)
    precondition(
      available.overlaps == 1 && available.gap?.duration == 1500
        && available.gap?.start == now.addingTimeInterval(1800))
    precondition(plan.availability(plan.range.end.addingTimeInterval(-1499)).gap == nil)
    let inbox = try MailCounter.property(0x696e_6d62, of: .null())
    let unread = try MailCounter.property(0x6d62_7563, of: inbox)
    precondition(unread.descriptorType == typeObjectSpecifier)
    print(
      "Briefing passed for \(gb) GB, speech handoff, daily queries, commands, calendar boundaries and Mail descriptor"
    )
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(identifier: "UTC")
    fmt.dateFormat = "yyyy-MM-dd"
    let speechUsage = DailyUsage(
      records: 50, incoming: 3, outgoing: 2, sent: 1, capped: 0, used: 17, limit: 120,
      contactLimit: 30, zone: "UTC", day: fmt.string(from: Date()))
    d.communications.account[1] = AccountHealth(
      slot: 1, contacts: 3, ending: "0101", away: "Off", connected: true, verified: true,
      running: true, paused: false, latency: 1, usage: speechUsage)
    let spoken = d.liveAnswer("WhatsApp quota")!.speech
    precondition(
      spoken == "Account 1 has 103 of its 120 AI attempts left today." && !spoken.contains("0101"))
    d.communications.account.removeAll()
    precondition(d.spokenQuota.contains("don’t have a current"))
    let line = SpeechProfile().utterance("12 GB · 8 MB/s · 50%", voices: []).speechString
    precondition(line == "12 gigabytes, 8 megabytes per second, 50 percent")
    print("Conversational day summary, spoken quota privacy and unit pronunciation passed.")
    var display = Readout()
    display.total = 1000
    display.free = 270
    precondition(display.diskPercent == 73)
    display.thermal = "Nominal"
    precondition(display.temperatureText == "Nominal")
    display.temperature = 47.7
    precondition(display.temperatureText == "48°C")
    let scores = try JSONDecoder().decode(
      LearningReport.self,
      from: Data(
        #"{"actions":4,"positive":1,"negative":1,"ready":true,"routes":{},"comparison":[],"accounts":[],"actionTests":0}"#
          .utf8))
    precondition(scores.actionTop == nil)
    reading.sample()
    precondition(reading.diskRead == nil && reading.diskWrite == nil)
    // CPU is a delta. Wait for the host tick counters to advance even under build load.
    for _ in 0..<8 {
      try await Task.sleep(for: .milliseconds(250))
      reading.sample()
      if reading.free != nil && reading.cpu != nil && reading.memory != nil { break }
    }
    precondition(reading.free != nil, "Disk statistics unavailable")
    precondition(reading.cpu != nil, "CPU counters did not advance")
    precondition(reading.memory != nil, "VM statistics unavailable")
    print(
      "Telemetry, anomaly baseline, disk projection, read-only commands and emergency routing passed."
    )
    let usage = DailyUsage(
      records: 45, incoming: 10, outgoing: 8, sent: 3, capped: 1, used: 11, limit: 10,
      contactLimit: 5,
      zone: "America/Toronto", day: "2026-07-14")
    precondition(usage.remaining == 0 && usage.fraction == 0)
    let formatter = ISO8601DateFormatter()
    precondition(usage.current(at: formatter.date(from: "2026-07-15T03:59:59Z")!))
    precondition(!usage.current(at: formatter.date(from: "2026-07-15T04:00:00Z")!))
    let midday = formatter.date(from: "2026-07-14T16:00:00Z")!
    book.quotaHistory = (1...3).flatMap { offset -> [QuotaPoint] in
      let start = midday.addingTimeInterval(Double(-offset * 86400))
      return [
        QuotaPoint(date: start, slot: 1, used: 4, zone: usage.zone),
        QuotaPoint(date: start.addingTimeInterval(11 * 3600), slot: 1, used: 5, zone: usage.zone),
      ]
    }
    precondition(book.pace(slot: 1, usage: usage, now: midday).contains("3 comparable days"))
    precondition(!book.pace(slot: 2, usage: usage, now: midday).contains("comparable"))
    let unknown = try JSONDecoder().decode(
      AccountHealth.self,
      from: Data(
        #"{"slot":1,"contacts":2,"ending":"1111","away":"Off","connected":true,"verified":true,"running":true,"paused":true,"usage":null}"#
          .utf8))
    precondition(unknown.today == nil && !unknown.operational && unknown.stateLabel == "Paused")
    print("Quota floor, local reset and unavailable usage passed.")
    let original = ["a.plist": "1"]
    let marks = ["a.plist": "2", "sample.app": "2"]
    var state = SentinelHistory()
    precondition(!state.apply(scan(original, ["visible"])))
    let before = state.full
    precondition(state.apply(scan(marks, ["visible", "new"], full: false)))
    precondition(state.full == before && state.current.count == 2)
    precondition(state.events.filter(\.important).count == 3)
    precondition(!state.apply(scan(marks, ["visible", "new"])))
    precondition(state.apply(scan(marks, ["visible"], firewall: "high")))
    precondition(!state.apply(scan(marks, ["visible"], firewall: "high")))
    state.reminder = Date().addingTimeInterval(-8 * 86400)
    precondition(state.apply(scan(marks, ["visible"], firewall: "high")))
    let topic = ReviewTopic.all[0]
    precondition(state.due(topic))
    state.reviews[topic.id] = ReviewRecord(followUp: false)
    precondition(!state.due(topic))
    state.reviews[topic.id]?.date = Date().addingTimeInterval(-31 * 86400)
    precondition(state.due(topic))
    for i in 0...260 { state.log("test", String(i)) }
    let result = try JSONDecoder().decode(SentinelHistory.self, from: JSONEncoder().encode(state))
    precondition(result.events.count == 250 && result.events.first?.detail == "260")
    print(
      "Sentinel baseline, alert triggers, deduplication, quick refresh, review dates and history retention passed."
    )
  }
}
