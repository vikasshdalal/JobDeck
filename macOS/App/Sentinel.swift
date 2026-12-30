import SwiftUI

struct SentinelLink: View {
  @ObservedObject var monitor: SentinelMonitor
  var open: () -> Void
  var body: some View {
    Button(action: open) {
      HStack {
        Image(systemName: "shield.lefthalf.filled").foregroundStyle(ice)
        Text("Sentinel").font(.system(size: 14, weight: .semibold))
        Spacer()
        if monitor.state.paused || monitor.stale {
          Image(systemName: "clock").foregroundStyle(steel)
        } else if monitor.priorities > 0 {
          Text("\(monitor.priorities)").font(.caption.bold()).foregroundStyle(danger).padding(
            .horizontal, 7
          ).background(danger.opacity(0.16), in: Capsule())
        }
        Image(systemName: "chevron.right").font(.caption)
      }.foregroundStyle(.white).padding(11).background(
        ice.opacity(0.08), in: RoundedRectangle(cornerRadius: 8)
      ).contentShape(Rectangle())
    }.buttonStyle(.plain).help("Security monitoring and private account reviews")
  }
}

private enum SecurityPane: String, CaseIterable {
  case assessment = "Assessment"
  case reviews = "Reviews"
  case activity = "Activity"
  case devices = "Devices"
  case options = "Monitoring"
  var icon: String {
    switch self {
    case .assessment: return "shield"
    case .reviews: return "checklist"
    case .activity: return "waveform.path.ecg"
    case .devices: return "laptopcomputer.and.iphone"
    case .options: return "slider.horizontal.3"
    }
  }
}

private struct SentinelDial: View {
  var number: Int
  var busy: Bool
  var body: some View {
    ZStack {
      Circle().fill(
        RadialGradient(
          colors: [ice.opacity(0.14), .clear], center: .center, startRadius: 0, endRadius: 83))
      ForEach(0..<3) { i in
        Circle().trim(from: 0.05, to: 0.89)
          .stroke(
            ice.opacity(0.75 - Double(i) * 0.2),
            style: StrokeStyle(lineWidth: i == 1 ? 4 : 1, dash: i == 1 ? [2, 5] : [42, 6, 6, 6])
          )
          .rotationEffect(.degrees(110 * Double(i) - 30)).padding(CGFloat(i) * 7)
      }
      VStack(spacing: 2) {
        Image(systemName: "shield.lefthalf.filled").font(.title2).foregroundStyle(ice).shadow(
          color: ice.opacity(0.5), radius: 6)
        Text("\(number)").font(.system(size: 29, weight: .medium, design: .rounded))
          .monospacedDigit()
        Text(busy ? "CHECKING" : "CHECKS").micro(9).foregroundStyle(steel)
      }
    }.frame(width: 130, height: 130).accessibilityElement(children: .combine)
  }
}

struct SentinelWorkspace: View {
  @ObservedObject var monitor: SentinelMonitor
  let model: Dashboard
  @State private var pane = SecurityPane.assessment
  @State private var category = "All"
  @State private var priority: Int?
  @State private var expanded = Set<String>()
  @State private var dueOnly = false
  @State private var deviceName = ""
  @State private var remove: DeviceSummary?
  init(monitor: SentinelMonitor, model: Dashboard) {
    self.monitor = monitor
    self.model = model
    _pane = State(
      initialValue: model.openDevices ? .devices : model.openReviews ? .reviews : .assessment)
  }
  var state: SentinelHistory { monitor.state }
  var rows: [SentinelFinding] {
    state.current.filter {
      (category == "All" || category == $0.category) && (priority == nil || $0.priority == priority)
    }
  }
  func stamp(_ date: Date?) -> String {
    date?.formatted(date: .abbreviated, time: .shortened) ?? "Pending"
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Button {
          model.area = .jobs
        } label: {
          Label("Jobs", systemImage: "chevron.left")
        }.buttonStyle(ControlStyle())
        Rectangle().fill(stroke).frame(width: 1, height: 24)
        Image(systemName: "shield.lefthalf.filled").font(.title2).foregroundStyle(ice)
        Text("Sentinel").font(.system(size: 24, weight: .semibold, design: .rounded))
        Spacer()
        Label(
          state.paused
            ? "PAUSED" : monitor.busy ? "CHECKING" : monitor.stale ? "STALE" : "LOCAL ONLY",
          systemImage: state.paused ? "pause.circle" : "lock"
        ).micro().foregroundStyle(state.paused || monitor.stale ? gold : mintLight)
        Button("Security history") { model.open(.security) }.buttonStyle(ControlStyle(tint: ice))
        Button {
          monitor.export()
        } label: {
          Label("Report", systemImage: "square.and.arrow.up")
        }.buttonStyle(ControlStyle()).disabled(state.full == nil)
        Button {
          Task { await monitor.run() }
        } label: {
          Label(monitor.busy ? "Checking…" : "Run assessment", systemImage: "arrow.clockwise")
        }.buttonStyle(ControlStyle(primary: true)).disabled(monitor.busy)
      }.padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 12)
      HStack(spacing: 24) {
        ForEach(SecurityPane.allCases, id: \.self) { t in
          Button {
            pane = t
          } label: {
            HStack(spacing: 7) {
              Label(t.rawValue, systemImage: t.icon)
              if t == .reviews {
                Text("\(monitor.pendingReviews)").font(.caption.monospacedDigit()).foregroundStyle(
                  gold)
              }
            }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 3).frame(height: 42)
              .contentShape(Rectangle())
              .overlay(alignment: .bottom) {
                if pane == t { Capsule().fill(ice).frame(height: 2).shadow(color: ice, radius: 5) }
              }
          }.buttonStyle(.plain).foregroundStyle(pane == t ? ice : steel)
        }
        Spacer()
      }.padding(.horizontal, 26)
      Rectangle().fill(stroke).frame(height: 1)
      if let problem = monitor.lastFailure ?? monitor.issue {
        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(gold).padding(
          .top, 10)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          switch pane {
          case .assessment: assessment
          case .reviews: reviews
          case .activity: activity
          case .devices: devices
          case .options: options
          }
        }.frame(maxWidth: 1160, alignment: .leading).padding(.horizontal, 26).padding(.vertical, 20)
          .frame(maxWidth: .infinity)
      }.id(pane)
    }.background(
      RadialGradient(
        colors: [ice.opacity(0.055), .clear], center: .topLeading, startRadius: 0, endRadius: 700)
    )
    .onAppear {
      model.openDevices = false
      model.openReviews = false
    }
    .alert(
      "Sentinel",
      isPresented: Binding(get: { monitor.notice != nil }, set: { if !$0 { monitor.notice = nil } })
    ) {
      Button("OK") { monitor.notice = nil }
    } message: {
      Text(monitor.notice ?? "")
    }
    .confirmationDialog(
      "Remove this summary from Jobdeck?",
      isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
      presenting: remove
    ) { item in
      Button("Remove summary", role: .destructive) { monitor.removeDevice(item.id) }
    } message: { _ in
      Text("This only removes the local device record.")
    }
  }
  func heading(_ title: String, _ detail: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.system(size: 23, weight: .semibold)).tracking(-0.5)
      Text(detail).foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
    }
  }
  var hero: some View {
    HStack(spacing: 24) {
      SentinelDial(number: state.current.count, busy: monitor.busy)
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("This Mac").font(.system(size: 21, weight: .semibold))
          #if JOBDECK_SCREENSHOTS
            Text("Example Mac").font(.caption).foregroundStyle(steel)
          #else
            Text(ProcessInfo.processInfo.operatingSystemVersionString).font(.caption)
              .foregroundStyle(steel)
          #endif
          Spacer()
          Text("Full check  ·  " + stamp(state.full)).font(.caption).foregroundStyle(steel)
        }
        HStack(spacing: 10) {
          ForEach(0..<5, id: \.self) { i in
            let color = [danger, gold, steel, ice, mintLight][i]
            let count = state.current.filter { $0.priority == i }.count
            Button {
              priority = priority == i ? nil : i
              category = "All"
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text("\(count)").font(.system(size: 24, weight: .medium, design: .rounded))
                  .foregroundStyle(color)
                Text(["Priority", "Review", "Unknown", "Observed", "Passed"][i]).font(
                  .system(size: 12, weight: .medium)
                ).foregroundStyle(.white.opacity(0.88))
              }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(
                .vertical, 8
              )
              .background(
                color.opacity(priority == i ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 9)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 9).stroke(color.opacity(priority == i ? 0.9 : 0.16)))
            }.buttonStyle(.plain)
          }
        }
        Text(
          "Last scan  ·  " + stamp(state.last) + "    /    "
            + (state.paused
              ? "Automatic monitoring paused" : "Quick checks every 15 min while running")
        ).font(.caption).foregroundStyle(steel)
      }
    }.padding(.horizontal, 23).padding(.vertical, 18).background(Lattice()).panel()
  }
  @ViewBuilder var assessment: some View {
    hero
    HStack {
      Text("Local findings").font(.system(size: 18, weight: .semibold))
      Text("\(rows.count)").foregroundStyle(ice)
      Spacer()
      if category != "All" || priority != nil {
        Button("Clear filters") {
          priority = nil
          category = "All"
        }.buttonStyle(.plain).foregroundStyle(ice)
      }
      Picker("Category", selection: $category) {
        ForEach(["All", "Mac", "Apps", "Network", "Data", "WhatsApp"], id: \.self) {
          Text($0).tag($0)
        }
      }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 465)
    }.padding(.top, 3)
    if rows.isEmpty {
      Text(monitor.busy ? "Reading local settings…" : "No results in this view.").foregroundStyle(
        steel
      ).padding()
    }
    LazyVStack(spacing: 8) {
      ForEach(rows) { row in finding(row) }
    }
    Button("Review passwords, online exposure and account permissions  →") { pane = .reviews }
      .buttonStyle(.plain).foregroundStyle(ice)
  }
  func finding(_ row: SentinelFinding) -> some View {
    let active = expanded.contains(row.id)
    return VStack(alignment: .leading, spacing: 0) {
      Button {
        if active { expanded.remove(row.id) } else { expanded.insert(row.id) }
      } label: {
        HStack(spacing: 14) {
          Image(
            systemName: [
              "exclamationmark.shield.fill", "exclamationmark.circle", "questionmark.circle", "eye",
              "checkmark.circle",
            ][row.priority]
          )
          .foregroundStyle(row.color).font(.system(size: 19)).frame(width: 24)
          VStack(alignment: .leading, spacing: 5) {
            Text(row.title).font(.system(size: 14, weight: .semibold))
            Text(row.evidence).foregroundStyle(steel).font(.system(size: 13)).fixedSize(
              horizontal: false, vertical: true)
          }
          Spacer()
          Text(row.category.uppercased()).micro(9).foregroundStyle(steel)
          Text(row.label).font(.system(size: 12, weight: .medium)).foregroundStyle(row.color)
            .frame(width: 80, height: 24).background(row.color.opacity(0.09), in: Capsule())
          Image(systemName: active ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(
            steel)
        }.padding(15).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if active {
        VStack(alignment: .leading, spacing: 12) {
          Divider()
          if !row.details.isEmpty {
            Text(row.details.joined(separator: "\n")).font(.system(size: 12, design: .monospaced))
              .textSelection(.enabled).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
          }
          Text(row.advice).foregroundStyle(.white.opacity(0.88)).lineSpacing(3).fixedSize(
            horizontal: false, vertical: true)
          HStack {
            Button {
              openSentinelTarget(row.target, model: model)
            } label: {
              Label(
                [
                  "sip": "Apple Support", "activity": "Activity Monitor", "whatsapp": "WhatsApp",
                  "developer": "Developer folder", "applications": "Applications",
                ][row.target] ?? "System Settings", systemImage: "arrow.up.right")
            }.buttonStyle(ControlStyle(tint: ice))
            if row.id == "mirror" || row.id == "backup" {
              Button("Review cloud & backup access") { pane = .reviews }.buttonStyle(ControlStyle())
            }
          }
        }.padding(.horizontal, 18).padding(.bottom, 16)
      }
    }.panel(11)
  }
  @ViewBuilder var reviews: some View {
    heading(
      "Account & privacy reviews",
      "You verify these in the original app or service. Online links open in your browser with no personal search terms. Jobdeck stores only the outcome and date."
    )
    Toggle("Show only due or flagged reviews (\(monitor.pendingReviews))", isOn: $dueOnly)
      .toggleStyle(.switch)
    ForEach(ReviewTopic.all.filter { !dueOnly || state.due($0) }) { topic in
      let record = state.reviews[topic.id]
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(topic.title).font(.headline)
          Text(topic.section.uppercased()).micro(9).foregroundStyle(steel)
          Spacer()
          Text(
            record?.followUp == true
              ? "Follow up"
              : record == nil ? "Not reviewed" : state.due(topic) ? "Due again" : "Reviewed by you"
          ).foregroundStyle(state.due(topic) ? gold : mintLight)
        }
        Text(topic.guidance).foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
        HStack {
          Button {
            openSentinelTarget(topic.target, model: model)
          } label: {
            Label(topic.button, systemImage: topic.online ? "safari" : "arrow.up.right")
          }.buttonStyle(ControlStyle(tint: ice))
          Text(record.map { stamp($0.date) } ?? "Every \(topic.days) days").font(.caption)
            .foregroundStyle(steel)
          Spacer()
          if record != nil {
            Button("Reset") { monitor.review(topic, followUp: nil) }.buttonStyle(.plain)
              .foregroundStyle(steel)
          }
          Button("Follow up") { monitor.review(topic, followUp: true) }.buttonStyle(
            ControlStyle(tint: gold))
          Button("Mark reviewed") { monitor.review(topic, followUp: false) }.buttonStyle(
            ControlStyle(tint: mintLight))
        }
      }.padding(16).panel()
    }
  }
  @ViewBuilder var activity: some View {
    heading(
      "Security activity",
      "The last 250 observations and review changes are stored on this Mac. Check unfamiliar changes before drawing conclusions."
    )
    ForEach(state.events) { event in
      HStack(alignment: .top, spacing: 14) {
        Image(systemName: event.important ? "exclamationmark.circle" : "circle.dotted")
          .foregroundStyle(event.important ? gold : ice)
        VStack(alignment: .leading, spacing: 5) {
          Text(event.title).font(.headline)
          Text(event.detail).foregroundStyle(steel).textSelection(.enabled).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Text(stamp(event.date)).font(.caption.monospacedDigit()).foregroundStyle(steel)
      }.padding(16).panel()
    }
  }
  @ViewBuilder var devices: some View {
    heading(
      "Devices",
      "Only this Mac is monitored here. Install Jobdeck on another Mac and export a Report to import its snapshot. Other devices can be tracked by manual review."
    )
    HStack {
      Image(systemName: "desktopcomputer").font(.title).foregroundStyle(ice)
      Text("This Mac").bold()
      Spacer()
      Text("Last scan  ·  " + stamp(state.last)).foregroundStyle(steel)
      Button("View assessment") { pane = .assessment }.buttonStyle(ControlStyle(tint: ice))
    }.padding(16).panel()
    HStack {
      TextField("Device nickname", text: $deviceName).textFieldStyle(.roundedBorder)
      Button("Add manual device") {
        monitor.addDevice(deviceName)
        deviceName = ""
      }.disabled(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      Button("Import Mac report…") {
        monitor.importDevice(deviceName)
        deviceName = ""
      }.disabled(state.full == nil)
    }.buttonStyle(ControlStyle())
    Text(
      "Imported summaries are unverified snapshots. Use a trusted file. A manual review covers updates, device lock, account access, backup and recovery."
    ).foregroundStyle(steel)
    ForEach(state.devices) { item in
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(item.name).font(.headline)
          Text(item.manual ? "MANUAL" : "SNAPSHOT").micro().foregroundStyle(steel)
          Spacer()
          if item.manual {
            Button("Mark reviewed") { monitor.markDevice(item.id) }.buttonStyle(
              ControlStyle(tint: ice))
          }
          Button("Remove") { remove = item }.buttonStyle(.plain).foregroundStyle(steel)
        }
        Text(
          item.notes.isEmpty
            ? "Not yet reviewed"
            : stamp(item.date)
              + (item.date.timeIntervalSinceNow < -7 * 86400 ? "  ·  Over a week old" : "")
        ).foregroundStyle(gold)
        if !item.manual {
          DisclosureGroup("\(item.flags) to address · \(item.unknown) unknown") {
            Text(item.notes.joined(separator: "\n")).frame(maxWidth: .infinity, alignment: .leading)
              .foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
          }
        }
      }.padding(16).panel()
    }
  }
  @ViewBuilder var options: some View {
    heading(
      "Monitoring",
      "Automatic checks require Jobdeck to be running and the Mac awake. Use Open at Login in the Jobs menu to start with your session."
    )
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Local monitoring").font(.headline)
        Spacer()
        Button(state.paused ? "Resume monitoring" : "Pause monitoring") {
          monitor.toggleMonitoring()
        }.buttonStyle(ControlStyle(tint: ice))
      }
      Text(
        "Changes in watched Applications and launch folders trigger a new check. Jobdeck also checks visible TCP services, launch jobs and storage permissions every 15 minutes, with a full assessment daily and at launch."
      ).foregroundStyle(steel)
      Divider()
      HStack {
        Text("Private macOS alerts").font(.headline)
        Spacer()
        Button(state.alerts ? "Turn off alerts" : "Enable alerts…") {
          Task { await monitor.toggleAlerts() }
        }.buttonStyle(ControlStyle(tint: ice))
      }
      Text(
        "When enabled, notifications flag new network listeners, changes to apps or background jobs and new priority issues. Weekly reminders cover pending reviews. Details stay inside Jobdeck."
      ).foregroundStyle(steel)
      Divider()
      Text("Scope & storage").font(.headline)
      Text(
        "Checks use local system tools with your current permissions. Results may be incomplete. The history file contains local findings, process names, service ports and review dates. Passwords, messages, file contents and network addresses are excluded. Reviews become due every 7 or 30 days. A monthly summary appears in Activity."
      ).foregroundStyle(steel)
      Text(
        "A passed check covers just that observation. Sentinel cannot rule out malware, stolen accounts or undisclosed breaches."
      ).foregroundStyle(gold)
    }.lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(20).panel()
  }
}
