import SwiftUI

private enum Action: String, Identifiable {
  case run = "Run now"
  case stop_run = "Stop run"
  case start = "Enable"
  case stop = "Pause"
  case archive = "Archive"
  case restore = "Restore job"
  case delete = "Delete"
  var id: String { String(describing: self) }
  var dangerous: Bool { self == .delete || self == .stop_run || self == .archive }
  func explanation(_ job: Job) -> String {
    switch self {
    case .run:
      var text = "This runs the command immediately as your Mac user."
      if !job.enabled && job.kind == "launchd" { text += " It also enables the schedule." }
      if job.manualRun == true {
        text += " The full session will run even outside scheduled hours."
      }
      return text
    case .stop_run:
      return "End the tracked process and keep the schedule."
        + (job.keepAlive == true ? " KeepAlive may relaunch this agent." : "")
    case .stop:
      return job.kind == "cron"
        ? "Disable future runs. A running command will continue."
        : "Unload this agent and stop its schedule until you enable it again."
    case .start: return "Enable future runs. Login and KeepAlive agents may start immediately."
    case .archive:
      return
        "Stop the tracked run and remove its schedule. Settings and logs are kept for restoration."
    case .restore:
      return
        "Restore the saved schedule and its previous enabled or paused state. An enabled agent may start now."
    case .delete:
      return "Remove this schedule. "
        + (job.kind == "cron"
          ? "A crontab backup will be saved. Active commands may continue."
          : "The plist will be moved to Jobdeck trash.")
    }
  }
}

struct Inspector: View {
  @ObservedObject var model: Dashboard
  let job: Job
  @State private var pending: Action?
  @State private var stream = "stdout"
  @State private var log = ""
  @State private var search = ""
  @State private var error: String?
  @State private var request = 0
  @State private var copied = false
  @State private var follow = true
  var filtered: String {
    if search.isEmpty { return log }
    let values = log.components(separatedBy: .newlines).filter {
      $0.localizedCaseInsensitiveContains(search)
    }
    return values.isEmpty ? "No matching lines." : values.joined(separator: "\n")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(job.source.uppercased()).micro().foregroundStyle(ice)
        PhaseBadge(phase: job.phase)
        if let pid = job.pid { Text("PID \(String(pid))").monospacedDigit() }
        if let code = job.lastExit {
          Text("Last exit \(code)").foregroundStyle(job.issue ? gold : steel)
        }
        Spacer()
        if !job.archived {
          Button {
            model.pin(job.id)
          } label: {
            Image(systemName: model.pins.contains(job.id) ? "pin.fill" : "pin")
          }.help(model.pins.contains(job.id) ? "Unpin job" : "Pin job")
        }
        Button("Done") { model.selection = nil }.keyboardShortcut(.cancelAction).disabled(
          model.busy)
      }.buttonStyle(.plain).foregroundStyle(steel)
      Text(job.name).font(.system(size: 22, weight: .semibold)).lineLimit(2).textSelection(.enabled)
      controls
      if let error {
        Text(error).foregroundStyle(danger).lineLimit(3).textSelection(.enabled)
      } else if let note = model.message {
        Text(note).foregroundStyle(mintLight).lineLimit(2)
      }
      if job.archived, let time = job.archivedAt {
        Text("Archived " + Date(timeIntervalSince1970: time).formatted() + " · Schedule removed")
          .foregroundStyle(steel)
      } else if job.kind == "cron" && !job.managed {
        Text("Only runs started in Jobdeck can be tracked and stopped.").foregroundStyle(steel)
      } else if job.status == "disabled" && job.running {
        Text("Schedule paused. The current command is still running.").foregroundStyle(gold)
      }
      VStack(alignment: .leading, spacing: 9) {
        line("Schedule", job.timing)
        line("Directory", job.cwd, path: job.cwd)
        if let path = job.path, !job.archived { line("Plist", path, path: path) }
        ScrollView {
          Text(job.command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(11)
        }.frame(height: 68).background(space, in: RoundedRectangle(cornerRadius: 7))
      }.padding(14).panel(10)
      HStack {
        Picker("Log stream", selection: $stream) {
          Text("Output").tag("stdout")
          Text("Errors").tag("stderr")
        }.labelsHidden().pickerStyle(.segmented).frame(width: 152)
        TextField("Filter log lines", text: $search).textFieldStyle(.roundedBorder).frame(
          width: 145)
        Spacer()
        Toggle("Follow", isOn: $follow).toggleStyle(.checkbox)
        Button {
          request += 1
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help("Reload log")
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(filtered, forType: .string)
          copied = true
        } label: {
          Image(systemName: copied ? "checkmark" : "doc.on.doc")
        }.help("Copy displayed log")
        Button {
          NSWorkspace.shared.selectFile(
            stream == "stdout" ? job.stdout : job.stderr, inFileViewerRootedAtPath: "")
        } label: {
          Image(systemName: "folder")
        }.help("Reveal log in Finder")
          .disabled(
            !FileManager.default.fileExists(atPath: stream == "stdout" ? job.stdout : job.stderr))
      }
      ScrollViewReader { proxy in
        ScrollView {
          Text(filtered).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(
            maxWidth: .infinity, alignment: .leading)
          Color.clear.frame(height: 1).id("end")
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).background(
          .black.opacity(0.36), in: RoundedRectangle(cornerRadius: 9)
        )
        .onChange(of: filtered) {
          if follow { proxy.scrollTo("end", anchor: .bottom) }
          copied = false
        }
        .onChange(of: follow) { if follow { proxy.scrollTo("end", anchor: .bottom) } }
      }
    }.padding(24).frame(
      width: 706, height: min(675, (NSScreen.main?.visibleFrame.height ?? 800) - 65)
    ).background(space)
      .task(id: stream + String(request)) {
        log = "Reading log…"
        repeat {
          do {
            let r = try await Engine.request(["operation": "logs", "id": job.id, "stream": stream])
            guard !Task.isCancelled else { return }
            log = r.text?.isEmpty == false ? r.text! : "Log file is empty."
          } catch { if !Task.isCancelled { log = error.localizedDescription } }
          try? await Task.sleep(for: .seconds(6))
        } while !Task.isCancelled && follow
      }
      .onChange(of: follow) { if follow { request += 1 } }
      .alert(item: $pending) { action in
        let perform = {
          Task { @MainActor in
            self.error = nil
            do {
              try await model.mutate(["operation": "action", "id": job.id, "action": action.id])
            } catch { self.error = error.localizedDescription }
          }
        }
        let yes: Alert.Button =
          action.dangerous
          ? .destructive(Text(action.rawValue)) { _ = perform() }
          : .default(Text(action.rawValue)) { _ = perform() }
        return Alert(
          title: Text(action.rawValue + " • " + job.name + "?"),
          message: Text(action.explanation(job)), primaryButton: yes, secondaryButton: .cancel())
      }
  }
  @ViewBuilder private var controls: some View {
    HStack(spacing: 8) {
      if model.busy {
        ProgressView().controlSize(.small)
        Text("Applying change…")
      } else if !job.controllable {
        Label("Read-only job", systemImage: "lock").foregroundStyle(steel)
      } else if job.archived {
        action(.restore, true)
      } else {
        if job.running { action(.stop_run) } else { action(.run, true) }
        action(job.enabled ? .stop : .start)
        if job.managed {
          Button("Edit") { model.editor = Editor(job: job) }.buttonStyle(ControlStyle())
          Button("Duplicate") { model.editor = Editor(job: job, duplicate: true) }.buttonStyle(
            ControlStyle())
        }
        Spacer()
        action(.archive)
        if job.managed || job.kind == "cron" { action(.delete) }
      }
    }
  }
  private func action(_ a: Action, _ primary: Bool = false) -> some View {
    Button(a.rawValue) { pending = a }.buttonStyle(
      ControlStyle(primary: primary, tint: a.dangerous && a != .archive ? danger : .white))
  }
  func line(_ label: String, _ value: String, path: String? = nil) -> some View {
    HStack {
      Text(label).foregroundStyle(steel).frame(width: 70, alignment: .leading)
      Text(value).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(value)
      Spacer()
      if let path {
        Button {
          NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
        } label: {
          Image(systemName: "folder").foregroundStyle(ice)
        }
        .buttonStyle(.plain).help("Reveal in Finder")
      }
    }
  }
}
