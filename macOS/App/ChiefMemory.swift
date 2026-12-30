import SwiftUI

struct KnowledgeDesk: View {
  @ObservedObject var center: ControlRoom
  @State private var entry = blank()
  @State private var editing = false
  @State private var focus = ""
  @State private var query = ""
  @State private var status = ""
  static func blank() -> Thought {
    Thought(
      subject: "", relation: "works on", object: "", fromKind: .person, toKind: .project,
      source: "Owner confirmation", access: .map)
  }
  func clear() {
    entry = Self.blank()
    editing = false
  }
  func store() {
    guard center.remember(entry, editing: editing) else {
      status =
        "Check for duplicates, missing evidence or expired dates. Max 200 links, 100 characters per field and 120 for the source."
      return
    }
    focus = Thought.clean(entry.subject)
    query = ""
    clear()
    status = "Saved locally."
  }
  var body: some View {
    Panel("Approved memory  /  Evidence") {
      Text(
        "Use labels for people, files and events. Keep secrets and message text out. Only approved local links can appear in Briefing or Display."
      ).foregroundStyle(steel)
      HStack {
        Picker(
          "From",
          selection: Binding(get: { entry.fromKind ?? .other }, set: { entry.fromKind = $0 })
        ) {
          ForEach(NodeKind.allCases, id: \.self) { Text($0.rawValue.capitalized) }
        }.frame(width: 180)
        TextField("Subject", text: $entry.subject)
        TextField("Relationship", text: $entry.relation)
      }
      HStack {
        Picker(
          "To", selection: Binding(get: { entry.toKind ?? .other }, set: { entry.toKind = $0 })
        ) {
          ForEach(NodeKind.allCases, id: \.self) { Text($0.rawValue.capitalized) }
        }.frame(width: 180)
        TextField("Value or name", text: $entry.object)
        TextField(
          "Source",
          text: Binding(get: { entry.source ?? "Owner confirmation" }, set: { entry.source = $0 }))
      }
      HStack {
        Picker(
          "Access", selection: Binding(get: { entry.access ?? .local }, set: { entry.access = $0 })
        ) {
          ForEach(FactScope.allCases, id: \.self) { Text($0.rawValue) }
        }.frame(maxWidth: 300)
        Toggle(
          "Expires",
          isOn: Binding(
            get: { entry.expires != nil },
            set: { entry.expires = $0 ? Date().addingTimeInterval(30 * 86400) : nil }))
        if let date = entry.expires {
          DatePicker("Expiry", selection: Binding(get: { date }, set: { entry.expires = $0 }))
            .labelsHidden()
        }
      }
      HStack {
        Button(editing ? "Approve changes" : "Approve and save") { store() }
        Button("Clear") {
          clear()
          status = ""
        }
        Text(status).foregroundStyle(gold)
      }
      Text(
        "Try “remembered Project” in Briefing for links with Briefing access. Expired links are automatically removed."
      ).font(.caption)
    }
    Panel("Relationship map  /  Two steps") {
      let rows = center.state.memories
      let links = Thought.unique(rows.filter { $0.visible(.now) })
      let term = Thought.key(query)
      let hits = rows.filter {
        term.isEmpty
          || ($0.identity + [Thought.key($0.source ?? "")]).contains(where: { $0.contains(term) })
      }
      TextField("Find a fact or source", text: $query)
      let key = Thought.key(focus)
      let selected = links.first { $0.identity[0] == key || $0.identity[2] == key }
      if let root = selected.map({ _ in focus }) ?? hits.first(where: { $0.visible(.now) })?.subject
      {
        let trail = Thought.trail(links, from: root, at: .now)
        MemoryMap(memories: links, focus: Binding(get: { root }, set: { focus = $0 }))
        DisclosureGroup("Within two steps of \(root) · \(trail.count)") {
          Lines(
            trail.map {
              "\($0.subject) · \($0.relation) · \($0.object)  /  \($0.source ?? "Owner confirmation")"
            })
        }
      }
      if hits.isEmpty { Text("No saved links match.").foregroundStyle(steel) }
      ForEach(hits) { row in
        HStack {
          VStack(alignment: .leading) {
            Text("\(row.subject) · \(row.relation) · \(row.object)").fontWeight(.medium)
            Text(
              "\((row.fromKind ?? .other).rawValue) → \((row.toKind ?? .other).rawValue) · \(row.source ?? "Owner confirmation") · \((row.access ?? .local).rawValue) · \(row.expires?.formatted() ?? "No expiry")"
            ).foregroundStyle(steel)
          }
          Spacer()
          if row.visible(.now) { Button("Trace") { focus = row.subject } }
          Button("Edit") {
            entry = row
            editing = true
            status = ""
          }
          Button("Forget") {
            center.state.memories.removeAll { $0.id == row.id }
            center.model?.learner.clearQuestion()
            center.note("Forgot approved memory")
          }
        }
      }
    }.onChange(of: query) { _, _ in focus = "" }
      .onChange(of: center.state.memories.map(\.id)) { _, ids in
        if editing && !ids.contains(entry.id) { clear() }
      }
  }
}
