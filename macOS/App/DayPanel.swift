import SwiftUI

extension DayCenter {
  var remaining: String { plan.map { String($0.pending(now)) } ?? "—" }
  var mailbox: String { unread?.formatted() ?? "—" }
  var reminders: String { due?.formatted() ?? "—" }
}

struct DayStrip: View {
  let model: Dashboard
  @ObservedObject var day: DayCenter
  var body: some View {
    Button {
      model.open(.brief)
    } label: {
      HStack(spacing: 14) {
        Text("TODAY").micro().foregroundStyle(lilac)
        Label(
          day.plan.map { "\(day.remaining) left / \($0.meetings.count) total" }
            ?? "Connect Calendar", systemImage: "calendar")
        Label(day.unread == nil ? "Connect Mail" : "\(day.mailbox) unread", systemImage: "envelope")
        Label(day.due == nil ? "Reminders" : "\(day.reminders) due", systemImage: "checklist")
        Spacer(minLength: 0)
        Text(day.plan?.nextLabel(day.now) ?? "Daily briefing").foregroundStyle(ice)
        Image(systemName: "chevron.right").foregroundStyle(lilac)
      }.font(.system(size: 12, weight: .medium, design: .rounded)).lineLimit(1).minimumScaleFactor(
        0.76
      )
      .padding(.horizontal, 14).frame(height: 33)
      .background(
        LinearGradient(
          colors: [lilac.opacity(0.12), ice.opacity(0.045)], startPoint: .leading,
          endPoint: .trailing), in: RoundedRectangle(cornerRadius: 9)
      )
      .contentShape(Rectangle())
    }.buttonStyle(.plain).help("Today's appointments, Apple Mail and reminders · ⌘K")
  }
}

// Draw against the actual local day interval, including 23 and 25 hour days.
struct DayTrack: View {
  let now: Date
  let plan: DayPlan?
  var body: some View {
    Canvas { ctx, size in
      guard let range = Calendar.current.dateInterval(of: .day, for: now) else { return }
      func x(_ t: Date) -> CGFloat {
        size.width * t.timeIntervalSince(range.start) / range.duration
      }
      let y = size.height * 0.42
      ctx.fill(
        Path(roundedRect: CGRect(x: 0, y: y - 4, width: size.width, height: 8), cornerRadius: 4),
        with: .color(ice.opacity(0.13)))
      ctx.fill(
        Path(roundedRect: CGRect(x: 0, y: y - 4, width: x(now), height: 8), cornerRadius: 4),
        with: .linearGradient(
          Gradient(colors: [lilac.opacity(0.18), ice.opacity(0.5)]), startPoint: .zero,
          endPoint: CGPoint(x: x(now), y: 0)))
      for i in 0...Int(range.duration / 900) {
        let t = range.start.addingTimeInterval(Double(i) * 900)
        let hour = Calendar.current.component(.hour, from: t)
        let major = i % 4 == 0
        ctx.fill(
          Path(CGRect(x: x(t), y: y - 8 - (major ? 6 : 2), width: 1, height: major ? 6 : 2)),
          with: .color(major ? steel : steel.opacity(0.48)))
        if major && hour % 4 == 0 && i > 0 && t < range.end {
          ctx.draw(
            Text(String(format: "%02d", hour)).font(.system(size: 10, design: .monospaced))
              .foregroundColor(steel), at: CGPoint(x: x(t), y: y + 15))
        }
      }
      if let plan {
        for item in plan.meetings {
          let slot = item.slot
          let bar = CGRect(
            x: x(slot.start), y: y - 5, width: max(2, x(slot.end) - x(slot.start)), height: 10)
          ctx.fill(
            Path(roundedRect: bar, cornerRadius: 2),
            with: .color((item.busy ? lilac : mintLight).opacity(slot.end <= now ? 0.42 : 0.95)))
        }
        if let gap = plan.availability(now).gap {
          ctx.fill(
            Path(CGRect(x: x(gap.start), y: y + 6, width: x(gap.end) - x(gap.start), height: 2)),
            with: .color(mintLight))
        }
      }
      ctx.drawLayer { layer in
        layer.addFilter(.shadow(color: ice, radius: 4))
        layer.fill(
          Path(CGRect(x: x(now) - 1, y: y - 13, width: 2, height: 23)), with: .color(.white))
        layer.fill(
          Path(ellipseIn: CGRect(x: x(now) - 3, y: y - 16, width: 6, height: 6)), with: .color(ice))
      }
    }.frame(height: 42).accessibilityHidden(true)
  }
}

struct DayPanel: View {
  @ObservedObject var day: DayCenter
  func card(
    _ source: DaySource, _ symbol: String, _ color: Color, _ value: String?, _ detail: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Image(systemName: symbol)
        Text(source.rawValue.uppercased()).micro()
        Spacer()
        Menu {
          Button("Open " + source.rawValue) { source.launch() }
          if source.enabled { Button("Disconnect") { day.disconnect(source) } }
          if day.notes[source] == "Allow in Settings" {
            Button("Privacy & Security") {
              NSWorkspace.shared.open(
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
            }
          }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(
          source.rawValue + " options"
        )
        .disabled(day.loading.contains(source))
      }.foregroundStyle(color)
      if let value {
        Button {
          source.launch()
        } label: {
          Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
        }.buttonStyle(.plain).help("Open " + source.rawValue)
      } else {
        Button(
          day.loading.contains(source)
            ? "Connecting…"
            : source.enabled ? "Retry " + source.rawValue : "Connect " + source.rawValue
        ) {
          if day.notes[source] == "Open Apple Mail" {
            source.launch()
          } else {
            day.load(source, connect: true)
          }
        }.buttonStyle(ControlStyle(tint: color)).disabled(day.loading.contains(source))
      }
      Text(value == nil ? day.notes[source] ?? detail : detail).font(.callout).foregroundStyle(
        steel
      ).lineLimit(1).minimumScaleFactor(0.8)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
      .background(
        LinearGradient(
          colors: [color.opacity(0.10), space.opacity(0.35)], startPoint: .topLeading,
          endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 11)
      )
      .overlay(RoundedRectangle(cornerRadius: 11).stroke(color.opacity(0.24)))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(
          "TODAY  /  "
            + day.now.formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased(),
          systemImage: "scope"
        ).micro(11).foregroundStyle(ice)
        Spacer()
        Text(day.now.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(
          mintLight)
        Button {
          day.refresh()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.buttonStyle(.plain).help("Refresh counts").accessibilityLabel("Refresh counts").disabled(
          !day.loading.isEmpty)
      }
      HStack(spacing: 10) {
        card(
          .calendar, "calendar", lilac,
          day.plan.map { "\(day.remaining) left  /  \($0.meetings.count) total" },
          day.plan.map { "\($0.ongoing(day.now)) in progress · \($0.allDay) all-day" }
            ?? "Today’s appointments")
        card(
          .inbox, "envelope.badge", ice, day.unread.map { "\($0.formatted()) unread" },
          "Apple Mail inbox")
        card(
          .reminders, "checklist", mintLight, day.due.map { "\($0.formatted()) due" },
          "Today + overdue")
      }.lineLimit(1).minimumScaleFactor(0.75)
      DayTrack(now: day.now, plan: day.plan)
      if let plan = day.plan {
        HStack {
          Label(plan.nextLabel(day.now), systemImage: "calendar.badge.clock").foregroundStyle(lilac)
          Spacer()
          Label(plan.window(day.now), systemImage: "scope").foregroundStyle(mintLight)
          let conflicts = plan.availability(day.now).overlaps
          if conflicts > 0 {
            Spacer()
            Text("\(conflicts) overlapping").foregroundStyle(gold)
          }
        }.font(.callout).help(
          "The green line shows the next opening of at least 25 minutes between busy timed appointments. All-day events are separate."
        )
      } else {
        Text("Connect Calendar for the next appointment, schedule conflicts and free time.")
          .foregroundStyle(steel).font(.callout)
      }
    }.padding(16).panel()
  }
}
