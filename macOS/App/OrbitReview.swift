import SwiftUI
import Charts

struct Episode:Identifiable {
  let first: Moment
  var latest: Date
  var count = 1
  var id:UUID { first.id }
  static func group(_ moments:[Moment])->[Episode] {
    var result = [Episode]()
    var keys = [String:Int]()
    for event in moments.filter(\.warning).sorted(by:{$0.date < $1.date}) {
      let key = event.group + "\n" + event.text
      if let i = keys[key], event.date.timeIntervalSince(result[i].latest) <= 900 {
        result[i].latest = event.date
        result[i].count += 1
      } else {
        keys[key] = result.count
        result.append(Episode(first:event,latest:event.date))
      }
    }
    return result.sorted { $0.latest > $1.latest }
  }
}

struct IncidentReplay: View {
  let model:Dashboard
  @ObservedObject var pulse:Pulse
  @ObservedObject var care:CareMonitor
  var anonymous = false
  @State private var selected:UUID?
  @State private var cursor = 0.0
  @State private var playing = false
  var body:some View {
    let events = pulse.book.events + care.journal.incidents
    let episodes = Array(Episode.group(events).prefix(50))
    if let e = episodes.first(where:{$0.id == selected}) ?? episodes.first {
      let stamp = e.latest.addingTimeInterval(cursor*60)
      let rows = pulse.book.history.filter { abs($0.date.timeIntervalSince(e.latest)) <= 900 }
      let nearby = events.filter { abs($0.date.timeIntervalSince(stamp)) <= 150 }
      VStack(alignment:.leading,spacing:10) {
        Picker("Incident",selection:Binding(get:{e.id},set:{selected=$0;cursor=0;playing=false})){
          ForEach(episodes) { item in
            Text(item.latest.formatted(date:.abbreviated,time:.shortened) + " · " + item.first.group + " ×\(item.count)").tag(item.id)
          }
        }
        if !anonymous { Text(e.first.text).lineLimit(2).foregroundStyle(gold) }
        if !rows.isEmpty {
          Chart {
            ForEach(rows) { sample in
              if let cpu = sample.cpu {
                PointMark(x:.value("Time",sample.date),y:.value("Percent",cpu)).foregroundStyle(by:.value("Metric","CPU"))
              }
              if let ram = sample.memory {
                PointMark(x:.value("Time",sample.date),y:.value("Percent",ram)).foregroundStyle(by:.value("Metric","RAM"))
              }
            }
            RuleMark(x:.value("Cursor",stamp)).foregroundStyle(gold)
          }.chartYScale(domain:0...100).chartXScale(domain:e.latest.addingTimeInterval(-900)...e.latest.addingTimeInterval(900)).frame(height:140)
        } else { Text("No resource samples around this incident.") }
        HStack {
          Button(playing ? "Stop" : "Play"){ if cursor>=15 {cursor = -15};playing.toggle() }
          Slider(value:$cursor,in:-15...15,step:1).accessibilityLabel("Replay minute")
          Text(LifePlanner.clock(stamp)).monospacedDigit()
        }
        Text("Within 2½ min · " + ["Jobs","WhatsApp","Network","Applications","Devices"].map { group in
          "\(group) \(nearby.filter{$0.group == group}.count)"
        }.joined(separator:"   ")).foregroundStyle(ice)
        if !anonymous {
          ForEach(nearby.sorted(by:{$0.date<$1.date}).prefix(4)){ m in
            Text("\(LifePlanner.clock(m.date)) · \(m.group) · \(m.text)").font(.caption).lineLimit(2)
          }
          Button("Inspect related status") { model.open(e.first.group == "WhatsApp" ? .wa : e.first.group == "Network" ? .network : e.first.group == "Jobs" ? .operations : .analysis) }
        }
        Text("Nearby observations may be unrelated. Replay reads history only.").foregroundStyle(steel)
      }.onReceive(Timer.publish(every:0.75,on:.main,in:.common).autoconnect()) { _ in
        if playing {cursor=min(15,cursor+1); if cursor>=15 {playing=false}}
      }.onDisappear{playing=false}
    } else { Text("No recorded warning episodes.") }
  }
}

struct OrbitReview:View {
  @ObservedObject var model:Dashboard
  @ObservedObject var day:DayCenter
  @ObservedObject var controls:ControlRoom
  @ObservedObject var pulse:Pulse
  @ObservedObject var care:CareMonitor
  @State private var minutes = 15.0
  @State private var replay = false
  @State private var extend = true
  @Environment(\.dismiss) private var dismiss
  var body:some View {
    VStack(spacing:16) {
      HStack {
        Text("O R B I T   /   T I M E").micro(14).foregroundStyle(ice)
        Spacer()
        Picker("Mode",selection:$replay){ Text("Preview").tag(false);Text("Replay").tag(true) }.labelsHidden().pickerStyle(.segmented).frame(width:210)
        Button("Close"){dismiss()}.keyboardShortcut(.cancelAction)
      }
      if care.covered { Text("Concealed") }
      else if replay { IncidentReplay(model:model,pulse:pulse,care:care,anonymous:true) }
      else { preview }
    }.padding(24).frame(width:640).background(deck).preferredColorScheme(.dark)
      .buttonStyle(ControlStyle(tint:ice))
  }
  var preview:some View {
    let now = day.now
    let report = model.horizon(at:now)
    let reference = model.makePlan(report)
    let meeting = report.day.meetings.first
    let extra = extend && meeting != nil ? Int(minutes) : 0
    let future = now.addingTimeInterval(extend && meeting != nil ? 0 : minutes*60)
    let projection = model.projectedDay(report,at:future,extensionMinutes:extra)
    let shifted = TaskPlan(tasks:controls.state.deadlines ?? [],day:projection,settings:controls.state.planner ?? PlanSettings(),learn:controls.allowed(.adapt))
    let change = shifted.items.filter { task in
      reference.items.first(where:{$0.id == task.id})?.blocks != task.blocks
    }.count
    let time = now.addingTimeInterval(minutes*60)
    let cpu = MacHistory(pulse.book.history,now:now,days:7).hours.first(where:{$0.id == Calendar.current.component(.hour,from:time) && $0.days >= 2})
    return VStack(alignment:.leading,spacing:12) {
      if meeting != nil { Toggle("Extend first meeting instead of advancing the clock",isOn:$extend) }
      HStack {
        DayDial(today:projection,until:nil,minutes:25).frame(width:250,height:250)
        VStack(alignment:.leading,spacing:9) {
          Text("+\(Int(minutes)) MIN").font(.largeTitle.monospacedDigit().bold()).foregroundStyle(ice)
          if let meeting,extend {Text("New end · "+LifePlanner.clock(meeting.end.addingTimeInterval(minutes*60)))}
          else {Text("At "+LifePlanner.clock(future)+" if no work starts")}
          if projection.known {
            Text("\(projection.free ?? 0) min open · \(change) tasks shifted")
            Text("\(shifted.risks) at risk · \(shifted.booked) min planned")
          } else {Text("Calendar unavailable or outside today.")}
          if let trip = model.personal.trip {
            Text("Leave margin at +\(Int(minutes)) · \(Int(trip.leave.timeIntervalSince(time)/60)) min")
          }
          Text(cpu.map{"Typical CPU · \(Int($0.cpu))% across \($0.days) days"} ?? "CPU forecast · more days needed")
          ForEach(report.quotas,id:\.slot) { q in
            Text("WA \(q.slot) · "+Self.quota(q.usage,now:now,at:time))
          }
        }
      }
      HStack {
        Button("Now"){minutes=0}
        Slider(value:$minutes,in:0...120,step:5).accessibilityLabel("Preview minutes")
        ForEach([15,30,60],id:\.self){ n in Button("+\(n)"){minutes=Double(n)} }
      }
      Text("Simulation only · WhatsApp uses today’s average pace. Quotas reset in each account’s time zone. No tasks, meetings or services change.").font(.caption).foregroundStyle(steel)
    }
  }
  static func quota(_ u:DailyUsage,now:Date,at time:Date)->String {
    guard let zone = TimeZone(identifier:u.zone),u.current(at:time),u.current(at:now) else {return "outside current day"}
    var cal=Calendar(identifier:.gregorian);cal.timeZone=zone
    let elapsed=now.timeIntervalSince(cal.startOfDay(for:now))
    guard elapsed>=3600,u.used>=3 else {return "learning pace"}
    let extra=Int((Double(u.used)*time.timeIntervalSince(now)/elapsed).rounded())
    return "~\(max(0,u.remaining-extra)) attempts left"
  }
}
@MainActor extension Dashboard {
  func projectedDay(_ report:HorizonReport, at time:Date, extensionMinutes:Int)->HorizonDay {
    var plan = report.day.plan
    if let first = report.day.meetings.first,extensionMinutes>0 {
      plan?.meetings.append(.init(slot:DateInterval(start:first.end,duration:Double(extensionMinutes)*60)))
    }
    let defaults=UserDefaults.standard
    return HorizonDay(now:time,plan:plan,start:defaults.object(forKey:"life.start") as? Int ?? 9,
      end:defaults.object(forKey:"life.end") as? Int ?? 17,tasks:controls.state.deadlines ?? [],
      settings:controls.state.planner ?? PlanSettings(),learn:controls.allowed(.adapt))
  }
}
