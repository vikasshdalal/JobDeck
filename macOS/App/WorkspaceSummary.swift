import SwiftUI

struct WorkspaceSummary: View {
  let model: Dashboard
  @ObservedObject var monitor: SentinelMonitor
  @ObservedObject var hub: Communications
  let compact: Bool
  private var inset: CGFloat { compact ? 12 : 17 }
  private var gap: CGFloat { compact ? 10 : 16 }
  private var iconSize: CGFloat { compact ? 14 : 16 }

  var body: some View {
    GeometryReader { proxy in
      HStack(spacing: gap) {
        security.frame(width: (proxy.size.width - gap) * 0.365)
        whatsapp
      }
    }
    .frame(height: compact ? 131 : 153)
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      Task { await hub.check(minimumAge: 10) }
    }
  }

  private func open(_ pane: Pane, _ slot: Int? = nil) {
    hub.open(pane, slot)
    model.area = .whatsapp
  }
  private func heading(_ label: String, _ icon: String, _ color: Color) -> some View {
    HStack(spacing: 7) {
      Image(systemName: icon).foregroundStyle(color).font(.system(size: iconSize))
      Text(label).font(.system(size: iconSize, weight: .semibold))
    }.fixedSize()
  }

  private var security: some View {
    let state = monitor.state
    let status =
      state.paused
      ? "Paused"
      : monitor.busy ? "Checking…" : monitor.stale ? "Stale" : "\(state.current.count) checks"
    let flags = state.reviews.values.filter(\.followUp).count
    return VStack(spacing: 0) {
      Button {
        model.area = .security
      } label: {
        VStack(spacing: 0) {
          HStack(spacing: 6) {
            heading("Sentinel", "shield.lefthalf.filled", ice)
            Spacer()
            Text(status).font(.caption).foregroundStyle(
              state.paused || monitor.stale ? gold : steel)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(steel)
          }
          Spacer(minLength: 2)
          HStack(spacing: 3) {
            metric("Priority", "high", danger)
            metric("Review", "review", gold)
            metric("Unknown", "unknown", steel)
            metric("Observed", "info", ice)
            metric("Passed", "ok", mintLight)
          }
          Spacer(minLength: 2)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
        .help("Open the assessment. Observed checks are informational.")
      Divider()
      Button {
        model.openReviews = true
        model.area = .security
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "checklist").foregroundStyle(ice)
          Text("\(monitor.pendingReviews) reviews due")
          Spacer(minLength: 2)
          Text("\(flags) flagged").foregroundStyle(flags > 0 ? gold : steel)
          Image(systemName: "chevron.right").font(.caption2)
        }.font(.system(size: compact ? 11 : 12, weight: .medium)).foregroundStyle(steel)
          .padding(.top, compact ? 7 : 10).contentShape(Rectangle())
      }.buttonStyle(.plain).help(
        "Open privacy and account reviews. Flagged items are included in the due count.")
    }.padding(.horizontal, inset).padding(.vertical, compact ? 11 : 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
  }
  private func metric(_ name: String, _ key: String, _ color: Color) -> some View {
    let findings = monitor.state.current
    return VStack(alignment: .leading, spacing: 2) {
      Text(findings.isEmpty ? "—" : String(findings.filter { $0.status == key }.count))
        .font(.system(size: compact ? 21 : 25, weight: .semibold, design: .rounded))
        .monospacedDigit().foregroundStyle(color)
      Text(name).font(.system(size: compact ? 11 : 12)).foregroundStyle(steel).lineLimit(1)
        .minimumScaleFactor(0.76)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private var totalLabel: String {
    let accounts = Array(hub.account.values)
    guard accounts.count == 2 else { return hub.checking ? "Updating…" : "Partial data" }
    let chats = accounts.reduce(0) { $0 + $1.contacts }
    let usage = accounts.compactMap(\.usage)
    guard usage.count == 2 else { return "\(chats) chats" }
    return "\(chats) chats  ·  \(usage.reduce(0){$0+$1.records}.formatted()) messages"
  }

  private var whatsapp: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button {
          open(.overview)
        } label: {
          HStack(spacing: compact ? 8 : 12) {
            heading("WhatsApp", "bubble.left.and.bubble.right.fill", mintLight)
            Text(totalLabel).font(.system(size: compact ? 11 : 12)).foregroundStyle(steel)
              .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open bridge status and usage details for both numbers")
        Button {
          open(.queue)
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "calendar")
            if let q = hub.queue {
              Text("\(q.armed) armed" + (q.paused || !q.enabled ? " · paused" : ""))
            } else {
              Text(hub.errors[3] == nil ? "…" : "Unavailable")
            }
            Image(systemName: "chevron.right").font(.system(size: 9))
          }.font(.system(size: compact ? 11 : 12, weight: .medium))
            .foregroundStyle(hub.queue?.paused == true || hub.queue?.enabled == false ? gold : ice)
            .padding(.horizontal, 8).frame(height: 22).background(ice.opacity(0.08), in: Capsule())
        }.buttonStyle(.plain).help("Open the scheduled message queue")
      }
      Spacer(minLength: 4)
      HStack(spacing: 0) {
        Text("Number").frame(maxWidth: .infinity, alignment: .leading)
        Text("Chats").frame(width: smallColumn)
        Text("Msgs today").frame(width: wideColumn)
        Text("Verified").frame(width: smallColumn)
        Text("AI attempts left").frame(width: quotaColumn, alignment: .trailing)
      }.font(.system(size: compact ? 10 : 11, weight: .medium)).foregroundStyle(steel)
      Spacer(minLength: 3)
      account(1, ice)
      Divider()
      account(2, lilac)
    }.padding(.horizontal, inset).padding(.top, compact ? 9 : 12).padding(.bottom, compact ? 6 : 9)
      .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
  }
  private var smallColumn: CGFloat { compact ? 48 : 65 }
  private var wideColumn: CGFloat { compact ? 74 : 90 }
  private var quotaColumn: CGFloat { compact ? 106 : 144 }
  private func account(_ slot: Int, _ tint: Color) -> some View {
    let info = hub.account[slot]
    let usage = info?.today
    let label = info.map { "•• \($0.ending)" } ?? (slot == 1 ? "First" : "Second")
    let state = info?.stateLabel ?? (hub.errors[slot] == nil ? "…" : "Unavailable")
    let tone = info?.operational == true ? mintLight : gold
    let leftColor = (usage?.fraction ?? 1) <= 0.1 ? gold : tint
    return Button {
      open(.chats, slot)
    } label: {
      HStack(spacing: 0) {
        HStack(spacing: 6) {
          Circle().fill(tone).frame(width: 6, height: 6).shadow(color: tone.opacity(0.5), radius: 3)
          Text(label).fixedSize()
          if !compact || info?.operational != true {
            Text(state).font(.system(size: 10)).foregroundStyle(
              info?.operational == true ? steel : tone
            ).lineLimit(1).minimumScaleFactor(0.8)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        Text(info.map { String($0.contacts) } ?? "—").frame(width: smallColumn)
        Text(usage.map { ($0.incoming + $0.outgoing).formatted() } ?? "—").frame(width: wideColumn)
        Text(usage.map { $0.sent.formatted() } ?? "—").frame(width: smallColumn)
        VStack(alignment: .trailing, spacing: 4) {
          if let usage {
            HStack(spacing: 4) {
              Text(usage.remaining.formatted()).foregroundStyle(leftColor).bold()
              Text("/ \(usage.limit.formatted())").foregroundStyle(steel)
            }
            GeometryReader { geo in
              Capsule().fill(leftColor.opacity(0.14))
                .overlay(alignment: .leading) {
                  Capsule().fill(leftColor).frame(width: geo.size.width * usage.fraction)
                }
            }.frame(height: 3)
          } else {
            Text(info == nil ? "—" : "Unavailable").foregroundStyle(steel)
          }
        }.frame(width: quotaColumn, alignment: .trailing)
      }.font(.system(size: compact ? 12 : 13, weight: .medium)).monospacedDigit()
        .frame(height: compact ? 32 : 38).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .help(
        usage.map {
          "\(state) · \($0.incoming) incoming, \($0.outgoing) outgoing today. \($0.used) AI attempts used. Resets at midnight in \($0.city). \($0.capped) chats at a daily cap. Open conversations."
        } ?? "Usage unavailable. Open the WhatsApp workspace to check the connection.")
  }
}
