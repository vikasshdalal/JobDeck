import SwiftUI

// WebKit can only ask to open the editor. Instructions, edits and the final
// approval live in the foreground SwiftUI sheet and never go back to the page.
struct ComposeTarget: Identifiable {
  let id = UUID()
  let slot: Int
  let contact: String
  let revision: UUID
}

struct ComposeSession: Decodable {
  let recipient, sender, scope, route, preview: String
  let available, hasExpectations: Bool
}

enum ComposeStage { case edit, review, sent, unknown }

struct ConversationComposer: View {
  @ObservedObject var hub: Communications
  @ObservedObject var care: CareMonitor
  let target: ComposeTarget
  @State private var session: ComposeSession?
  @State private var stage = ComposeStage.edit
  @State private var instructions = ""
  @State private var tone = "Natural"
  @State private var useExpectations = true
  @State private var bodyText = ""
  @State private var original = ""
  @State private var ticket = ""
  @State private var busy = false
  @State private var note = ""
  @State private var problem = false
  @FocusState private var promptFocus: Bool

  private var current: Bool {
    hub.composer?.id == target.id && hub.slot == target.slot && hub.revision == target.revision
      && hub.pane == .chats && !care.covered && NSApp.isActive
  }
  private var ready: Bool {
    !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && bodyText.unicodeScalars.count <= 240
  }
  private func close() {
    if hub.composer?.id == target.id { hub.composer = nil }
  }
  private func run(_ action: String) async {
    guard current, !busy else { return }
    var fields = ["contact": target.contact]
    if let session { fields["scope"] = session.scope }
    switch action {
    case "open": note = "Checking this conversation…"
    case "draft":
      guard stage == .edit else { return }
      fields["instructions"] = instructions
      fields["tone"] = tone
      fields["useExpectations"] = useExpectations && session?.hasExpectations == true ? "yes" : "no"
      note = "Drafting with your configured assistant…"
    case "review":
      guard stage == .edit, ready else { return }
      bodyText = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
      fields["text"] = bodyText
      note = "Checking recipient, limits and recent messages…"
    case "send":
      guard stage == .review, !ticket.isEmpty else { return }
      fields["text"] = bodyText
      fields["ticket"] = ticket
      ticket = ""
      note = "Waiting for WhatsApp…"
    default: return
    }
    busy = true
    problem = false
    defer { busy = false }
    do {
      let packet = String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
      let response = try await hub.request(target.slot, "/native/compose/" + action, body: packet)
      guard hub.composer?.id == target.id, !care.covered else { return }
      guard let result = response as? [String: Any] else { throw Engine.failure("Invalid result.") }
      note = ""
      switch action {
      case "open":
        session = try JSONDecoder().decode(
          ComposeSession.self, from: JSONSerialization.data(withJSONObject: result))
        promptFocus = true
      case "draft":
        guard let text = result["text"] as? String else {
          throw Engine.failure("No draft returned.")
        }
        original = text
        bodyText = text
        note = "Draft ready. Edit it below or change the instructions and draft again."
      case "review":
        guard let value = result["ticket"] as? String, !value.isEmpty else {
          throw Engine.failure("Review unavailable.")
        }
        ticket = value
        stage = .review
      case "send":
        guard result["status"] as? String == "sent" else {
          throw Engine.failure("No acknowledgement.")
        }
        stage = .sent
        note = "WhatsApp accepted the message. Delivery and reading are unconfirmed."
      default: break
      }
    } catch {
      problem = true
      note = error.localizedDescription.replacingOccurrences(of: "_", with: " ")
      if action == "send" {
        stage = .unknown
        note +=
          " Check the conversation before trying again. Nothing will be retried automatically."
      }
    }
  }
  private var editor: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("WHAT SHOULD IT SAY?").micro().foregroundStyle(ice)
      TextField(
        "Tell them I’m running ten minutes late and ask if that still works.", text: $instructions,
        axis: .vertical
      )
      .textFieldStyle(.roundedBorder).lineLimit(2...4).focused($promptFocus)
      HStack {
        Picker("Tone", selection: $tone) {
          ForEach(["Natural", "Warm", "Professional", "Brief", "Playful"], id: \.self) {
            Text($0).tag($0)
          }
        }.fixedSize()
        Spacer()
        Button(original.isEmpty ? "Draft message" : "Draft again") { Task { await run("draft") } }
          .buttonStyle(ControlStyle(tint: ice))
          .disabled(
            instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || instructions.unicodeScalars.count > 800)
      }
      if session?.hasExpectations == true {
        Toggle("Use this contact’s expectations for this draft", isOn: $useExpectations)
          .toggleStyle(.switch).controlSize(.small)
      }
      Text(
        instructions.unicodeScalars.count > 800
          ? "Shorten the instructions to 800 characters."
          : session?.hasExpectations == true && useExpectations
            ? "ChatGPT receives your instructions, tone and contact guidance. Draft again replaces your text."
            : "ChatGPT receives your instructions and tone. Draft again replaces your text."
      )
      .font(.callout).foregroundStyle(steel)
      Divider()
      HStack {
        Text("MESSAGE").micro().foregroundStyle(ice)
        Spacer()
        if !original.isEmpty && original != bodyText {
          Button("Restore draft") { bodyText = original }.buttonStyle(.plain).foregroundStyle(ice)
        }
        Text("\(bodyText.unicodeScalars.count) / 240").monospacedDigit().foregroundStyle(
          bodyText.unicodeScalars.count > 240 ? gold : steel)
      }
      TextEditor(text: $bodyText).font(.body).scrollContentBackground(.hidden)
        .padding(8).frame(height: 90).background(
          .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
      Text("Write or edit here. Up to two lines. Closing discards this draft.").font(.caption)
        .foregroundStyle(steel)
    }.disabled(busy)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label(
          stage == .review
            ? "Review before sending"
            : stage == .sent
              ? "Message accepted" : stage == .unknown ? "Check delivery" : "Ask assistant",
          systemImage: "bubble.left.and.text.bubble.right"
        )
        .font(.title2.weight(.semibold))
        Spacer()
        if busy { ProgressView().controlSize(.small) }
      }
      if let session, !care.covered {
        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: session.recipient).font(.title3.bold())
          Text(verbatim: session.sender + "  ·  " + session.route).foregroundStyle(ice)
          if !session.preview.isEmpty && stage != .sent {
            Text(verbatim: session.preview).lineLimit(3).foregroundStyle(steel)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).panel()
        if stage == .edit {
          editor
        } else {
          Text("EXACT MESSAGE").micro().foregroundStyle(mintLight)
          ScrollView {
            Text(verbatim: bodyText).font(.title3).frame(maxWidth: .infinity, alignment: .leading)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(height: 140).padding(12).panel()
          if stage == .review {
            Text("Check the recipient, facts and any promises. Send now submits this text once.")
              .foregroundStyle(gold)
          }
        }
      }
      if !note.isEmpty {
        Text(verbatim: note).foregroundStyle(problem ? gold : steel).fixedSize(
          horizontal: false, vertical: true)
      }
      HStack {
        Button(stage == .review ? "Back to edit" : "Close") {
          if stage == .review {
            ticket = ""
            stage = .edit
            note = ""
          } else {
            close()
          }
        }.keyboardShortcut(.cancelAction).disabled(busy && stage == .review)
        Spacer()
        if !bodyText.isEmpty && stage == .edit {
          Button("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(bodyText, forType: .string)
          }
        }
        if stage == .review {
          Button("Send now") { Task { await run("send") } }.buttonStyle(ControlStyle(primary: true))
            .disabled(busy || ticket.isEmpty)
        } else if stage == .edit {
          Button("Review & send") { Task { await run("review") } }.buttonStyle(
            ControlStyle(primary: true)
          ).disabled(busy || !ready || session?.available != true)
        } else {
          Button("Open conversation") {
            close()
            hub.open(.chats, target.slot, contact: target.contact)
          }.buttonStyle(ControlStyle(primary: true))
        }
      }
    }.padding(22).frame(width: 590).background(space).preferredColorScheme(.dark).privacySensitive()
      .interactiveDismissDisabled(busy && stage == .review)
      .task { await run("open") }
      .onChange(of: care.covered) { if care.covered { close() } }
      .onChange(of: hub.revision) { close() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      ) { _ in
        if stage == .review && !busy {
          ticket = ""
          stage = .edit
          note = "Review again after returning to Jobdeck."
        }
      }
  }
}
