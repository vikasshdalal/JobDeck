import SwiftUI
import UniformTypeIdentifiers

struct PrivacyCover: ViewModifier {
  @ObservedObject var care: CareMonitor
  func body(content: Content) -> some View {
    content.disabled(care.covered).accessibilityHidden(care.covered).opacity(care.covered ? 0 : 1)
      .overlay {
        if care.covered {
          ZStack {
            Color.black.ignoresSafeArea()
            Button {
              care.reveal()
            } label: {
              Label("Reveal Jobdeck", systemImage: "lock.shield")
            }.help("Reveal all Jobdeck windows for this display session")
          }
        }
      }
  }
}

enum LinkReview {
  static func flags(_ raw: String) -> [String] {
    let s = raw.lowercased()
    let rules = [
      (
        #"(pass(word|code)|one.time|verification code|seed phrase|sign in|log in|otp\b)"#,
        "Requests about credentials or verification"
      ),
      (
        #"(urgent|immediately|within \d+|suspend|expire|locked|do not tell|keep .*secret)"#,
        "Time pressure or secrecy"
      ),
      (
        #"(wire transfer|gift card|bitcoin|crypto|payment|bank account|refund|invoice)"#,
        "Payment or transfer language"
      ),
      (
        #"(https?://[^/\s]*@|xn--|(?:https?://|^)\d{1,3}(\.\d{1,3}){3}|[\u200b-\u200f\u202a-\u202e])"#,
        "Disguised address, numeric host or invisible characters"
      ),
      (
        #"(bit\.ly/|tinyurl\.com/|t\.co/|http://|\.zip\b|\.dmg\b|\.exe\b|\.pkg\b)"#,
        "Shortened or unencrypted link, archive or installer"
      ),
    ]
    return rules.compactMap { s.range(of: $0.0, options: .regularExpression) == nil ? nil : $0.1 }
  }
}

struct ShieldView: View {
  @ObservedObject var care: CareMonitor
  @ObservedObject var model: Dashboard
  @ObservedObject var pulse: Pulse
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var providers: ProviderChecks
  @State var page = 0
  @State var input = ""
  @State var confirm = false
  var body: some View {
    Picker("Shield", selection: $page) {
      Text("Exposure").tag(0)
      Text("Devices & apps").tag(1)
      Text("Link review").tag(2)
      Text("Files & recovery").tag(3)
    }.pickerStyle(.segmented).labelsHidden()
    if monitor.state.paused {
      Text("Sentinel paused · active checks suspended. Earlier results may be stale.")
        .foregroundStyle(gold)
    }
    if !care.error.isEmpty { Text(care.error).foregroundStyle(gold) }
    Group {
      switch page {
      case 1: hardware
      case 2: links
      case 3: files
      default: exposure
      }
    }.buttonStyle(ControlStyle(tint: ice))
  }
  var exposure: some View {
    Group {
      Panel("Exposure  /  Account reviews") {
        Values(items: [
          ("Priority findings", "\(monitor.priorities)"), ("Due", "\(monitor.pendingReviews)"),
          ("Flagged", "\(monitor.state.reviews.values.filter{$0.followUp}.count)"),
        ])
        Text(providers.breach).foregroundStyle(ice)
        Lines(
          Array(
            pulse.book.events.filter { $0.group == "Identity" }.prefix(4).map {
              $0.date.formatted() + " · " + $0.text
            }))
        Lines(
          ReviewTopic.all.filter { ["Accounts", "Identity"].contains($0.section) }.map {
            $0.title + " · "
              + (monitor.state.reviews[$0.id]?.followUp == true
                ? "Flagged" : monitor.state.due($0) ? "Due" : "Reviewed")
          })
        HStack {
          Button("Authorized checks") { model.open(.identity) }
          Button("Resolve findings") { model.open(.remedy) }
        }
      }
      Panel("Presentation privacy") {
        Toggle(
          "Conceal on external or mirrored displays",
          isOn: Binding(get: { care.shieldEnabled }, set: care.setShield))
        Text(
          "For window sharing or recording on a single internal display use ⇧⌘P before sharing. Reveal restores all Jobdeck windows."
        ).foregroundStyle(steel)
        Button("Conceal now") { care.conceal() }
        CareAlertToggle(care: care)
      }
      Panel("Recent alerts") {
        Lines(
          Array(
            care.journal.incidents.filter { $0.warning }.prefix(12).map {
              $0.date.formatted() + " · " + $0.text
            }))
      }
    }
  }
  var hardware: some View {
    Group {
      Panel("Camera & microphone  /  Default devices") {
        Text(care.sensor)
        Text("Activity depends on device reporting. Check Control Center for current attribution.")
          .foregroundStyle(steel)
        Button("Choose app to track permissions") {
          let p = NSOpenPanel()
          p.allowedContentTypes = [.applicationBundle]
          if p.runModal() == .OK, let url = p.url, let id = Bundle(url: url)?.bundleIdentifier {
            care.journal.watched = id
            care.journal.last?.grants = []
            care.save()
            Task { await care.refresh() }
          }
        }.disabled(care.busy || monitor.state.paused)
        if !care.journal.watched.isEmpty {
          Text(care.journal.watched)
          Lines(care.journal.last?.grants ?? [])
          Button("Stop tracking app") {
            care.journal.watched = ""
            care.journal.last?.grants = []
            care.save()
          }
        }
      }
      Panel("Behavior  /  Resource and network changes") {
        Lines(
          Array(
            (care.journal.incidents + pulse.book.events).filter {
              ["Applications", "Network", "Sensors"].contains($0.group)
            }.sorted { $0.date > $1.date }.prefix(12).map { $0.date.formatted() + " · " + $0.text })
        )
        Button("Inspect network") { model.open(.network) }
      }
      Panel("USB & removable volumes") {
        CareAlertToggle(care: care)
        Text(
          "USB hardware sampled every three minutes. Mounted volumes checked every five seconds. Trust only silences notices."
        ).foregroundStyle(steel)
        if care.journal.last?.usb == nil { Text("USB inventory unavailable") }
        ForEach((care.journal.last?.usb ?? [:]).keys.sorted(), id: \.self) { key in
          trust(key, care.journal.last?.usb?[key] ?? "Device", usb: true)
        }
        ForEach(care.mounted.keys.sorted(), id: \.self) { key in
          trust(key, care.mounted[key] ?? "Volume", usb: false)
        }
        Button("Forget all trusted devices") {
          care.journal.devices = []
          care.journal.trusted = []
          care.save()
        }
      }
    }
  }
  func trust(_ key: String, _ name: String, usb: Bool) -> some View {
    let known = (usb ? care.journal.devices : care.journal.trusted).contains(key)
    return HStack {
      Text(name)
      Spacer()
      Button(known ? "Forget" : "Trust") {
        if usb {
          care.journal.devices = care.journal.devices.filter { $0 != key } + (known ? [] : [key])
        } else {
          care.journal.trusted = care.journal.trusted.filter { $0 != key } + (known ? [] : [key])
        }
        care.save()
      }
    }
  }
  var links: some View {
    Panel("Phishing signals  /  Offline") {
      Text(
        "Paste a suspicious message or URL without passwords or codes. Jobdeck never visits the link."
      ).foregroundStyle(steel)
      TextEditor(text: $input).font(.body.monospaced()).frame(height: 120).disableAutocorrection(
        true)
      if !input.isEmpty {
        let flags = LinkReview.flags(String(input.prefix(16000)))
        Text(
          flags.isEmpty
            ? "No matching signals. This cannot establish safety."
            : "\(flags.count) warning categories"
        ).foregroundStyle(gold)
        Lines(flags)
        Text(
          "Check the sender through a known channel before acting. First 16,000 characters only.")
        Button("Clear") { input = "" }
      }
    }
  }
  var files: some View {
    Group {
      Panel("Sensitive filenames  /  Local only") {
        Button("Select directory for one scan") { Task { await care.inspect("sensitive") } }
          .disabled(care.checkingFiles)
        if let result = care.sensitive {
          Text(
            "\(result.scanned) checked · \(result.flags.count) candidates\(result.partial ? " · partial scan":"")"
          )
          Lines(result.flags)
          Button("Clear results") { care.sensitive = nil }
        }
      }
      Panel("Change bursts  /  Early warning") {
        Text(
          "Review 30 or more metadata changes per sample. Bulk sync can also trigger this signal.")
        HStack {
          Button("Monitor directory") {
            if let url = CareMonitor.pick(
              folder: true, message: "Watch metadata about every 20 seconds while Jobdeck runs")
            {
              care.watchFolder(url)
            }
          }.disabled(monitor.state.paused)
          if let path = care.journal.folder {
            Text(URL(fileURLWithPath: path).lastPathComponent)
            Button("Stop") { care.watchFolder(nil) }
          }
        }
        Text(care.folderStatus)
        CareAlertToggle(care: care)
      }
      Panel("Recovery  /  Isolated file test") {
        Button("Choose backup sample") {
          if let url = CareMonitor.pick(
            folder: false,
            message: "Choose a regular backup file for a temporary copy and byte comparison")
          {
            care.journal.sample = url.path
            care.journal.testResult = nil
            care.journal.testDate = nil
            care.journal.maintenance.weeklyRestore = false
            care.save()
          }
        }.disabled(care.testing)
        if let path = care.journal.sample {
          Text(path).textSelection(.enabled)
          Text(
            (care.journal.testDate?.formatted() ?? "Untested") + " · "
              + (care.journal.testResult ?? "Tests one file only"))
          HStack {
            Button("Test now") { confirm = true }.disabled(care.testing || care.level.rawValue < 2)
            Button("Forget") {
              care.journal.sample = nil
              care.journal.maintenance.weeklyRestore = false
              care.save()
            }.disabled(care.testing)
          }.alert(
            "Copy the backup into temporary storage and compare bytes?", isPresented: $confirm
          ) {
            Button("Cancel", role: .cancel) {}
            Button("Run test") { Task { await care.restore() } }
          }
          Toggle(
            "Repeat every seven days while running",
            isOn: Binding(
              get: { care.journal.maintenance.weeklyRestore },
              set: {
                care.journal.maintenance.weeklyRestore = $0
                care.save()
              })
          ).disabled(
            !care.journal.maintenance.weeklyRestore
              && (care.level.rawValue < 3 || care.journal.testDate == nil))
          Text(
            "In Operations → Routines choose Assist for a manual test or Automate for weekly tests after the first run."
          ).foregroundStyle(steel)
        }
      }
    }
  }
}
