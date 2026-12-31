import SwiftUI

struct WhatsAppWorkspace: View {
  @ObservedObject var hub: Communications
  @ObservedObject var care: CareMonitor
  let reply: VoiceReply
  let insights: () -> Void
  let close: () -> Void
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 16) {
        Button(action: close) { Label("Jobs", systemImage: "chevron.left") }.buttonStyle(
          ControlStyle())
        Rectangle().fill(stroke).frame(width: 1, height: 25)
        Image(systemName: "bubble.left.and.bubble.right.fill").font(.title2).foregroundStyle(
          mintLight)
        Text("WhatsApp").font(.system(size: 23, weight: .semibold))
        Spacer()
        if [.chats, .recap, .away, .pair].contains(hub.pane) {
          ForEach(1...2, id: \.self) { key in
            Button {
              if hub.slot != key { hub.open(hub.pane, key) }
            } label: {
              HStack(spacing: 8) {
                Circle().fill(hub.account[key]?.connected == true ? mintLight : steel).frame(
                  width: 6, height: 6)
                Text(accountName(key)).font(.system(size: 13, weight: .medium))
              }.padding(.horizontal, 12).frame(height: 32)
                .background(
                  hub.slot == key ? ice.opacity(0.12) : .clear,
                  in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 8).stroke(
                    hub.slot == key ? ice.opacity(0.6) : stroke))
            }.buttonStyle(.plain).foregroundStyle(hub.slot == key ? ice : steel)
          }
        } else if hub.pane == .queue {
          Text("FIRST NUMBER   /   TORONTO").micro().foregroundStyle(ice)
        } else {
          Label("LOCAL SERVICES", systemImage: "lock.shield").micro().foregroundStyle(steel)
        }
      }.padding(.horizontal, 24).padding(.top, 32).padding(.bottom, 14)
      HStack(spacing: 13) {
        ForEach(Pane.allCases) { p in
          Button {
            if p != hub.pane || hub.preview != nil { hub.open(p) }
          } label: {
            Label(p.rawValue, systemImage: p.icon)
              .font(.system(size: 13, weight: .medium)).padding(.horizontal, 4)
              .frame(height: 42).contentShape(Rectangle())
              .foregroundStyle(p == hub.pane ? ice : steel)
              .overlay(alignment: .bottom) {
                if p == hub.pane {
                  Capsule().fill(ice).frame(height: 2).shadow(color: ice, radius: 5)
                }
              }
          }.buttonStyle(.plain).help(p == .away ? "Out of office and greetings" : p.rawValue)
        }
        Spacer()
        Button("Insights & pause", action: insights).buttonStyle(.plain).foregroundStyle(ice)
        Button {
          if hub.pane == .overview { Task { await hub.check() } } else { hub.open(hub.pane) }
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help("Refresh this view").buttonStyle(.plain).foregroundStyle(steel)
      }.padding(.horizontal, 23)
      Rectangle().fill(stroke).frame(height: 1)
      if hub.pane == .overview {
        overview
      } else if hub.pane == .recap {
        WhatsAppRecap(hub: hub, care: care, reply: reply, slot: hub.slot, revision: hub.revision)
          .id(hub.revision)
      } else if let error = hub.formError {
        VStack(spacing: 20) {
          Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(gold)
          Text(error)
          Button("Reload controls") { hub.open(hub.pane) }.buttonStyle(ControlStyle())
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        if hub.preview != nil {
          Button("←  Back to schedules") { hub.open(.queue) }.padding(10).buttonStyle(.plain)
        }
        LocalForms(
          hub: hub, slot: hub.source, pane: hub.pane, revision: hub.revision,
          contact: hub.contact, preview: hub.preview
        )
        .id(hub.revision).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.background(space).ignoresSafeArea()
      .task {
        await hub.check(minimumAge: 3)
      }
      .sheet(item: $hub.composer) { target in
        ConversationComposer(hub: hub, care: care, target: target)
      }
      .onChange(of: hub.pane) { if hub.pane == .overview { Task { await hub.check() } } }
  }
  func accountName(_ key: Int) -> String {
    let ending = hub.account[key].map { "  ·  " + $0.ending } ?? ""
    return (key == 1 ? "First number" : "Second number") + ending
  }
  var overview: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          Text("Bridge status").font(.system(size: 26, weight: .semibold))
          Spacer()
          if hub.checking { ProgressView().controlSize(.small) }
          Text("LINKED DEVICES").micro().foregroundStyle(steel)
        }
        HStack(spacing: 18) {
          ForEach(1...2, id: \.self) { key in accountPanel(key) }
        }
        HStack(spacing: 20) {
          Image(systemName: "calendar.badge.clock").font(.system(size: 26)).foregroundStyle(ice)
          VStack(alignment: .leading, spacing: 6) {
            Text("Scheduled messages").font(.system(size: 18, weight: .semibold))
            if let queue = hub.queue {
              Text(
                "\(queue.count) records  ·  \(queue.armed) armed  ·  "
                  + (!queue.enabled
                    ? "Sending disabled" : queue.paused ? "Paused" : "Scheduler enabled")
              ).foregroundStyle(steel)
              if let tick = queue.tick {
                Text(
                  "Last worker check "
                    + Date(timeIntervalSince1970: tick).formatted(
                      date: .abbreviated, time: .standard)
                ).font(.caption).foregroundStyle(steel)
              }
            } else {
              Text(hub.errors[3] ?? "Checking queue…").foregroundStyle(steel)
            }
          }
          Spacer()
          Button("Open schedules") { hub.open(.queue) }.buttonStyle(ControlStyle())
        }.padding(22).panel()
        Label(
          "Each number has its own conversations and away settings. Pausing replies leaves schedules unchanged.",
          systemImage: "info.circle"
        )
        .foregroundStyle(steel).font(.callout)
      }.frame(maxWidth: 1140).padding(28).frame(maxWidth: .infinity)
    }
  }
  func accountPanel(_ key: Int) -> some View {
    let info = hub.account[key]
    let tint = key == 1 ? ice : lilac
    return VStack(alignment: .leading, spacing: 16) {
      HStack {
        Image(systemName: "iphone").font(.title2).foregroundStyle(tint)
        Text(accountName(key)).font(.system(size: 18, weight: .semibold))
        Spacer()
        Text("0\(key)").micro(14).foregroundStyle(tint)
      }
      Divider()
      if let info {
        metric(
          "WhatsApp bridge",
          info.connected
            ? info.verified ? "Connected & verified" : "Check verification" : "Disconnected",
          info.connected && info.verified ? mintLight : gold)
        metric(
          "Reply worker", info.running ? info.paused ? "Paused" : "Running" : "Stopped",
          info.running && !info.paused ? mintLight : gold)
        metric("Enrolled chats", String(info.contacts), .white)
        metric("Sassy · Out of office", info.away, tint)
        Divider()
        if let usage = info.today {
          metric("Captured messages", usage.records.formatted(), .white)
          metric(
            "Messages today",
            "\(usage.incoming.formatted()) in  ·  \(usage.outgoing.formatted()) out", .white)
          metric("Verified auto sends today", usage.sent.formatted(), mintLight)
          metric("Daily AI attempts left", usage.quotaLabel, usage.fraction <= 0.1 ? gold : tint)
          ProgressView(value: usage.fraction).tint(usage.fraction <= 0.1 ? gold : tint)
          Text(
            "\(usage.used) AI attempts used. Resets at midnight in \(usage.city). Each chat has a \(usage.contactLimit)-attempt limit and its own send limit. \(usage.capped) chats at a daily limit."
          )
          .font(.caption).foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
        } else {
          Text("Daily usage unavailable. Refresh to retry.").foregroundStyle(gold)
        }
      } else {
        Text(hub.errors[key] ?? "Reading service state…").foregroundStyle(steel).frame(
          minHeight: 112)
      }
      Spacer(minLength: 0)
      HStack {
        Button("Conversations") { hub.open(.chats, key) }.buttonStyle(ControlStyle(primary: true))
        Button("Sassy") { hub.open(.away, key) }.buttonStyle(ControlStyle())
        Button("Bridge") { hub.open(.pair, key) }.buttonStyle(ControlStyle())
      }
    }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
      .background(Lattice().opacity(0.55)).panel()
  }
  func metric(_ title: String, _ value: String, _ color: Color) -> some View {
    HStack {
      Text(title).foregroundStyle(steel)
      Spacer()
      Text(value).foregroundStyle(color).fontWeight(.medium)
    }
  }
}
