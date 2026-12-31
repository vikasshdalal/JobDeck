import SwiftUI

struct HomeSources: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  @ObservedObject var host: PhoneHost
  let now: Date
  @State private var address = ""
  @State private var secret = ""
  @State private var query = ""
  @State private var limit = 30
  @State private var pending: HomeCommand?
  @State private var trusted = false
  @State private var remember = true
  @State private var confirmForget = false
  var config: HomePreferences { station.preferences }
  static let integrations = [
    (
      "Google Home", "cast",
      "Google Cast exposes compatible speakers and displays. It cannot import your entire Google Home household. Add supported Nest devices through Nest."
    ),
    (
      "Ring", "ring",
      "Sign in and verify in Home Assistant. Select motion or doorbell events if available. For camera previews, assign an available camera to a room and open it there."
    ),
    (
      "Kasa", "tplink",
      "Choose TP-Link Smart Home. Pair Kasa switches and any supported energy meters. Check what each switch powers."
    ),
    (
      "Ecovacs", "ecovacs",
      "Link your account in Home Assistant. Supported DEEBOT vacuums can report state. Pause and dock depend on model support."
    ),
    (
      "Google Nest", "nest",
      "Optional separate integration for supported Google Nest equipment. Account configuration may be required."
    ),
  ]
  var body: some View {
    Panel("Apple Home   /   Pocket") {
      if host.enabled && controls.allowed(.pocket) {
        if station.acceptsRoom {
          Text(
            "Ready until " + LifePlanner.clock(station.roomUntil)
              + " · Pocket → Home controls → Connect or refresh Home → Share one room with Mac")
          Button("Cancel") { station.clearRoom() }
        } else if station.hasRoom(now) {
          Text("Room received. See Overview. Expires at " + LifePlanner.clock(station.roomUntil))
          Button("Erase snapshot") { station.clearRoom() }
        } else {
          Text(
            "Accept one reviewed snapshot for five minutes. Up to ten compatible readings, including accessory and room names. No account access."
          )
          Button("Allow one snapshot") { station.allowRoom() }
        }
      } else {
        Button("Open iPhone sharing settings") { station.model?.open(.phone) }
        Text(
          "Pocket must be paired and sharing on. Device control in Apple Home stays on your phone.")
      }
    }
    Panel("Home Assistant   /   Connect your devices") {
      let root = try? HomeBridge.origin(station.connected ? config.server : address)
      HStack {
        if !station.connected { Button("Use this Mac") { address = HomeBridge.local } }
        if let root {
          Link("Open hub", destination: root)
          Link(
            "Devices & services",
            destination: root.appendingPathComponent("config/integrations/dashboard"))
        }
      }
      DisclosureGroup("Set up a hub and link your vendor accounts") {
        VStack(alignment: .leading, spacing: 10) {
          Link(
            "Home Assistant OS for Mac · installation guide",
            destination: URL(string: "https://www.home-assistant.io/installation/macos/")!)
          Text(
            "Use a dedicated hub or an existing server if space is tight. In Home Assistant choose Settings → Devices & services → Add integration. Account consent stays with the vendor."
          )
          ForEach(Self.integrations, id: \.1) { item in
            HStack {
              if let root {
                Link(
                  "Add " + item.0,
                  destination: root.appendingPathComponent("config/integrations/dashboard/add")
                    .appending(queryItems: [URLQueryItem(name: "domain", value: item.1)]))
              } else {
                Text(item.0)
              }
              Link(
                "Guide",
                destination: URL(
                  string: "https://www.home-assistant.io/integrations/" + item.1 + "/")!)
            }
            Text(item.2).font(.callout)
          }
          Link(
            "Set up trusted HTTPS before connecting across the network",
            destination: URL(string: "https://www.home-assistant.io/integrations/http/")!)
          Text(
            "Create a separate non-admin Home Assistant user. In its profile → Security, create a long-lived access token. Revoke it there to end authorization."
          )
        }.padding(.top, 8)
      }
      if !station.keychainNotice.isEmpty { Text(station.keychainNotice).foregroundStyle(ice) }
      if station.connected {
        Text("Session · " + (station.failed ? "Unverified" : config.server))
        if config.autoReconnect == true {
          Text("Reconnect on launch is on. Disconnect pauses it until you use the saved hub again.")
            .foregroundStyle(steel)
        } else {
          Text("Disconnect to switch hubs. Each hub keeps its own assignments and meter settings.")
            .foregroundStyle(steel)
        }
      } else {
        if let saved = config.rememberedHub {
          Text("Keychain · " + saved).textSelection(.enabled)
          HStack {
            Button("Reconnect saved hub") { station.reconnect() }
            Button("Remove saved token") { station.forget(alsoMappings: false) }
          }.disabled(station.checkingKeychain)
        }
        TextField("https://your-home-server", text: $address).onChange(of: address) { _, _ in
          trusted = false
          secret = ""
        }
        SecureField("Home Assistant access token", text: $secret)
        Text(
          "The server returns its full state list. Jobdeck filters supported readings locally. Camera media is requested only when you open a feed or snapshot. Local preferences keep server address and assigned entity IDs. HTTP works only on localhost."
        )
        Toggle("Remember this hub in Mac Keychain and reconnect on launch", isOn: $remember)
        Text(
          "Only a verified token is saved. Remembering another hub replaces the previous token. Device controls and cameras stay off on reconnect."
        ).font(.caption).foregroundStyle(steel)
        Toggle("I verified this server and authorize reading its states", isOn: $trusted)
        Button("Connect read-only") {
          station.connect(address, secret, remember: remember)
          secret = ""
          trusted = false
        }.disabled(
          !trusted || address.isEmpty || secret.isEmpty || station.busy || station.checkingKeychain)
        if !config.server.isEmpty {
          DisclosureGroup("Other saved hubs · \(config.otherHubs?.count ?? 0)") {
            ForEach((config.otherHubs ?? [:]).keys.sorted(), id: \.self) { hub in
              Button(hub) {
                address = hub
                secret = ""
                trusted = false
              }
            }
          }
          Button("Forget all hubs and assignments…") { confirmForget = true }
            .disabled(station.checkingKeychain)
            .confirmationDialog(
              "Remove the Keychain token, saved hub addresses, device mappings, pins and meter selections? Rooms and floor plans stay on this Mac.",
              isPresented: $confirmForget
            ) {
              Button("Forget hubs", role: .destructive) {
                station.forget(alsoMappings: true)
                address = ""
                secret = ""
                trusted = false
              }
            }
        }
      }
    }.onAppear { address = config.server.isEmpty ? HomeBridge.local : config.server }.onDisappear {
      secret = ""
      trusted = false
    }
    if !station.fresh(now) && !config.savedIDs.isEmpty {
      Panel("Saved inventory   /   Offline") {
        Text("Saved entity IDs and room assignments. No live measurements are available.")
          .foregroundStyle(steel)
        TextField("Filter saved devices", text: $query)
        let matches = config.savedIDs.filter {
          query.isEmpty || $0.localizedCaseInsensitiveContains(query)
        }
        ForEach(matches.prefix(limit), id: \.self) { id in
          HStack {
            Text(id).textSelection(.enabled)
            Spacer()
            Text(config.rooms.first { $0.id == config.assigned[id] }?.name ?? "Unassigned")
              .foregroundStyle(ice)
          }
        }
        if matches.count > limit { Button("Show more") { limit += 30 } }
      }
    }
    if station.fresh(now) {
      Panel("Inventory   /   Session controls") {
        Text(
          "Verify the physical device before allowing one action. Do not enable switches attached to critical equipment. No automatic commands or retries."
        ).foregroundStyle(steel)
        TextField("Find a room device by name, ID or type", text: $query)
        let rows = station.inventory.filter {
          query.isEmpty
            || ($0.id + " " + $0.label + " " + $0.kind).localizedCaseInsensitiveContains(query)
        }
        Text("\(rows.count) matching entities")
        ForEach(rows.prefix(limit)) { p in
          Divider()
          HStack {
            VStack(alignment: .leading) {
              Text(p.label).font(.headline)
              Text(p.id).font(.caption).textSelection(.enabled).foregroundStyle(steel)
            }
            Spacer()
            Text(p.reading).foregroundStyle(p.unknown ? gold : ice)
            Picker(
              "Room",
              selection: Binding(
                get: { config.assigned[p.id] },
                set: { value in station.edit { $0.assign(p.id, to: value) } })
            ) {
              Text("Unassigned").tag(UUID?.none)
              ForEach(config.rooms) { r in Text("F\(r.floor+1) · " + r.name).tag(Optional(r.id)) }
            }.labelsHidden().frame(width: 145)
          }
          if !HomeCommand.options(p).isEmpty {
            HStack {
              Toggle(
                "Permit one command",
                isOn: Binding(
                  get: { station.enabled.contains(p.id) }, set: { station.permit(p, $0) }))
              if station.enabled.contains(p.id) {
                ForEach(HomeCommand.options(p)) { c in Button(c.title + "…") { pending = c } }
              }
            }.disabled(station.busy)
          }
        }
        if rows.count > limit { Button("Show more") { limit += 30 } }
      }.alert(
        "Review device command",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { action in
        Button("Authenticate and send") { station.execute(action) }
        Button("Cancel", role: .cancel) {}
      } message: { action in
        Text(
          action.title + " · " + action.point.label + "\n" + action.point.id + "\nCurrent state · "
            + action.point.reading
            + "\nThis changes a real device. Confirm the connected equipment.")
      }
    }
  }
}

struct HomeEnergy: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  let live: [HousePoint]
  var config: HomePreferences { station.preferences }
  @State private var limit = 5.0
  @State private var selection = ""
  var body: some View {
    let meters = live.filter { $0.kWh != nil || $0.watts != nil }
    Panel("Energy   /   Single meter") {
      if meters.isEmpty {
        Text("No current meter. A power switch alone cannot measure energy.")
      } else {
        Picker(
          "Source",
          selection: Binding(
            get: { meters.contains(where: { $0.id == config.meter }) ? config.meter : "" },
            set: { value in
              station.edit { $0.meter = value }
              station.refresh()
            })
        ) {
          Text("Choose one meter").tag("")
          ForEach(meters) { p in Text(p.label + " · " + p.unit).tag(p.id) }
        }
        HStack {
          Text("Flat rate per kWh in your currency")
          TextField(
            "Rate",
            value: Binding(
              get: { config.tariff },
              set: { v in if (0...10000).contains(v) { station.edit { $0.tariff = v } } }),
            format: .number
          ).frame(width: 100)
        }
        if let p = meters.first(where: { $0.id == config.meter }), station.journal.meterID == p.id {
          Text(p.label + " · " + p.reading).font(.title2).foregroundStyle(ice)
          if let w = p.watts {
            Text("Observed peak · " + (station.journal.peak ?? w).formatted() + " W")
            if config.tariff > 0 {
              Text(
                "One hour at this draw · "
                  + (max(0, w) * config.tariff / 1000).formatted(
                    .number.precision(.fractionLength(3))))
            }
          } else if let delta = station.journal.delta, let since = station.journal.since {
            Text("Since " + since.formatted() + " · " + delta.formatted() + " kWh")
            if config.tariff > 0 {
              Text(
                "Estimated energy charge · "
                  + (delta * config.tariff).formatted(.number.precision(.fractionLength(2))))
            }
          }
        }
      }
      Text(
        "Use a single consumption meter to avoid double counting. Session estimates exclude taxes, time-of-use changes and delivery fees. A counter reset begins a new baseline."
      ).foregroundStyle(steel)
    }
    Panel("Appliances   /   Cycle detection") {
      Stepper(
        "Review switches left on for \(config.longOn) minutes",
        value: Binding(get: { config.longOn }, set: { n in station.edit { $0.longOn = n } }),
        in: 15...1440, step: 15)
      ForEach(live.filter { $0.kind == "vacuum" || $0.kind == "running" }) { p in
        Text(p.label + " · " + p.reading)
      }
      let power = meters.filter { $0.watts != nil }
      if !power.isEmpty {
        Picker("Meter", selection: $selection) {
          Text("Choose appliance").tag("")
          ForEach(power) { p in Text(p.label).tag(p.id) }
        }
        Stepper("Run threshold \(Int(limit)) W", value: $limit, in: 1...5000)
        Button("Track cycle") { station.edit { $0.appliances[selection] = limit } }.disabled(
          !power.contains { $0.id == selection })
      }
      ForEach(config.appliances.keys.sorted(), id: \.self) { key in
        HStack {
          Text(key + " · " + (config.appliances[key] ?? 0).formatted() + " W")
          Spacer()
          Text((station.journal.cycles[key]?.samples ?? 0) >= 3 ? "Run observed" : "Waiting")
          Button("Stop") { station.edit { $0.appliances[key] = nil } }
        }
      }
      Text(
        "After three high readings and a cycle of at least two minutes, three low readings flag a possible finish in Overview. Monitoring gaps reset detection."
      ).foregroundStyle(steel)
    }
  }
}

struct HomeUpkeep: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  var points: [HousePoint]
  @State private var name = ""
  @State private var due = Date()
  @State private var days = 0
  @State private var remove: HomeService?
  var body: some View {
    Panel("Maintenance   /   Local schedule") {
      TextField("Filter, battery, maintenance or warranty", text: $name)
      HStack {
        DatePicker("Due", selection: $due, displayedComponents: .date).fixedSize()
        Stepper(days == 0 ? "One time" : "Every \(days) days", value: $days, in: 0...3650)
        Button("Add") {
          station.edit { $0.services.append(HomeService(title: name, due: due, interval: days)) }
          name = ""
        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 90)
      }
      ForEach(station.preferences.services.sorted { $0.due < $1.due }) { s in
        let closed = s.done != nil && s.interval == 0
        HStack {
          VStack(alignment: .leading) {
            Text(s.title)
            Text(
              (closed ? "Complete" : "Due " + s.due.formatted(date: .abbreviated, time: .omitted))
                + (s.interval > 0 ? " · every \(s.interval) days" : "")
            )
            .foregroundStyle(!closed && s.due <= Date() ? gold : steel)
            if let done = s.done { Text("Last completed " + done.formatted()).font(.caption) }
          }
          Spacer()
          if !closed { Button("Done") { station.edit { $0.complete(s.id, at: .now) } } }
          Button("Remove") { remove = s }
        }
      }
      Text("Stored on this Mac. No calendar entries or notifications are created.").foregroundStyle(
        steel)
    }.confirmationDialog(
      "Remove maintenance entry?",
      isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
      presenting: remove
    ) { item in
      Button("Remove", role: .destructive) {
        station.edit { $0.services.removeAll { $0.id == item.id } }
      }
    }
    Panel("Device batteries") {
      let cells = points.filter { $0.kind == "battery" }
      if cells.isEmpty { Text("No compatible readings.") }
      ForEach(cells) { p in
        Text(p.label + " · " + p.reading).foregroundStyle((p.number ?? 100) <= 20 ? gold : ice)
      }
    }
  }
}
