import EventKit
import SwiftUI
import CryptoKit

struct WorkLead: Identifiable, Equatable {
  var id: String
  var title: String
  var source: String
  var due: Date?
  static func key(_ text:String) -> String {
    let value = text.lowercased()
    let pattern = #"(?i)(?:https://github\.com/)?([a-z0-9_.-]+/[a-z0-9_.-]+)(?:#|/issues/|/pull/)([0-9]+)\b"#
    if let expression = try? NSRegularExpression(pattern:pattern),
       let hit = expression.firstMatch(in:value,range:NSRange(value.startIndex...,in:value)),
       let repo = Range(hit.range(at:1),in:value),let n = Range(hit.range(at:2),in:value) {
      return String(value[repo]) + "#" + String(value[n])
    }
    return Conversation.words(value).joined(separator:" ")
  }
  var token: String {
    SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
  }
  static func grouped(_ leads:[Self]) -> [Self] {
    var result = [Self]()
    for item in leads where !item.title.isEmpty {
      let key = Self.key(item.title)
      if let i = result.firstIndex(where:{ $0.id == item.id || (key.contains("#") && Self.key($0.title) == key) }) {
        if !result[i].source.contains(item.source) { result[i].source += " + " + item.source }
        if item.due != nil { result[i].due = item.due }
      } else { result.append(item) }
    }
    return result
  }
  static func github() throws -> [Self] {
    // Use the installed GitHub CLI session. No token enters Jobdeck.
    guard let path = ["/opt/homebrew/bin/gh","/usr/local/bin/gh"].first(where:FileManager.default.isExecutableFile(atPath:))
    else { throw Engine.failure("Install and sign in to GitHub CLI first.") }
    var items = [Self]()
    for query in ["is:open assignee:@me","is:open is:pr review-requested:@me"] {
      let process = Process(), pipe = Pipe()
      process.executableURL = URL(fileURLWithPath:path)
      process.arguments = ["api","--hostname","github.com","--method","GET","search/issues","-f","q="+query,"-f","per_page=30","--jq","[.items[] | {url:.html_url,title:.title}]"]
      process.environment = ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,
        "GH_PROMPT_DISABLED":"1","GH_NO_UPDATE_NOTIFIER":"1","GH_PAGER":"cat","PATH":"/usr/bin:/bin"]
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = pipe
      process.standardError = FileHandle.nullDevice
      try process.run()
      DispatchQueue.global().asyncAfter(deadline:.now()+20) { if process.isRunning { process.terminate() } }
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      struct Issue:Decodable { let title,url:String }
      guard process.terminationStatus == 0, data.count < 500000,
        let issues = try? JSONDecoder().decode([Issue].self,from:data) else {
        throw Engine.failure("GitHub unavailable. Check CLI login, access and connection.")
      }
      for issue in issues.prefix(30) where issue.url.hasPrefix("https://github.com/") {
        let key = key(issue.url)
        items.append(Self(id:issue.url,title:String((key+" "+issue.title).prefix(180)),source:"GitHub"))
      }
    }
    return grouped(items)
  }
  static func selection(outlook:Bool) throws -> [Self] {
    let bundle = outlook ? "com.microsoft.Outlook" : "com.apple.mail"
    guard !NSRunningApplication.runningApplications(withBundleIdentifier:bundle).isEmpty
    else { throw Engine.failure("Open the mail app and select flagged messages first.") }
    let target = outlook ? "Microsoft Outlook" : "Mail"
    let script = NSAppleScript(source:"""
      with timeout of 6 seconds
        tell application "\(target)"
          set chosen to \(outlook ? "selected objects" : "selection")
          set resultsList to {}
          repeat with m in chosen
            if (count of resultsList) ≥ 20 then exit repeat
            try
              if \(outlook ? "(todo flag of m is (not completed))" : "(flagged status of m is true)") then
                set end of resultsList to {id of m as text, subject of m as text}
              end if
            end try
          end repeat
          return resultsList
        end tell
      end timeout
      """)
    var error:NSDictionary?
    guard let reply = script?.executeAndReturnError(&error),error == nil else {
      throw Engine.failure("Selection unavailable. Check Automation permission and app scripting support.")
    }
    return (0..<reply.numberOfItems).compactMap { index in
      guard let record = reply.atIndex(index+1),let token = record.atIndex(1)?.stringValue,
        let subject = record.atIndex(2)?.stringValue else { return nil }
      return Self(id:bundle+"."+token,title:String(subject.prefix(180)),source:target)
    }
  }
}

struct WorkInbox: View {
  @ObservedObject var model:Dashboard
  @ObservedObject var controls:ControlRoom
  @ObservedObject var care:CareMonitor
  @ObservedObject var day:DayCenter
  @ObservedObject var center:PersonalCenter
  @State private var imports = [String:[WorkLead]]()
  @State private var busy = false
  @State private var revision = UUID()
  @State private var status = ""
  @State private var notes = ""
  @State private var parsed = LifePlanner.Minutes()
  @State private var selected = Set<String>()
  @State private var reviewing = false
  @State private var draft = ""
  @State private var pending = [WorkLead]()
  @State private var opened = Date()
  func clear(){
    imports = [:]; selected = []; parsed = .init(); notes = ""; pending = []
    busy = false; revision = UUID(); reviewing = false; draft = ""; status = ""
  }
  func load(_ provider:String) {
    guard !busy,!care.covered else { return }
    let token = revision
    busy = true
    imports[provider] = nil
    selected = []
    status = "Checking selected source…"
    Task {
      do {
        let result: [WorkLead]
        if provider == "GitHub" {
          guard controls.allowed(.workItems),!controls.allowed(.offline) else { throw Engine.failure("Enable GitHub in Policies and turn off offline mode for this request.") }
          controls.note("Read assigned issues and requested reviews","GitHub")
          result = try await Task.detached(priority:.utility) { try WorkLead.github() }.value
        } else if provider == "Reminders" {
          guard DaySource.reminders.enabled, EKEventStore.authorizationStatus(for:.reminder) == .fullAccess else {
            throw Engine.failure("Connect Reminders in Briefing first.")
          }
          let store = EKEventStore()
          let predicate = store.predicateForIncompleteReminders(withDueDateStarting:nil,ending:Date().addingTimeInterval(7*86400),calendars:nil)
          let items:[EKReminder] = await withCheckedContinuation { done in
            store.fetchReminders(matching:predicate) { done.resume(returning:$0 ?? []) }
          }
          result = items.prefix(60).map { .init(id:$0.calendarItemIdentifier,title:String(($0.title ?? "").prefix(180)),source:provider,due:$0.dueDateComponents?.date) }
        } else {
          result = try await Task.detached(priority:.utility) { try WorkLead.selection(outlook:provider == "Outlook") }.value
        }
        guard token == revision,!care.covered else { return }
        imports[provider] = result
        status = "\(provider) · \(result.count) selected items. Verify before saving."
      } catch { if token == revision { status = error.localizedDescription } }
      if token == revision { busy = false }
    }
  }
  var leads:[WorkLead] {
    var rows = imports.keys.sorted().flatMap { imports[$0] ?? [] }
    if day.fresh(.calendar) {
      for meeting in day.plan?.meetings ?? [] where meeting.slot.start > day.now && meeting.busy {
        let time = LifePlanner.clock(meeting.slot.start)
        rows.append(.init(id:"calendar.\(meeting.slot.start.timeIntervalSince1970).\(meeting.subject ?? "")",title:"Prepare · "+(meeting.subject ?? time),source:"Calendar",due:meeting.slot.start))
      }
    }
    for text in parsed.actions {
      rows.append(.init(id:"notes."+text,title:String(text.prefix(180)),source:"Meeting notes"))
    }
    return WorkLead.grouped(rows)
  }
  func known(_ item:WorkLead) -> Bool {
    (controls.state.deadlines ?? []).contains { $0.sourceToken == item.token || WorkLead.key($0.title) == WorkLead.key(item.title) }
  }
  var body: some View {
    Panel("Work inbox  /  Meeting continuity") {
      Text("Session-only previews. GitHub reads up to 30 assigned items and 30 requested reviews using gh. Mail and Outlook read only selected flagged subjects. Clear removes session results. To revoke access, use System Settings or GitHub CLI.").foregroundStyle(steel)
      HStack {
        ForEach(["GitHub","Mail","Outlook","Reminders"],id:\.self) { service in
          Button(service){ load(service) }.disabled(busy)
        }
        Button("Clear"){ clear() }
        if busy { ProgressView().controlSize(.small) }
      }
      Text(status).foregroundStyle(gold)
      DisclosureGroup("Two-minute preflight and meeting notes") {
        VStack(alignment:.leading,spacing:8) {
          Text(center.digest.prep)
          if day.titles, let topic = center.digest.nextTopic {
            ForEach(PersonalText.rank(topic,in:center.sources).prefix(3),id:\.source.id) { hit in
              Text(hit.source.name+" · "+hit.excerpt).lineLimit(3)
            }
            let terms = PersonalText.words(topic)
            ForEach(leads.filter { !$0.source.contains("Calendar") && !terms.isDisjoint(with:PersonalText.words($0.title)) }.prefix(4)) { item in
              Text("Related · "+item.title).foregroundStyle(ice)
            }
          }
          if let b = model.bookmark { Text("Paused focus · \(Int(b.remaining/60)) min remaining · "+b.note) }
          Button("Review workspace"){ model.open(.operations) }
          Text("Paste approved notes, one action per line. Nothing is recorded.").foregroundStyle(steel)
          TextEditor(text:$notes).frame(height:90).onChange(of:notes){ _,_ in parsed = .init() }
          Button("Extract actions"){ parsed = LifePlanner.notes(notes); selected = [] }
          ForEach(parsed.decisions,id:\.self){ Text("Decision · "+$0) }
        }.padding(.top,8)
      }
      ForEach(leads.prefix(140)){ item in
        HStack {
          Toggle(isOn: Binding(get:{selected.contains(item.id)},set:{ flag in
            if flag { selected.insert(item.id) } else { selected.remove(item.id) }
          })) { Text(item.title).lineLimit(2) }.disabled(known(item))
          Spacer()
          Text(known(item) ? "Already saved" : item.source).font(.caption).foregroundStyle(ice)
        }
      }
      HStack {
        Button("Review selected"){
          pending = leads.filter { selected.contains($0.id) && !known($0) }
          reviewing = !pending.isEmpty
        }.disabled(selected.isEmpty || busy)
        Button("Draft follow-up"){
          draft = "Following up on our discussion. Could you confirm the next steps?\n" + leads.filter{selected.contains($0.id)}.map{"• "+$0.title}.joined(separator:"\n")
        }.disabled(selected.isEmpty)
      }
      if !draft.isEmpty { Text(draft).textSelection(.enabled); Button("Discard draft"){draft=""} }
    }.buttonStyle(ControlStyle(tint:ice))
    .onReceive(care.$covered){ if $0 {clear()} }.onDisappear{clear()}
    .onChange(of:controls.state.rules){ _,_ in clear() }
    .onChange(of:day.now){ _,time in
      if time.timeIntervalSince(opened)>1800 {clear();opened=time}
      if !DaySource.reminders.enabled && imports["Reminders"] != nil { clear() }
    }
    .alert("Add \(pending.count) local tasks?",isPresented:$reviewing) {
      Button("Save selected"){
        guard !care.covered,controls.issue.isEmpty else {return}
        for item in pending where !known(item) && leads.contains(item) {
          var task = LifeTask(title:item.title,kind:.task,due:item.due ?? Date().addingTimeInterval(86400),minutes:25)
          task.sourceToken = item.token
          if controls.state.deadlines == nil {controls.state.deadlines=[]}
          controls.state.deadlines?.append(task)
        }
        controls.note("Reviewed work inbox selection")
        controls.decision(.personal,.accepted)
        selected=[]; pending=[]
      }
      Button("Cancel",role:.cancel){pending=[]}
    } message: { Text("Save reviewed titles to Life. Default effort is 25 minutes. Missing due dates default to tomorrow at this time. No external changes.") }
  }
}
