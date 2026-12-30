import SwiftUI

struct FlightSafety: View {
  let model: Dashboard
  @ObservedObject var controls: ControlRoom
  @ObservedObject var care: CareMonitor
  @ObservedObject var flight: FlightCenter
  @State private var date = Date().addingTimeInterval(7 * 86400)
  @State private var provider = "Home Assistant"
  @State private var challenge = ""
  @State private var tested: String?
  let providers = [
    "Home Assistant", "GitHub", "OneDrive", "Breach checks", "WhatsApp 1", "WhatsApp 2", "OpenAI",
  ]
  var body: some View {
    Panel("Control center  /  Live connections") {
      Text(
        "Scope settings apply to Jobdeck. Review provider and macOS grants at their source. Status uses recent evidence only."
      ).foregroundStyle(steel)
      TimelineView(.periodic(from: .now, by: 10)) { tick in
        VStack(alignment: .leading, spacing: 8) {
          ForEach(DaySource.allCases, id: \.self) { s in
            integration(s.rawValue, s.enabled ? model.day.status(s) : "Off", .brief)
          }
          if let expires = model.providers.signInExpiry, model.providers.code != nil {
            Text("Microsoft sign-in expires " + expires.formatted()).foregroundStyle(gold)
          }
          integration("Microphone and voice", "Review access and response settings", .brief)
          integration("Screen capture", "Session only", .personal)
          integration("Scheduler and messaging", "Review independent service controls", .wa)
          integration(
            "Home presence", flight.presence.isEmpty ? "Off" : "One sensor selected", .flight)
          integration("Display sharing", String(model.desk.boards.count) + " boards", .studio)
          let station = model.dwelling
          integration(
            "Home Assistant",
            station.fresh(tick.date) ? "\(station.points.count) current readings" : station.status,
            .smartHome)
          let phone = model.pulse.phone
          integration(
            "Pocket and Watch",
            phone.enabled
              ? (phone.last.map { "Last contact · " + $0.formatted() } ?? "Waiting for contact")
              : "Off", .phone)
          if phone.session.handoff { Text("Handoff ends " + phone.session.shareUntil.formatted()) }
          if station.acceptsRoom { Text("Room access ends " + station.roomUntil.formatted()) }
          ForEach(phone.session.grants) { grant in
            if grant.ticket.pending {
              Text("Pocket request expires " + grant.ticket.expires.formatted())
            }
          }
          ForEach(1...2, id: \.self) { n in
            let hub = model.communications
            let fresh =
              (0...120).contains(tick.date.timeIntervalSince(hub.lastCheck)) && hub.errors[n] == nil
            integration(
              "WhatsApp \(n)",
              fresh ? hub.account[n]?.stateLabel ?? "Unknown" : "No recent verified status", .wa)
          }
          integration(
            "Local AI",
            model.learner.issue ?? (model.learner.learning ? "Learning enabled" : "Learning off"),
            .learning)
          integration(
            "Chief and advisors",
            controls.staffCloud ? "Cloud offered per request" : "Local routing", .chief)
          integration(
            "Shadow AI", controls.allowed(.cloud) ? "Comparisons allowed" : "Local only", .lab)
          integration(
            "Sentinel",
            model.sentinel.state.paused ? "Paused" : model.sentinel.stale ? "Stale" : "Current",
            .shield)
          integration("Operations", care.level.name, .operations)
          integration(
            "Breach checks", model.providers.watching ? "Session active" : "No active session",
            .shield)
          integration(
            "OneDrive", model.providers.checking ? "Checking" : "No persistent sign-in", .shield)
          integration(
            "GitHub", controls.allowed(.workItems) ? "CLI access permitted" : "Off", .personal)
          integration(
            "Maps and weather", controls.allowed(.maps) ? model.personal.currentWeather : "Off",
            .personal)
          integration(
            "Selected evidence", "Review current sources and capture controls", .personal)
          integration(
            "Activity history", model.personal.recorder.enabled ? "Enabled" : "Off", .personal)
        }
      }
      DisclosureGroup("Standing permissions") {
        ForEach(Authority.allCases, id: \.self) { policy in
          Toggle(
            policy.rawValue,
            isOn: Binding(
              get: { controls.state.rules.contains(policy) }, set: { controls.set(policy, $0) })
          )
          .disabled(!controls.issue.isEmpty || (policy == .cloud && controls.allowed(.offline)))
        }
        Text(
          "Re-enabling routines can resume approved schedules. Offline mode overrides cloud comparisons."
        ).foregroundStyle(gold)
      }
      HStack {
        Button("All policies") { model.open(.rules) }
        Button("Emergency controls") { model.open(.privacy) }
        Button("Stop Pocket") { model.pulse.phone.stop() }.disabled(!model.pulse.phone.enabled)
      }
    }
    Panel("Credential review  /  Local reminders") {
      Text(
        "Some services do not expose expiry. Record a review date without entering credentials. This never renews or revokes credentials."
      )
      HStack {
        Picker("Service", selection: $provider) { ForEach(providers, id: \.self) { Text($0) } }
        DatePicker("Review", selection: $date)
        Button("Save") { controls.configureFlight { $0.expirations[provider] = date } }
      }
      ForEach(controls.flightSettings.expirations.keys.sorted(), id: \.self) { key in
        if let expires = controls.flightSettings.expirations[key] {
          HStack {
            Text(key + " · " + expires.formatted()).foregroundStyle(
              expires.timeIntervalSinceNow < 86400 ? gold : steel)
            Button("Remove") { controls.configureFlight { $0.expirations[key] = nil } }
          }
        }
      }
    }
    automation
    Panel("Command boundaries and physical controls") {
      Text(
        "Messages, mail, attachments, Pocket questions and model responses are data. Only your own Briefing input can propose actions. Pasting text yourself counts as input. Always read the preview."
      )
      TextField("Try an untrusted instruction locally", text: $challenge)
      Button("Check as imported content") {
        tested =
          FlightSource.correspondence.permits(challenge)
          ? "Review required" : "Read-only. No action proposed."
        challenge = ""
      }.disabled(challenge.isEmpty)
      if let tested { Text(tested).foregroundStyle(ice) }
      Toggle(
        "Block physical commands for this session",
        isOn: Binding(
          get: { flight.locked },
          set: { v in
            if v { model.dwelling.hide() }
            flight.locked = v
            controls.note(
              v
                ? "Manual override · device permissions cleared"
                : "Manual override lifted · reapproval required")
          }))
      Text(
        "Each supported device change needs an individual grant, a fresh reading, biometrics and verification. Submitted operations may finish. Use the physical device or vendor app for an immediate override."
      ).foregroundStyle(steel)
      Button("Disconnect Home Assistant") { model.dwelling.disconnect() }.disabled(
        !model.dwelling.connected)
    }
    Panel("Recovery  /  Action history") {
      Text(
        "Window undo restores saved geometry. Restore reviewed cache moves in Deep Clean. Job execution, notifications and external requests cannot be recalled. Verify the result before any manual correction."
      )
      HStack {
        Button("Undo layout") { controls.applySpace(true) }.disabled(
          controls.state.previous.isEmpty || !controls.allowed(.workspace) || controls.busy)
        Button("Trash recovery") { model.open(.clean) }
        Button("Release rollback and full audit") { model.open(.rules) }
      }
      Lines(
        controls.state.receipts.prefix(15).map {
          LifePlanner.clock($0.date) + " · " + $0.action + " · " + $0.destination
        })
    }
  }
  func integration(_ name: String, _ status: String, _ page: NexusPage) -> some View {
    HStack {
      Text(name).frame(width: 160, alignment: .leading)
      Text(status).foregroundStyle(steel)
      Spacer()
      Button("Review") {
        if page == .flight { flight.tab = "Now" }
        if page == .personal {
          model.personal.tab =
            name == "Screen capture"
            ? .screen
            : name == "Activity history"
              ? .activity
              : name == "Selected evidence" ? .sources : name == "GitHub" ? .life : .day
        }
        if page == .wa {
          model.communications.open(.overview)
          model.area = .whatsapp
        } else {
          model.open(page)
        }
      }
    }
  }
  var automation: some View {
    Panel("Simulation  /  Collision checks") {
      Text(
        "No commands are run here. Automatic checks sharing a step and time, or workflows targeting the same app at one trigger, are held. Revoke or reschedule one to clear a conflict."
      )
      if controls.flows.isEmpty && care.journal.approvals.isEmpty {
        Text("No approved routines or workflows.").foregroundStyle(steel)
      }
      ForEach(care.journal.approvals) { rule in
        let conflict = care.journal.approvals.contains { FlightStatus.overlapping(rule, $0) }
        DisclosureGroup(rule.title + (conflict ? " · Conflict" : " · Preview")) {
          Text(care.simulate(rule))
          if !controls.allowed(.routines) || care.level.rawValue < 3 {
            Text("Automatic execution is disabled.")
          }
        }.foregroundStyle(conflict ? gold : ice)
      }
      ForEach(controls.flows) { flow in
        let reasons = controls.blockers(flow, automatic: flow.trigger != .manual)
        DisclosureGroup(flow.title + " · " + flow.name + (reasons.isEmpty ? "" : " · Review")) {
          Lines(flow.apps.map { $0.name + ($0.rect == nil ? " · open" : " · open and reposition") })
          Lines(reasons)
          Text(
            "Job and service dependencies are checked only. Undo covers previously captured window positions."
          )
        }.foregroundStyle(reasons.isEmpty ? ice : gold)
      }
      Button("Edit in Operations") { model.open(.operations) }
    }
  }
}
