import SwiftUI

@MainActor extension Dashboard {
  func horizon(at stamp: Date) -> HorizonReport {
    let model = self
    let hub = communications
    var plan = day.fresh(.calendar) ? day.plan : nil
    var checked = hub.lastCheck
    var first = UserDefaults.standard.object(forKey: "life.start") as? Int ?? 9
    var last = UserDefaults.standard.object(forKey: "life.end") as? Int ?? 17
    #if JOBDECK_SCREENSHOTS
      plan = day.plan
      checked = stamp
      first = 9
      last = 17
    #endif
    let tasks = controls.state.deadlines ?? []
    let today = HorizonDay(now: stamp, plan: plan, start: first, end: last, tasks: tasks, settings: controls.state.planner ?? PlanSettings(), learn: controls.allowed(.adapt))
    let accounts = (1...2).compactMap { slot in
      HorizonQuota(
        row: hub.errors[slot] == nil ? hub.account[slot] : nil, checked: checked, now: stamp,
        book: model.pulse.book)
    }
    let launch = LaunchReport.current(model, since: stamp.addingTimeInterval(-300), now: stamp)
    var unread = launch.unread
    var reminders = launch.due
    #if JOBDECK_SCREENSHOTS
      unread = day.unread
      reminders = day.due
    #endif
    let counts = HorizonCounts(
      unread: unread, due: reminders, issues: launch.jobIssues,
      meetings: today.plan?.pending(stamp),
      left: accounts.count == 2 ? accounts.reduce(0) { $0 + $1.usage.remaining } : nil,
      deadlines: tasks.filter { $0.completed == nil }.count)
    return HorizonReport(
      day: today, counts: counts, load: HorizonLoad(model.pulse.reading, trace: model.pulse.trace),
      quotas: accounts)
  }
}

struct HorizonView: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var day: DayCenter
  @ObservedObject var center: PersonalCenter
  @ObservedObject var controls: ControlRoom
  @ObservedObject var reply: VoiceReply
  @State private var expanded = false
  @State private var minutes = 25
  @State private var extra = 15
  @State private var selection: DateInterval?
  @State private var reserve = 10
  @State private var note = ""
  @State private var owner = UUID()
  @State private var speakingSince: Date?
  private var now: Date {
    #if JOBDECK_SCREENSHOTS
      day.now
    #else
      Date()
    #endif
  }
  private var active: Bool { (center.focusUntil ?? .distantPast) > now }
  private var blocked: Bool {
    reply.discreet || model.care.covered || model.pulse.voice.active || active
  }
  private func stop() {
    if reply.owner == owner { reply.stop() }
    speakingSince = nil
  }
  var body: some View {
    let report = model.horizon(at: now)
    let today = report.day
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("DAY • LOCAL TIME", systemImage: "sun.horizon").micro(12).foregroundStyle(ice)
        Text(today.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
          .foregroundStyle(steel)
        Spacer()
        Button(reply.owner == owner ? "Stop recap" : "Speak recap") {
          if reply.owner == owner {
            stop()
          } else if !blocked && !reply.talking {
            speakingSince = Date()
            reply.say(model.horizon(at: now).recap, owner: owner)
          }
        }.disabled(reply.owner != owner && (blocked || reply.talking))
      }
      if blocked {
        Text("Recap silenced during quiet mode, focus, microphone use or privacy cover.")
          .foregroundStyle(steel)
      }
      HStack(spacing: 18) {
        DayDial(today: today, until: center.focusUntil, minutes: minutes).frame(
          width: 260, height: 260)
        opportunity(today).frame(maxWidth: .infinity, alignment: .leading)
      }.padding(18)
        .background(
          LinearGradient(
            colors: [ice.opacity(0.11), space, Color.indigo.opacity(0.12)], startPoint: .topLeading,
            endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18)
        )
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(ice.opacity(0.25)))
      simulation(today)
      interruption(report)
      radar(today)
      quota(report)
      Panel("Mac workload") {
        let r = model.pulse.reading
        HStack {
          Text(report.load.title).font(.headline).foregroundStyle(
            report.load.caution ? gold : mintLight)
          Spacer()
          Button("Mac insights") { model.open(.analysis) }
        }
        Text(report.load.reason)
        Text(
          "CPU \(pct(r.cpu))   /   RAM \(pct(r.memory))   /   \(r.free.map(capacity) ?? "—") free   /   \(r.thermal)"
        ).foregroundStyle(steel)
      }
      Panel("One-minute recap") {
        Text(report.recap).textSelection(.enabled)
        Text("Uses available counts only. Speech stops after one minute or when you leave Horizon.")
          .foregroundStyle(steel)
      }
    }.buttonStyle(ControlStyle(tint: ice))
      .onDisappear { stop() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      ) { _ in stop() }
      .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { stamp in
        if let began = speakingSince,
          blocked || stamp.timeIntervalSince(began) >= 60 || reply.owner != owner
        {
          stop()
        }
        if let until = center.focusUntil, until <= stamp { center.focusUntil = nil }
      }
  }
  func opportunity(_ today: HorizonDay) -> some View {
    let slots = today.matches(minutes)
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Focus window").font(.title2.bold())
        Spacer()
        Stepper("\(minutes) min", value: $minutes, in: 10...180, step: 5).fixedSize()
      }
      if !today.known {
        Text("Availability unknown. Check Calendar in Briefing and working hours in Life.")
          .foregroundStyle(gold)
        Button("Open Briefing") { model.open(.brief) }
      } else {
        Text("\(today.free ?? 0) min open   /   \(slots.count) matching gaps").foregroundStyle(
          mintLight)
        if slots.isEmpty { Text("No matching gap left in working hours.").foregroundStyle(steel) }
        ForEach(slots.prefix(expanded ? slots.count : 4), id: \.self) { slot in
          HStack {
            Image(systemName: "clock").foregroundStyle(ice)
            Text(
              (slot.start == today.now ? "Now" : LifePlanner.clock(slot.start)) + " – "
                + LifePlanner.clock(slot.end))
            Spacer()
            Text("\(Int(slot.duration/60)) min").foregroundStyle(steel)
          }.monospacedDigit()
        }
        if slots.count > 4 {
          Button(expanded ? "Show fewer" : "Show all openings") { expanded.toggle() }
        }
        Text("Busy events only · \(today.plan?.allDay ?? 0) all-day items excluded").font(.caption)
          .foregroundStyle(steel)
      }
      if active {
        Button("End focus") { center.focusUntil = nil }
      } else {
        Button(today.fitsNow(Double(minutes) * 60) ? "Start focus" : "Start anyway") {
          reply.stop()
          model.controls.learnRoutine("focus")
          center.focusUntil = now.addingTimeInterval(Double(minutes) * 60)
        }
        if !today.fitsNow(Double(minutes) * 60) {
          Text("No verified opening right now.").foregroundStyle(gold)
        }
      }
      Text("Focus silences Jobdeck speech and routine alerts.").font(.caption).foregroundStyle(
        steel)
    }
  }
  func simulation(_ today: HorizonDay) -> some View {
    let events = Array(Set(today.meetings)).sorted {
      $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start
    }
    let chosen = selection.flatMap { events.contains($0) ? $0 : nil } ?? events.first
    return Panel("Meeting overrun  /  Preview only") {
      if let event = chosen, let test = today.simulate(event, extra: extra) {
        HStack {
          Picker("Meeting", selection: Binding(get: { event }, set: { selection = $0 })) {
            ForEach(events, id: \.self) { slot in
              Text("\(LifePlanner.clock(slot.start)) – \(LifePlanner.clock(slot.end))").tag(slot)
            }
          }.frame(maxWidth: 305)
          Spacer()
          Stepper("+\(extra) min", value: $extra, in: 5...120, step: 5).fixedSize()
        }
        Values(items: [
          ("New end", LifePlanner.clock(test.extra.end)), ("Free time lost", "\(test.lost) min"),
          ("Overlaps", "\(test.conflicts)"),
          ("Gaps ≥ \(minutes) min", "\(test.gaps.filter{$0.duration >= Double(minutes)*60}.count)"),
        ])
        if let original = today.plan {
          let plan = DayPlan(meetings:original.meetings + [.init(slot:test.extra)],allDay:original.allDay,range:original.range)
          let settings = controls.state.planner ?? PlanSettings()
          let simulated = HorizonDay(now:today.now,plan:plan,start:Calendar.current.component(.hour,from:today.window?.start ?? today.now),end:Calendar.current.component(.hour,from:today.window?.end ?? today.now),tasks:controls.state.deadlines ?? [],settings:settings,learn:controls.allowed(.adapt))
          Text("Plan preview · \(simulated.atRisk.count) at risk plus \(simulated.overdue) overdue · no changes saved").foregroundStyle(ice)
        }
        if test.extra.end > (today.plan?.range.end ?? today.now) {
          Text("Tomorrow’s conflicts are outside this preview.").foregroundStyle(gold)
        }
        if test.conflicts > 0 {
          Text("This extension overlaps another busy event.").foregroundStyle(gold)
        }
      } else {
        Text(today.known ? "No busy meetings remaining today." : "Waiting for Calendar.")
          .foregroundStyle(steel)
      }
    }
  }
  func interruption(_ report: HorizonReport) -> some View {
    Panel("Interruption bookmark  /  This session") {
      if let mark = model.bookmark {
        let changes = report.counts.changes(from: mark.counts)
        HStack {
          Text("Since \(mark.date.formatted(date:.abbreviated,time:.shortened))").foregroundStyle(
            ice)
          if mark.remaining > 0 { Text("· \(Int(ceil(mark.remaining/60))) min paused") }
          Spacer()
          Button("Clear") { model.bookmark = nil }
        }
        if !mark.note.isEmpty { Text(mark.note).textSelection(.enabled) }
        if changes.isEmpty {
          Text("No change in available counts.").foregroundStyle(steel)
        } else {
          Lines(changes)
        }
        if mark.remaining > 0 {
          let fits = report.day.fitsNow(mark.remaining)
          if !fits { Text("Remaining time has no verified opening now.").foregroundStyle(gold) }
          Button(fits ? "Resume focus" : "Resume anyway") {
            reply.stop()
            center.focusUntil = now.addingTimeInterval(mark.remaining)
            model.bookmark = nil
          }.disabled(active)
        }
      } else {
        Text("Keep a private note and compare counts on return. Cleared when Jobdeck quits.")
          .foregroundStyle(steel)
        HStack {
          TextField("Where did you leave off?", text: $note).textFieldStyle(.roundedBorder)
            .onChange(of: note) { _, n in if n.count > 180 { note = String(n.prefix(180)) } }
          Button(active ? "Pause & bookmark" : "Bookmark now") {
            let stamp = now
            model.bookmark = HorizonBookmark(
              now: stamp, until: center.focusUntil, note: note, counts: model.horizon(at: stamp).counts)
            model.controls.learnRoutine("pause")
            center.focusUntil = nil
            note = ""
          }
        }
      }
    }
  }
  func radar(_ today: HorizonDay) -> some View {
    Panel("Deadline radar  /  Life") {
      HStack {
        Text("\(today.overdue) overdue").foregroundStyle(today.overdue > 0 ? gold : mintLight)
        Text(today.known ? "· \(today.atRisk.count) at risk" : "· Fit unknown").foregroundStyle(
          steel)
        Spacer()
        Button("Manage in Life") {
          center.tab = .life
          model.open(.personal)
        }
      }
      if today.deadlines.isEmpty { Text("No open deadlines through today.") }
      ForEach(today.deadlines) { item in
        let late = item.due <= today.now
        let risk = today.atRisk.contains(item.id)
        HStack {
          Image(systemName: late || risk ? "exclamationmark.circle" : "circle").foregroundStyle(
            late || risk ? gold : ice)
          Text(item.title).lineLimit(1)
          Spacer()
          Text(
            "\(item.minutes) min · \(item.due.formatted(date:late ? .abbreviated:.omitted,time:.shortened))"
          )
          Text(late ? "Overdue" : !today.known ? "Unknown" : risk ? "At risk" : "Fits")
            .foregroundStyle(late || risk ? gold : steel)
        }
      }
      if !today.deadlines.isEmpty {
        Text((controls.state.planner ?? PlanSettings()).assumptions).font(
          .caption
        ).foregroundStyle(steel)
      }
    }
  }
  func quota(_ report: HorizonReport) -> some View {
    Panel("WhatsApp  /  AI attempts") {
      HStack {
        Stepper("Keep \(reserve) in reserve per account", value: $reserve, in: 0...500, step: 5)
          .fixedSize()
        Spacer()
        Button("Refresh") { Task { await model.communications.check() } }.disabled(
          model.communications.checking)
      }
      ForEach(1...2, id: \.self) { n in
        if let q = report.quotas.first(where: { $0.slot == n }) {
          HStack {
            Text("Account \(n) · \(q.usage.city)")
            ProgressView(value: q.usage.fraction).tint(mintLight).frame(maxWidth: 160)
            Text("\(q.usage.remaining) left")
            Spacer()
            Text(q.allowance(reserve: reserve)).foregroundStyle(ice)
          }
          Text(q.pace).foregroundStyle(steel)
        } else {
          Text("Account \(n) · No fresh active quota").foregroundStyle(steel)
        }
      }
      Text("Suggested pace to local midnight. Reserve changes this preview only.").font(.caption)
        .foregroundStyle(steel)
    }
  }
}
