import SwiftUI

struct PilotReview: View {
  @ObservedObject var station: HomeStation
  let spoken: Bool
  var showResult = true
  var body: some View {
    if let plan = station.proposal {
      TimelineView(.periodic(from: .now, by: 1)) { tick in
        Panel("Review   /   Home") {
          Text(plan.detail).textSelection(.enabled)
          if plan.changes.count > 1 {
            Text("Runs in order. If a step fails, earlier changes stay in effect.").foregroundStyle(
              gold)
          }
          HStack {
            Button("Authenticate and send") { station.approve(plan, spoken: spoken) }
              .disabled(station.busy || !plan.validAge || !station.fresh(tick.date))
            Button("Cancel") { station.cancelReview() }
            Text(
              plan.validAge
                ? "Expires in \(max(0,60-Int(tick.date.timeIntervalSince(plan.created)))) s"
                : "Expired · ask again"
            ).foregroundStyle(steel)
          }
        }
      }
    }
    if let camera = station.voiceCamera, !CareMonitor.isHidden {
      RoomFeed(viewer: station.video, camera: camera, station: station)
      Button("Dismiss camera") { station.clearVoiceContext() }
    }
    if showResult && !station.receipt.isEmpty && !CareMonitor.isHidden {
      Text(station.receipt).foregroundStyle(ice)
    }
  }
}

struct HomePilotView: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  let now: Date
  @State private var tab = "Devices"
  @State private var search = ""
  @State private var newOnly = false
  @State private var pending: HousePoint?
  @State private var direct = false
  @State private var limit = 20
  var prefs: HomePreferences { station.preferences }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("HOME PILOT", systemImage: "waveform.circle").foregroundStyle(ice).font(.headline)
        Spacer()
        Text("\(station.directLights.count) DIRECT LIGHTS").micro().foregroundStyle(mintLight)
        if !station.directLights.isEmpty {
          Button("Revoke all") { for id in Array(station.directLights.keys) { station.revoke(id) } }
        }
      }
      Picker("Pilot view", selection: $tab) {
        ForEach(["Devices", "Scenes", "Insights", "Integrations"], id: \.self) { Text($0) }
      }.pickerStyle(.segmented).labelsHidden()
      if tab == "Integrations" {
        PilotIntegrations(station: station, controls: controls, now: now)
      } else if !station.fresh(now) {
        Text("Connect or refresh the hub in Sources to use Pilot.").foregroundStyle(steel)
      } else {
        PilotReview(station: station, spoken: false, showResult:false)
        if tab == "Devices" { devices }
        if tab == "Scenes" { PilotScenes(station: station, controls: controls) }
        if tab == "Insights" { insights }
      }
    }.onDisappear { station.cancelReview() }
      .alert(
        direct ? "Approve one light for direct voice?" : "Allow reviewed requests?",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { p in
        Button(direct ? "Authenticate" : "Enable reviewed requests") {
          guard station.fresh(.now), station.inventory.contains(p) else { return }
          if direct {
            station.enableLight(p)
          } else {
            station.edit { $0.setup.reviewed[p.id] = $0.binding(p) }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { p in
        Text(
          p.label + " · " + p.id + "\n"
            + (direct
              ? "Nearby voices could operate this light while listening. Only approve a noncritical light. Disconnect or revoke to end this grant."
              : "Confirm the actual equipment is safe and noncritical. Voice and scene requests require biometric review unless you separately approve a direct light.")
        )
      }
  }
  @ViewBuilder var devices: some View {
    Panel("Discovery   /   Voice permissions") {
      let rows = station.inventory.filter { p in
        (!newOnly || (!prefs.setup.seen.contains(p.id) && prefs.assigned[p.id] == nil))
          && (search.isEmpty
            || (p.label + " " + p.id + " " + (prefs.setup.aliases[p.id] ?? ""))
              .localizedCaseInsensitiveContains(search))
      }
      Text(
        "Try “turn off the study lights”, “pause the speaker”, “dock the robot” or “show me the entrance camera”. Assign rooms in Sources. Use unique aliases."
      ).foregroundStyle(steel)
      HStack {
        TextField("Find a name, ID or alias", text: $search)
        Toggle("New only", isOn: $newOnly)
        Text("\(rows.count) found")
        Button("Mark shown as seen") {
          station.edit { $0.setup.seen.formUnion(rows.prefix(limit).map(\.id)) }
        }
      }
      ForEach(rows.prefix(limit)) { p in
        Divider()
        PilotDevice(
          station: station, p: p,
          allow: {
            direct = $0
            pending = p
          }
        )
        .id(p.id)
      }
      if rows.count > limit { Button("Show more") { limit += 20 } }
    }
  }
  @ViewBuilder var insights: some View {
    Panel("Attention   /   Current session") {
      if station.insights.alerts.isEmpty {
        Text("No unusual patterns detected in the available readings.")
      }
      ForEach(Array(station.insights.alerts.enumerated()), id: \.offset) { _, line in
        Label(line, systemImage: "exclamationmark.triangle").foregroundStyle(gold)
      }
      Text(
        "Checks long-running loads, empty-room use, sustained spikes and activity while marked away. Verify alerts independently."
      ).foregroundStyle(steel)
    }
    Panel("Power   /   Next 24 hours") {
      if station.insights.costs.isEmpty {
        Text(
          "Waiting for three power readings spanning at least 50 seconds. Power sensors must report W or kW."
        )
      }
      ForEach(station.insights.costs, id: \.self) { Text($0) }
      Text(
        "Assumes the recent time-weighted average continues. Configure the per-kWh rate in Energy. Meter coverage can overlap. History resets on gaps and disconnect."
      ).foregroundStyle(steel)
    }
  }
}
struct PilotDevice: View {
  @ObservedObject var station: HomeStation
  let p: HousePoint
  let allow: (Bool) -> Void
  @State private var alias = ""
  var prefs: HomePreferences { station.preferences }
  var body: some View {
    let allowed = prefs.setup.reviewed[p.id] == prefs.binding(p)
    let direct = station.directLights[p.id] == prefs.binding(p)
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Label(p.label, systemImage: p.glyph).font(.headline)
        Text(p.reading).foregroundStyle(p.unknown ? gold : ice)
        Spacer()
        if let room = prefs.rooms.first(where: { $0.id == prefs.assigned[p.id] }) {
          Text(room.name)
        } else {
          Menu("Assign room") {
            ForEach(prefs.rooms) { room in
              Button(room.name) { station.edit { $0.assign(p.id, to: room.id) } }
            }
          }.disabled(prefs.rooms.isEmpty)
        }
      }
      Text(p.id).font(.caption).foregroundStyle(steel).textSelection(.enabled)
      if ["camera", "vacuum", "light", "switch", "media_player"].contains(p.domain) {
        HStack {
          TextField("Voice alias", text: $alias).frame(maxWidth: 210)
          Button("Save alias") {
            station.revoke(p.id)
            station.edit {
              $0.setup.reviewed[p.id] = nil
              $0.setup.aliases[p.id] = alias.isEmpty ? nil : String(alias.prefix(48))
            }
          }.disabled(alias == (prefs.setup.aliases[p.id] ?? "") || alias.count > 48)
          Spacer()
          if allowed {
            if direct {
              Button("Revoke direct") { station.revoke(p.id) }
            } else if p.domain == "light" {
              Button("Allow direct…") { allow(true) }
            }
            Button("Disable") {
              station.revoke(p.id)
              station.edit { $0.setup.reviewed[p.id] = nil }
            }
          } else {
            Button("Enable for review…") { allow(false) }.disabled(p.unknown)
          }
        }.disabled(station.busy)
        Text(
          direct
            ? "Direct voice · this session"
            : allowed
              ? "Biometric review required"
              : "Voice off · saving a new alias or room resets review access"
        ).font(.caption).foregroundStyle(direct ? mintLight : steel)
      }
    }.onAppear { alias = prefs.setup.aliases[p.id] ?? "" }
  }
}

struct PilotScenes: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  @State private var name = ""
  @State private var trigger = HomeScene.Trigger.manual
  @State private var when = Date()
  @State private var room: UUID?
  @State private var actions = [String: String]()
  @State private var editing: UUID?
  @State private var query = ""
  var prefs: HomePreferences { station.preferences }
  func services(_ p: HousePoint) -> [String] {
    switch p.domain {
    case "light", "switch": return ["turn_on", "turn_off"]
    case "media_player": return ["media_pause"]
    case "vacuum": return ["pause", "return_to_base"]
    default: return []
    }
  }
  var valid: Bool {
    !HomeIntent.key(name).isEmpty && name.count <= 42 && (1...8).contains(actions.count)
      && !prefs.setup.scenes.contains {
        $0.id != editing && HomeIntent.key($0.name) == HomeIntent.key(name)
      } && (![HomeScene.Trigger.occupied, .vacant].contains(trigger) || room != nil)
      && actions.allSatisfy { id, s in
        station.points.contains {
          $0.id == id && prefs.setup.reviewed[id] == prefs.binding($0) && services($0).contains(s)
        }
      }
  }
  func reset() {
    name = ""
    actions = [:]
    trigger = .manual
    editing = nil
    room = nil
    query = ""
  }
  var body: some View {
    Panel("Scenes   /   Review before execution") {
      Text(
        "A matching time, meeting, weather or occupancy signal queues a suggestion. No physical change occurs until biometric approval. Conditions are sampled on hub refresh."
      ).foregroundStyle(steel)
      ForEach(prefs.setup.scenes) { scene in
        HStack {
          VStack(alignment: .leading) {
            Text(scene.name).font(.headline)
            Text(
              "\(scene.actions.count) devices · " + scene.trigger.rawValue
                + (scene.trigger == .time
                  ? String(format: " %02d:%02d", scene.minute / 60, scene.minute % 60) : "")
            ).foregroundStyle(steel)
          }
          Spacer()
          if station.insights.suggested.contains(scene.id) {
            Text("MATCH").micro().foregroundStyle(mintLight)
            Button("Dismiss") { station.dismissScene(scene.id) }
          }
          Button("Review") {
            let result = station.prepare(.scene(HomeIntent.key(scene.name)))
            if station.proposal == nil { feedback = result.text } else { feedback = "" }
          }
          Button("Edit") {
            editing = scene.id
            name = scene.name
            actions = scene.actions
            trigger = scene.trigger
            room = scene.room
            when = Calendar.current.startOfDay(for: .now).addingTimeInterval(
              Double(scene.minute * 60))
          }
          Button("Remove") {
            station.cancelReview()
            station.dismissScene(scene.id)
            station.edit { $0.setup.scenes.removeAll { $0.id == scene.id } }
            if editing == scene.id { reset() }
          }
        }
      }
      if !feedback.isEmpty { Text(feedback).foregroundStyle(gold) }
    }
    Panel(editing == nil ? "New scene" : "Edit scene") {
      HStack {
        TextField("Scene name, e.g. Movie night", text: $name)
        Picker("Suggest", selection: $trigger) {
          ForEach(HomeScene.Trigger.allCases, id: \.self) { Text($0.rawValue) }
        }.frame(maxWidth: 240)
      }
      if trigger == .time {
        DatePicker("Local time", selection: $when, displayedComponents: .hourAndMinute)
      }
      if trigger == .occupied || trigger == .vacant {
        Picker("Room", selection: $room) {
          Text("Choose a room").tag(UUID?.none)
          ForEach(prefs.rooms) { r in Text(r.name).tag(Optional(r.id)) }
        }
      }
      Text(
        "Enable devices in Pilot → Devices. Choose up to eight. Say “run scene” followed by its name."
      ).foregroundStyle(steel)
      TextField("Filter reviewed devices", text: $query)
      ForEach(
        station.points.filter { p in
          prefs.setup.reviewed[p.id] == prefs.binding(p) && !services(p).isEmpty
            && (query.isEmpty || (p.label + " " + p.id).localizedCaseInsensitiveContains(query))
        }.prefix(24)
      ) { p in
        Picker(
          p.label + " · " + p.id,
          selection: Binding(
            get: { actions[p.id] ?? "" }, set: { actions[p.id] = $0.isEmpty ? nil : $0 })
        ) {
          Text("Skip").tag("")
          ForEach(services(p), id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")) }
        }
      }
      HStack {
        Text("\(actions.count)/8")
        Button("Save scene") {
          let scene = HomeScene(
            id: editing ?? UUID(), name: name, actions: actions, trigger: trigger,
            minute: Calendar.current.component(.hour, from: when) * 60
              + Calendar.current.component(.minute, from: when), room: room)
          station.edit {
            $0.setup.scenes.removeAll { $0.id == scene.id }
            $0.setup.scenes.append(scene)
          }
          station.dismissScene(scene.id)
          station.cancelReview()
          reset()
        }.disabled(!valid)
        Button("Clear steps") { actions = [:] }
        Button("Cancel") { reset() }
      }
    }
  }
  @State private var feedback = ""
}

struct PilotIntegrations: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  let now: Date
  @State private var query = ""
  @State private var provider = "tplink"
  @State private var custom = ""
  var prefs: HomePreferences { station.preferences }
  let providers = [
    "tplink": "Kasa / Tapo", "cast": "Google Cast", "nest": "Google Nest", "ring": "Ring",
    "ecovacs": "Ecovacs", "matter": "Matter", "hue": "Philips Hue",
    "homekit_controller": "HomeKit Device", "zha": "Zigbee", "mqtt": "MQTT",
    "other": "Other integration",
  ]
  var body: some View {
    Panel("Integration manager   /   Home Assistant") {
      Text(
        "The hub handles vendor sign-in, installation and removal. For third-party integrations follow the publisher’s setup instructions on the hub. Jobdeck never installs custom code."
      ).foregroundStyle(steel)
      Picker("Provider", selection: $provider) {
        ForEach(providers.keys.sorted(), id: \.self) { Text(providers[$0] ?? $0) }
      }
      if provider == "other" { TextField("Installed integration domain", text: $custom) }
      let domain = provider == "other" ? custom : provider
      HStack {
        Link(
          "Find integrations",
          destination: URL(string: "https://www.home-assistant.io/integrations/")!)
        if let root = try? HomeBridge.origin(prefs.server) {
          Link(
            "Manage on hub",
            destination: root.appendingPathComponent("config/integrations/dashboard"))
          Link("Entities", destination: root.appendingPathComponent("config/entities"))
          if domain.range(of: #"^[a-z][a-z0-9_]{0,63}$"#, options: .regularExpression) != nil {
            Link(
              "Set up on hub",
              destination: root.appendingPathComponent("config/integrations/dashboard/add")
                .appending(queryItems: [URLQueryItem(name: "domain", value: domain)]))
          }
        } else {
          Text("Connect in Sources first.")
        }
      }
    }
    if station.fresh(now) {
      Panel("Inventory   /   \(station.inventory.count) recognized") {
        let counts = Dictionary(grouping: station.inventory, by: \.domain)
        Text(
          counts.keys.sorted().map { $0 + " · " + String(counts[$0]?.count ?? 0) }.joined(
            separator: "    "))
        let missing = Set(prefs.assigned.keys).subtracting(station.inventory.map(\.id))
        if !missing.isEmpty {
          Text("Missing assignments · " + missing.sorted().prefix(20).joined(separator: ", "))
            .foregroundStyle(gold)
        }
        if !station.omitted.isEmpty {
          Text(
            "Unsupported · "
              + station.omitted.keys.sorted().prefix(30).map {
                $0 + " × " + String(station.omitted[$0] ?? 0)
              }.joined(separator: ", ")
          ).foregroundStyle(steel)
        }
      }
      Panel("Additional sensors   /   Read only") {
        Text(
          "Import an unclassified numeric or binary reading by ID. Values stay local. Assign imported readings to rooms in Sources. Removing one keeps its room assignment."
        ).foregroundStyle(steel)
        TextField("Filter by entity ID", text: $query)
        ForEach(
          prefs.setup.extra.sorted().filter {
            query.isEmpty || $0.localizedCaseInsensitiveContains(query)
          }.prefix(30), id: \.self
        ) { id in
          HStack {
            Text(id)
            Spacer()
            Button("Remove") {
              station.edit { _ = $0.setup.extra.remove(id) }
              station.refresh()
            }
          }
        }
        ForEach(
          station.extraCandidates.filter {
            query.isEmpty || $0.id.localizedCaseInsensitiveContains(query)
          }.prefix(30)
        ) { p in
          HStack {
            Text(p.id)
            Spacer()
            Button("Import") {
              station.edit { _ = $0.setup.extra.insert(p.id) }
              station.refresh()
            }
          }
        }
        if station.extraCandidates.isEmpty {
          Text("No additional eligible readings in the latest refresh.").foregroundStyle(steel)
        }
      }.disabled(station.busy)
    }
  }
}
