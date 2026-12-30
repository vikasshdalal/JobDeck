import SwiftUI

struct EditJob: View {
  @ObservedObject var model: Dashboard
  let editor: Editor
  @State private var name: String
  @State private var cwd: String
  @State private var command: String
  @State private var kind: String
  @State private var type: String
  @State private var interval: String
  @State private var time: Date
  @State private var day: Int
  @State private var cron: String
  @State private var error: String?
  @State private var confirm = false
  @FocusState private var focused: Bool
  var editing: Bool { editor.job != nil && !editor.duplicate }
  init(model: Dashboard, editor: Editor) {
    self.model = model
    self.editor = editor
    let j = editor.job
    let schedule = j?.scheduleData
    _name = State(initialValue: (j?.name ?? editor.draftName ?? "") + (editor.duplicate ? " copy" : ""))
    _command = State(initialValue: j?.command ?? "")
    _cwd = State(initialValue: j?.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path)
    _kind = State(initialValue: j?.kind ?? (editor.draftName != nil ? "launchd" : model.page == .cron ? "cron" : "launchd"))
    _type = State(initialValue: editor.draftTime != nil ? "daily" : j?.kind == "cron" ? "interval" : schedule?.type ?? "interval")
    _interval = State(initialValue: String(schedule?.seconds ?? 3600))
    let parts = schedule?.time?.split(separator: ":").compactMap { Int($0) } ?? [9, 0]
    _time = State(
      initialValue: editor.draftTime ?? Calendar.current.date(
        bySettingHour: parts.first ?? 9, minute: parts.last ?? 0, second: 0, of: .now) ?? .now)
    _day = State(initialValue: (schedule?.weekday ?? 1) % 7)
    _cron = State(initialValue: schedule?.expression ?? "0 9 * * 1-5")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("LOCAL AUTOMATION").micro().foregroundStyle(ice)
      Text(editing ? "Edit job" : editor.duplicate ? "Duplicate job" : "New job").font(
        .system(size: 24, weight: .semibold))
      Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 16) {
        GridRow {
          Text("Job name")
          TextField("e.g. Daily report", text: $name).focused($focused)
        }
        GridRow {
          Text("Scheduler")
          Picker("Scheduler", selection: $kind) {
            Text("launchd").tag("launchd")
            Text("cron").tag("cron")
          }.pickerStyle(.segmented).labelsHidden().disabled(editing)
        }
        GridRow {
          Text("Run from")
          HStack {
            TextField("Working directory", text: $cwd)
            Button("Choose…") {
              let panel = NSOpenPanel()
              panel.canChooseDirectories = true
              panel.canChooseFiles = false
              panel.directoryURL = URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath)
              if panel.runModal() == .OK, let url = panel.url { cwd = url.path }
            }
          }
        }
        GridRow(alignment: .top) {
          Text("Command")
          VStack(alignment: .leading) {
            TextEditor(text: $command).font(.system(size: 13, design: .monospaced))
              .scrollContentBackground(.hidden)
              .padding(7).frame(height: 86).background(
                .black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8)
              )
              .overlay(RoundedRectangle(cornerRadius: 8).stroke(stroke))
            Text("Runs through /bin/zsh -lc as your Mac user. Use absolute paths.").font(.caption)
              .foregroundStyle(steel)
          }
        }
        if kind == "cron" {
          GridRow {
            Text("Expression")
            VStack(alignment: .leading) {
              TextField("0 9 * * 1-5", text: $cron)
              Text("Minute   Hour   Day   Month   Weekday   ·   Local time").font(.caption)
                .foregroundStyle(steel)
            }
          }
        } else {
          GridRow {
            Text("Schedule")
            Picker("Schedule", selection: $type) {
              if type == "other" { Text("Choose schedule").tag("other") }
              Text("Interval").tag("interval")
              Text("Daily").tag("daily")
              Text("Weekly").tag("weekly")
              Text("At login").tag("login")
            }.labelsHidden().pickerStyle(.segmented)
          }
          GridRow {
            Text(type == "interval" ? "Every" : "Timing")
            if type == "interval" {
              HStack {
                TextField("3600", text: $interval).frame(width: 110)
                Text("seconds · minimum 60").foregroundStyle(steel)
              }
            } else if type == "login" {
              Text("Runs on load, including when this job is enabled.").foregroundStyle(gold)
            } else if type == "other" {
              Text("Choose a new schedule to replace the custom trigger.").foregroundStyle(gold)
            } else {
              HStack {
                if type == "weekly" {
                  Picker("Day", selection: $day) {
                    ForEach(0..<7, id: \.self) { i in
                      Text(Calendar.current.weekdaySymbols[i]).tag(i)
                    }
                  }.labelsHidden().frame(width: 140)
                }
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                  .labelsHidden()
                Text("Local time").foregroundStyle(steel)
              }
            }
          }
        }
      }.textFieldStyle(.roundedBorder)
      if let error { Text(error).lineLimit(4).foregroundStyle(danger).textSelection(.enabled) }
      Divider()
      HStack {
        if model.busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Cancel") { model.editor = nil }.keyboardShortcut(.cancelAction).buttonStyle(
          ControlStyle())
        Button(editing ? "Save changes" : "Create job") {
          if kind == "launchd" && (type == "login" || (editing && editor.job?.running == true)) {
            confirm = true
          } else {
            save()
          }
        }.buttonStyle(ControlStyle(primary: true)).disabled(kind == "launchd" && type == "other")
      }
    }.padding(26).frame(width: 588).background(space).disabled(model.busy).onAppear {
      focused = true
    }
    .alert("Reload this schedule?", isPresented: $confirm) {
      Button("Cancel", role: .cancel) {}
      Button("Save") { save() }
    } message: {
      Text("Reloading can stop an active run. Login jobs can run immediately when loaded.")
    }
  }
  private func save() {
    let cal = Calendar.current
    let h = cal.component(.hour, from: time)
    let m = cal.component(.minute, from: time)
    let schedule: [String: Any] =
      kind == "cron"
      ? ["expression": cron]
      : [
        "type": type, "time": String(format: "%02d:%02d", h, m), "weekday": day,
        "seconds": interval,
      ]
    let payload: [String: Any] = [
      "name": name, "command": command, "cwd": cwd, "kind": kind, "schedule": schedule,
    ]
    var data: [String: Any] = ["operation": editing ? "update" : "create", "job": payload]
    if editing { data["id"] = editor.job?.id }
    Task {
      do {
        try await model.mutate(data)
        model.editor = nil
      } catch { self.error = error.localizedDescription }
    }
  }
}
