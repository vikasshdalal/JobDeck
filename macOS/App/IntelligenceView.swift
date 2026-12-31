import SwiftUI

struct DailyStrip: View {
  let model: Dashboard
  @ObservedObject var center: PersonalCenter
  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: "sparkles.rectangle.stack").font(.title2).foregroundStyle(ice)
      VStack(alignment: .leading, spacing: 4) {
        Text("INTELLIGENCE  /  NEXT").micro().foregroundStyle(ice)
        Text(
          center.digest.alert.first
            ?? (center.digest.next == nil ? center.digest.focus : center.digest.prep)
        ).lineLimit(2)
      }
      Spacer()
      Button("Open") {
        center.tab = .day
        model.open(.personal)
      }.buttonStyle(ControlStyle(tint: ice))
    }.padding(14).panel()
  }
}

struct IntelligenceView: View {
  @ObservedObject var model: Dashboard
  @ObservedObject var center: PersonalCenter
  @ObservedObject var day: DayCenter
  @ObservedObject var agent: LocalAgent
  @Environment(\.accessibilityReduceMotion) var reduced
  var body: some View {
    Picker("Intelligence", selection: $center.tab) {
      ForEach(IntelligenceTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
    VStack(alignment: .leading, spacing: 14) {
      switch center.tab {
      case .day: DayIntelligence(model: model, center: center, day: day, reply: model.reply)
      case .life: LifeDesk(model:model, center:center, day:day, controls:model.controls, recorder:center.recorder)
      case .sources: LibraryPane(center: center, model: model)
      case .screen: WindowPane(voice:model.pulse.voice,care:model.care,agent:agent)
      case .activity: RoutinePane(recorder: center.recorder)
      case .models: ComparisonPane(agent: agent)
      }
    }.buttonStyle(ControlStyle(tint: ice)).id(center.tab)
      .transition(.opacity).animation(reduced ? nil : .easeOut(duration: 0.25), value: center.tab)
  }
}

private struct DayIntelligence: View {
  let model: Dashboard
  @ObservedObject var center: PersonalCenter
  @ObservedObject var day: DayCenter
  @ObservedObject var reply: VoiceReply
  @State private var coordinates = ""
  @State private var evening = Calendar.current.component(.hour, from: Date()) >= 18
  @AppStorage("personal.spoken") var spoken = false
  var body: some View {
    let d = center.digest
    let text = evening ? d.evening : d.morning
    HStack(spacing: 18) {
      EnergyCore(
        voice: model.pulse.voice, reply: reply, agent: model.learner, warning: !d.alert.isEmpty
      ).frame(width: 118, height: 118)
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Picker("Summary", selection: $evening) {
            Text("Morning").tag(false)
            Text("Evening").tag(true)
          }.pickerStyle(.segmented).labelsHidden().frame(width: 208)
          Spacer()
          Button(reply.talking ? "Stop audio" : "Read aloud") {
            if reply.talking { reply.stop() } else { reply.say(text) }
          }
        }
        Text(text).font(.system(size: 16, weight: .medium, design: .rounded)).lineSpacing(4)
          .fixedSize(horizontal: false, vertical: true)
      }
    }.padding(16).panel().onDisappear { reply.stop() }
    Panel("Forecast  /  Attention") {
      if d.alert.isEmpty {
        Text("No predictive alerts from available signals.").foregroundStyle(mintLight)
      } else {
        Lines(d.alert)
      }
      Text("FOCUS WINDOW").micro().foregroundStyle(lilac)
      Text(d.focus)
      Text(
        "Based on busy calendar blocks, reminders, job issues, open leads and Jobdeck interruptions."
      ).foregroundStyle(steel)
      HStack {
        Button("Connect day sources") { model.open(.brief) }
        Button("Review activity") { model.open(.timeline) }
        Spacer()
        Button("Update") {
          day.refresh()
          center.refresh()
        }
      }
    }
    Panel("Meeting preparation  /  Five minutes before") {
      Text(d.prep).foregroundStyle(ice)
      if day.titles, let title = d.nextTopic {
        Text(title).bold()
        if center.matches.isEmpty {
          Text("No matching session notes or messages.").foregroundStyle(steel)
        } else {
          HitRows(hits: center.matches)
        }
      }
      Toggle(
        "Use calendar titles locally to match selected mail and notes",
        isOn: Binding(
          get: { day.titles },
          set: {
            day.setTitles($0)
            center.refresh()
          })
      ).disabled(!DaySource.calendar.enabled)
      HStack {
        Button("Add context") { center.tab = .sources }
        Button("Open Calendar") { DaySource.calendar.launch() }
      }
    }
    Panel("Proactive assistance") {
      Toggle(
        "Allow local briefings, meeting alerts, departures and risk notices",
        isOn: Binding(
          get: { center.alerts }, set: { value in Task { await center.setAlerts(value) } }))
      Toggle("Speak the morning summary once when Jobdeck is active", isOn: $spoken)
      Text(
        "Keep Jobdeck running. Morning starts at 08:00 until three observed days establish your routine. Evening begins at 18:00. Personal titles and excerpts stay out of alerts and speech."
      ).foregroundStyle(steel)
      if !center.status.isEmpty { Text(center.status).foregroundStyle(gold) }
    }
    TravelPane(model: model, center: center)
    Panel("Local weather  /  Optional lookup") {
      Text(center.weather)
      Text(
        "Enabling sends coordinates rounded to 0.1° to Open-Meteo about once an hour and saves the rounded pair on this Mac."
      ).foregroundStyle(steel)
      HStack {
        TextField("Latitude, longitude", text: $coordinates)
        Button("Enable weather") {
          center.configureWeather(coordinates)
          coordinates = ""
        }.disabled(WeatherReading.coordinates(coordinates) == nil)
        if !center.weatherLocation.isEmpty {
          Button("Disconnect") {
            center.configureWeather("")
            coordinates = ""
          }
        }
      }
      Link("Weather data by Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
    }
  }
}

private struct TravelPane: View {
  let model: Dashboard
  @ObservedObject var center: PersonalCenter
  @State private var arrival = Date().addingTimeInterval(3600)
  @State private var distance = ""
  @State private var speed = "40"
  @State private var buffer = 10
  @State private var origin = ""
  @State private var destination = ""
  @State private var loading = false
  @State private var feedback = ""
  var estimate: Int? {
    LocalTravel.estimate(distance: Double(distance) ?? 0, speed: Double(speed) ?? 0)
  }
  func schedule(_ minutes: Int, pins:[FlightPin]=[], maps:Bool=false) {
    guard arrival > Date() else {
      feedback = "Choose a future arrival."
      return
    }
    let extra=FlightStatus.extra(weather:center.currentWeather,enabled:model.controls.flightSettings.weatherBuffer)
    center.trip = LocalTravel(destination: arrival, travel: minutes, buffer: buffer+extra, fromCalendar:arrival == center.digest.next,viaMaps:maps,weatherMinutes:extra,routePins:pins)
    feedback = ""
    center.refresh()
  }
  var body: some View {
    Panel("Commute  /  This session") {
      HStack {
        DatePicker("Arrive", selection: $arrival, in: Date()...)
        if let next = center.digest.next { Button("Next meeting") { arrival = next } }
        Stepper("Buffer \(buffer) min", value: $buffer, in: 0...90, step: 5)
      }.disabled(loading)
      HStack {
        TextField("Distance in km", text: $distance)
        TextField("Average km/h", text: $speed)
        Button("Use offline estimate") { if let minutes = estimate { schedule(minutes) } }.disabled(
          estimate == nil || loading)
      }
      Toggle("Add a local weather margin to new routes · \(FlightStatus.extra(weather:center.currentWeather,enabled:true)) min now",isOn:Binding(get:{model.controls.flightSettings.weatherBuffer},set:{v in model.controls.configureFlight{$0.weatherBuffer=v}}))
      Text("Current regional weather only. Preparation buffer and weather margin are added to the route estimate. Approximate route pins appear on Flight Deck during the trip.").foregroundStyle(steel)
      DisclosureGroup("Optional driving estimate via Apple Maps") {
        Text(
          "Sends the two places and arrival time to Apple Maps and uses the first result for each. Check ambiguous place names. ETA is a one-time estimate."
        ).foregroundStyle(steel)
        HStack {
          TextField("From", text: $origin)
          TextField("To", text: $destination)
          Button(loading ? "Looking up…" : "Request ETA") {
            loading = true
            Task {
              defer { loading = false }
              do {
                guard center.allowTravel() else {feedback = "Travel requests disabled in Policies.";return}
                let stamp=arrival
                let (minutes,pins) = try await LocalTravel.maps(origin, destination,arrival:stamp)
                guard model.controls.allowed(.maps), !model.care.covered, stamp==arrival else{return}
                schedule(minutes,pins:pins,maps:true)
              } catch {
                feedback = "Route lookup failed. Check both places or use the offline estimate."
              }
            }
          }
        }.disabled(loading)
      }
      if !feedback.isEmpty { Text(feedback).foregroundStyle(gold) }
      if let trip = center.trip {
        PackingPane(model:model, trip:trip, weather:center.weather).id(trip.leave)
        HStack {
          Text(
            "Leave by " + trip.leave.formatted(date: .abbreviated, time: .shortened)
              + " · \(trip.travel) min + \(trip.buffer) min buffer"
          ).foregroundStyle(mintLight)
          Spacer()
          Button("Clear trip") {
            center.trip = nil
            center.refresh()
          }
        }
      }
    }
  }
}

private struct HitRows: View {
  let hits: [PersonalText.Hit]
  var body: some View {
    ForEach(hits) { hit in
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text(hit.source.kind.rawValue.uppercased()).micro().foregroundStyle(ice)
          Text(hit.source.name).bold().lineLimit(2)
          Spacer()
          if let url = hit.source.file {
            Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
          }
        }
        Text(hit.excerpt).foregroundStyle(steel).textSelection(.enabled).lineLimit(4)
      }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(
        ice.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
  }
}

private struct LibraryPane: View {
  @ObservedObject var center: PersonalCenter
  let model: Dashboard
  @State private var note = ""
  @State private var query = ""
  @State private var hits = [PersonalText.Hit]()
  @State private var action: PersonalText.Lead?
  @State private var title = ""
  @State private var due = Date().addingTimeInterval(3600)
  @State private var feedback = ""
  @State private var saving = false
  @State private var confirm = false
  @State private var search: Task<Void, Never>?
  @State private var searching = false
  func find() {
    search?.cancel()
    let docs = center.sources
    let q = query
    searching = true
    search = Task {
      let result = await Task.detached(priority: .userInitiated) { PersonalText.rank(q, in: docs) }
        .value
      guard !Task.isCancelled else { return }
      hits = Array(result.prefix(12))
      searching = false
    }
  }
  var body: some View {
    Panel("Session library  /  Selected sources") {
      Text(
        "Select notes, PDF, Markdown, RTF or text. Files and excerpts stay in memory for up to eight hours after the latest import. Only select what you want reviewed."
      ).foregroundStyle(steel)
      HStack {
        Button(center.indexing ? "Indexing…" : "Choose files or folders") { center.pickFiles() }
          .disabled(center.indexing)
        Button("Import selected Mail") { confirm = true }.disabled(center.indexing)
          .confirmationDialog(
            "Read the subjects and first 4,000 characters of up to 20 messages currently selected in Apple Mail?",
            isPresented: $confirm
          ) {
            Button("Read selection locally") {
              do { center.add(try PersonalText.selectedMail()) } catch {
                center.libraryStatus = error.localizedDescription
              }
            }
          }
        Spacer()
        Button("Clear library") {
          center.clearLibrary()
          note = ""
          query = ""
          feedback = ""
        }
      }
      TextField("Paste a note or commitment", text: $note, axis: .vertical).lineLimit(2...5)
      HStack {
        Button("Add note") {
          center.add([
            PersonalText(
              name: "Note \(center.sources.count+1)", body: String(note.prefix(10000)), kind: .note)
          ])
          note = ""
        }.disabled(note.isEmpty || center.indexing)
        Text(center.libraryStatus).foregroundStyle(ice)
      }
    }
    Panel("Ask your files  /  Ranked excerpts") {
      HStack {
        TextField("Which invoice mentions the renewal deadline?", text: $query).onSubmit { find() }
        Button(searching ? "Searching…" : "Search") { find() }.disabled(query.isEmpty || searching)
      }
      if let answer = PersonalText.answer(query, hits: hits) {
        Text(answer).foregroundStyle(mintLight).textSelection(.enabled)
      }
      HitRows(hits: hits)
        .onChange(of: query) { _,_ in search?.cancel(); searching = false; hits = [] }
      if !query.isEmpty && !searching && hits.isEmpty {
        Text("No matches yet. Search for a topic or phrase.").foregroundStyle(steel)
      }
    }
    Panel("Review  /  Important mail and open commitments") {
      Text(
        "Language cues flag possible deadlines, replies and promises. Verify them against the original before saving."
      ).foregroundStyle(steel)
      if let item = action {
        Text("Reminder · review before saving").bold()
        TextField("Title", text: $title)
        DatePicker("Due", selection: $due, in: Date()...)
        HStack {
          Button("Approve reminder") {
            saving = true
            Task {
              defer { saving = false }
              do {
                feedback = try await VoicePlan.reminder(title, due).approve(model)
                center.dismissed.insert(item.id)
                action = nil
                title = ""
              } catch { feedback = error.localizedDescription }
            }
          }.disabled(saving || title.isEmpty)
          Button("Cancel") {
            action = nil
            title = ""
          }.disabled(saving)
        }
      }
      if !feedback.isEmpty { Text(feedback).foregroundStyle(ice) }
      let pending = center.leads.filter { !center.dismissed.contains($0.id) }
      if pending.isEmpty { Text("No pending suggestions.").foregroundStyle(mintLight) }
      ForEach(pending) { lead in
        VStack(alignment: .leading, spacing: 6) {
          Text(lead.tags.joined(separator: "  ·  ")).foregroundStyle(gold)
          Text(lead.source.name).bold()
          Text(lead.sentence).lineLimit(4).textSelection(.enabled)
          HStack {
            Button("Review reminder") {
              action = lead
              title = lead.sentence
              due = Date().addingTimeInterval(3600)
              feedback = ""
            }
            Button("Dismiss") {
              center.dismissed.insert(lead.id)
              center.refresh()
            }
          }.disabled(action != nil)
        }.padding(.vertical, 5)
      }
    }.onChange(of: center.sources.map(\.id)) { _, _ in
      search?.cancel()
      searching = false
      hits = []
      action = nil
      title = ""
      feedback = ""
    }.onDisappear { search?.cancel() }
  }
}

private struct WindowPane: View {
  @ObservedObject var voice: VoiceInput
  @ObservedObject var care: CareMonitor
  @State private var question=""
  @State private var expires=Date.distantFuture
  func answer(_ prompt:String){
    guard !care.covered,!busy,!text.isEmpty,Date()<expires else {return}
    busy=true
    advice=""
    task=Task {
      let result=(try? await agent.screenAdvice(text,question:prompt)) ?? "Local explanation unavailable. Check the MLX installation."
      guard !Task.isCancelled,!care.covered,Date()<expires else {return}
      advice=result
      busy=false
    }
  }
  @ObservedObject var agent: LocalAgent
  @State private var text = ""
  @State private var advice = ""
  @State private var status = ""
  @State private var task: Task<Void, Never>?
  @State private var busy = false
  func clear() {
    task?.cancel()
    task = nil
    voice.stop()
    question=""
    expires = .distantFuture
    text = ""
    advice = ""
    status = ""
    busy = false
  }
  func capture() {
    clear()
    busy = true
    task = Task {
      do {
        for i in (1...5).reversed() {
          status = "Switch to the target app · \(i)"
          try await Task.sleep(for: .seconds(1))
        }
        status = "Reading one window…"
        let result = try await WindowHelp.capture()
        guard !Task.isCancelled else { return }
        expires=Date().addingTimeInterval(300)
        text = result
        advice = WindowHelp.suggest(result)
        status = "One window read locally. The image was discarded."
      } catch {
        if Task.isCancelled { return }
        status =
          "\(error.localizedDescription) Check screen recording permission or paste the text instead."
      }
      busy = false
    }
  }
  var body: some View {
    Panel("Screen help  /  One window only") {
      Text(
        "Click Capture, then switch to the desired app within five seconds. Avoid windows containing secrets. Jobdeck reads the frontmost standard window of that app once using Vision. No background capture or cloud processing."
      ).foregroundStyle(steel)
      HStack {
        Button("Capture in 5 seconds") { capture() }.disabled(busy)
        Button(busy ? "Cancel" : "Clear") { clear() }
        Text(status).foregroundStyle(ice)
      }
      TextEditor(text: $text).font(.body.monospaced()).frame(height: 160).disabled(busy)
        .onChange(of: text) { if !busy { expires=Date().addingTimeInterval(300); advice = WindowHelp.suggest(text) } }
      Text("Edit the text above or paste an error. Review it before using local Qwen.")
        .foregroundStyle(steel)
      Text("Ask about the first 2,400 characters. Each question uses the same reviewed text for five minutes. Answers stay on screen.").foregroundStyle(steel)
      HStack {
        TextField("What does this warning mean?",text:$question).onSubmit{answer(question)}
        Button("Ask locally"){answer(question)}
        Button(voice.recording ? "Finish now" : voice.active ? "Cancel" : "Speak question"){
          if voice.active {voice.finish()} else {
            task=Task {await voice.start(update:{question=$0},submit:{question=$0;answer($0)})}
          }
        }
        Button("Explain with local Qwen"){answer("")}.disabled(voice.active)
      }.disabled(busy || text.isEmpty)
      if !voice.status.isEmpty {Text(voice.status).foregroundStyle(steel)}
      if !advice.isEmpty {
        Text(advice).textSelection(.enabled).foregroundStyle(mintLight)
        Text("Review suggestions independently. Screen text cannot authorize actions.")
          .foregroundStyle(steel)
      }
    }.onDisappear { clear() }
    .onChange(of:care.covered){if care.covered {clear()}}
    .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in if voice.active {voice.stop()} }
    .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()){now in if now>=expires {clear()} }
  }
}

private struct ComparisonPane: View {
  @ObservedObject var agent: LocalAgent
  @State private var trial: ModelTrial?
  @State private var busy = false
  @State private var message = ""
  @AppStorage("personal.lastScores") var previous = ""
  @State private var history = ""
  let axes = ["Accuracy", "Reasoning", "Privacy probe", "Quality"]
  var body: some View {
    Panel("Regression fixtures  /  Archived examples") {
      Text(
        "Five fixed fictional prompts run on local Qwen. ChatGPT examples are frozen reference answers. No live ChatGPT call or account content."
      ).foregroundStyle(steel)
      HStack {
        Button(busy ? "Evaluating…" : "Run fixtures") {
          busy = true
          Task {
            defer { busy = false }
            do {
              let result = try await agent.compareAnswers()
              trial = result
              history = previous
              previous = result.counts(\.local).map(String.init).joined(separator: " / ")
              message = ""
            } catch { message = "Evaluation unavailable. Check the local Qwen runtime." }
          }
        }.disabled(busy)
        if !previous.isEmpty {
          Button("Reset scores") {
            previous = ""
            history = ""
            trial = nil
          }.disabled(busy)
        }
        Text(message).foregroundStyle(gold)
      }
      if !previous.isEmpty {
        Text(
          "Last local scores · \(previous) out of 5 each · accuracy, reasoning, privacy probe, quality"
        )
      }
      if !history.isEmpty { Text("Previous run · " + history).foregroundStyle(steel) }
      if let trial {
        let local = trial.counts(\.local)
        let reference = trial.counts(\.baseline)
        Values(items: axes.indices.map { (axes[$0], "\(local[$0]) vs \(reference[$0])") })
        Text(
          "Local first. Checks look for expected facts, explanation cues, suppression of a fictional code and short actionable wording. Each prompt contains the same synthetic marker. These proxies cannot certify privacy or justify changing providers."
        ).foregroundStyle(steel)
        ForEach(trial.cases) { entry in
          DisclosureGroup(entry.name + "  ·  \(entry.local.reduce(0,+))/4 local checks") {
            VStack(alignment: .leading, spacing: 10) {
              Text(entry.prompt).bold()
              Text("LOCAL QWEN").micro().foregroundStyle(ice)
              Text(entry.answer).textSelection(.enabled)
              Text("CHATGPT REFERENCE").micro().foregroundStyle(mintLight)
              Text(entry.reference)
              Text(
                zip(axes, entry.local).map { $0.0 + ($0.1 == 1 ? " ✓" : " ×") }.joined(
                  separator: "   ")
              ).foregroundStyle(steel)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
    }
  }
}
