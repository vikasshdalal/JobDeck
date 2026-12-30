import SwiftUI

struct TimeTunnel: View {
  let model: Dashboard
  let events: [Moment]
  @State private var now = Date()
  @State private var hour = 0.0
  @State private var playing = false
  @Environment(\.accessibilityReduceMotion) var reduced

  static func bins(_ moments: [Moment], now: Date) -> [[Moment]] {
    var result = Array(repeating: [Moment](), count: 48)
    for m in moments {
      let delta = m.date.timeIntervalSince(now) / 3600
      if (-24.0..<24.0).contains(delta) { result[Int(floor(delta)) + 24].append(m) }
    }
    return result
  }
  private var schedule: [Moment] {
    var rows = events.filter { $0.date <= now }
    for plan in [model.day.plan, model.day.tomorrow].compactMap({ $0 }) {
      for meeting in plan.meetings where meeting.slot.start >= now {
        rows.append(
          Moment(
            date: meeting.slot.start, group: "Calendar",
            text: "Scheduled · \(Int(meeting.slot.duration/60)) min"))
      }
    }
    for job in model.active {
      if let next = job.upcoming(after: now) {
        rows.append(Moment(date: next, group: "Planned job", text: job.name))
      }
    }
    if let leave = model.personal.trip?.leave, leave >= now {
      rows.append(Moment(date: leave, group: "Travel", text: "Planned departure"))
    }
    return rows
  }
  var body: some View {
    let bins = Self.bins(schedule, now: now)
    let i = Int(hour) + 24
    let t = now.addingTimeInterval(hour * 3600)
    let rows = bins[i].sorted { $0.date < $1.date }
    Panel("Time tunnel  /  48 hours") {
      HStack {
        Text(
          t.formatted(date: .abbreviated, time: .shortened) + " – "
            + t.addingTimeInterval(3600).formatted(date: .omitted, time: .shortened)
        ).font(.title3.monospacedDigit())
        Spacer()
        Text(hour < 0 ? "RECORDED" : "PLANNED").micro().foregroundStyle(hour < 0 ? ice : lilac)
        Button("Now") {
          hour = 0
          now = Date()
          playing = false
        }
        Button(playing ? "Pause" : "Play") {
          if hour == 23 { hour = -24 }
          playing.toggle()
        }.disabled(reduced)
      }
      GeometryReader { g in
        HStack(alignment: .bottom, spacing: 0) {
          ForEach(0..<48, id: \.self) { n in
            let hue = bins[n].contains(where: \.warning) ? danger : n < 24 ? ice : lilac
            let height = CGFloat(6 + min(58, Int(10 * log2(1 + Double(bins[n].count)))))
            Button {
              hour = Double(n - 24)
              playing = false
            } label: {
              Capsule().fill(hue.opacity(i == n ? 1 : 0.48)).frame(height: height)
                .padding(.horizontal, 2).frame(
                  width: g.size.width / 48, height: 72, alignment: .bottom
                )
                .background(i == n ? hue.opacity(0.22) : Color.clear).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("\(n-24) hours, \(bins[n].count) events")
          }
        }.overlay(Rectangle().fill(mintLight).frame(width: 1))
      }.frame(height: 72)
      Slider(value: $hour, in: -24...23, step: 1, onEditingChanged: { _ in playing = false })
        .accessibilityLabel("Hour relative to now")
      HStack {
        Text("−24 h")
        Spacer()
        Text("NOW")
        Spacer()
        Text("+24 h")
      }.foregroundStyle(steel)
      VStack(alignment: .leading) {
        ForEach(rows.prefix(5)) { row in
          Text(
            row.date.formatted(date: .omitted, time: .shortened) + "   /   " + row.group + "   ·   "
              + row.text
          ).foregroundStyle(row.warning ? gold : .white).lineLimit(2)
        }
        if rows.isEmpty { Text("No entries for this hour.").foregroundStyle(steel) }
        if rows.count > 5 { Text("+ \(rows.count-5) more").foregroundStyle(steel) }
      }.id(i).transition(.opacity).animation(reduced ? nil : .easeOut(duration: 0.2), value: i)
      Text(
        "Past activity and Sentinel events · upcoming calendar starts, departures and daily or weekly jobs with a known next time."
      ).font(.caption).foregroundStyle(steel)
    }.task(id: playing) {
      while playing && !Task.isCancelled && !reduced {
        do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
        if hour >= 23 {
          playing = false
          return
        }
        withAnimation(.easeInOut(duration: 0.3)) { hour += 1 }
      }
    }.onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
  }
}
