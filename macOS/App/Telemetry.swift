import SwiftUI

let space = Color(red: 0.024, green: 0.049, blue: 0.092)
let deck = Color(red: 0.039, green: 0.085, blue: 0.141)
let ice = Color(red: 0.28, green: 0.836, blue: 1)
let mintLight = Color(red: 0.27, green: 0.96, blue: 0.75)
let lilac = Color(red: 0.69, green: 0.64, blue: 1)
let gold = Color(red: 1, green: 0.73, blue: 0.31)
let steel = Color(red: 0.57, green: 0.67, blue: 0.77)
let stroke = Color(red: 0.36, green: 0.62, blue: 0.82).opacity(0.21)
let danger = Color(red: 1, green: 0.46, blue: 0.49)

extension View {
  func micro(_ size: CGFloat = 10) -> some View {
    font(.system(size: size, weight: .semibold, design: .monospaced)).tracking(1.4)
  }
  func panel(_ radius: CGFloat = 14) -> some View {
    background(
      LinearGradient(
        colors: [deck, deck.opacity(0.56)], startPoint: .topLeading, endPoint: .bottomTrailing)
    )
    .clipShape(RoundedRectangle(cornerRadius: radius))
    .overlay(RoundedRectangle(cornerRadius: radius).stroke(stroke))
  }
}

struct ControlStyle: ButtonStyle {
  var primary = false
  var tint = Color.white
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .semibold))
      .padding(.horizontal, 14).frame(height: 34)
      .foregroundStyle(primary ? space : tint)
      .background(
        primary
          ? AnyShapeStyle(
            LinearGradient(
              colors: [Color(red: 0.47, green: 0.92, blue: 1), ice], startPoint: .topLeading,
              endPoint: .bottomTrailing)) : AnyShapeStyle(tint.opacity(0.055)),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8).stroke(primary ? ice.opacity(0.8) : tint.opacity(0.16))
      )
      .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
      .shadow(color: primary ? ice.opacity(0.18) : .clear, radius: 9)
  }
}

struct Lattice: View {
  var body: some View {
    Canvas { ctx, size in
      var lines = Path()
      for x in stride(from: 0.0, to: size.width, by: 24) {
        lines.move(to: CGPoint(x: x, y: 0))
        lines.addLine(to: CGPoint(x: x, y: size.height))
      }
      for y in stride(from: 0.0, to: size.height, by: 24) {
        lines.move(to: CGPoint(x: 0, y: y))
        lines.addLine(to: CGPoint(x: size.width, y: y))
      }
      ctx.stroke(lines, with: .color(ice.opacity(0.052)), lineWidth: 0.65)
    }.allowsHitTesting(false)
  }
}

func clockTime(_ date: Date, seconds: Bool = false) -> String {
  let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
  let hm = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
  return seconds ? hm + String(format: ":%02d", parts.second ?? 0) : hm
}

struct Dial: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scene
  @State private var rotate = false
  let jobs: [Job]
  var tone = ice
  var body: some View {
    ZStack {
      Circle().fill(
        RadialGradient(
          colors: [tone.opacity(0.04), tone.opacity(0.13), .clear], center: .center,
          startRadius: 10, endRadius: 107))
      Canvas { ctx, size in
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let scale = min(size.width, size.height) / 220
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: scale, y: scale)
        func point(_ r: Double, _ deg: Double) -> CGPoint {
          let a = deg * Double.pi / 180
          return .init(x: r * sin(a), y: -r * cos(a))
        }
        func segment(_ r: Double, _ a: Double, _ b: Double, _ w: Double, _ color: Color) {
          var path = Path()
          path.addArc(
            center: .zero, radius: r, startAngle: .degrees(a - 90), endAngle: .degrees(b - 90),
            clockwise: false)
          ctx.stroke(path, with: .color(color), lineWidth: w)
        }
        for i in 0..<120 {
          let a = Double(i) * 3
          var tick = Path()
          tick.move(to: point(97, a))
          tick.addLine(to: point(i % 10 == 0 ? 106 : i % 5 == 0 ? 103 : 100, a))
          ctx.stroke(
            tick, with: .color(tone.opacity(i % 5 == 0 ? 0.84 : 0.44)),
            lineWidth: i % 10 == 0 ? 2 : 1)
        }
        for i in 0..<4 {
          let a = Double(i) * 90
          segment(91, a + 2, a + 88, 0.8, tone.opacity(0.52))
          segment(90, a + 18, a + 45, 2.5, tone.opacity(0.85))
          segment(65, a + 7, a + 83, 1, tone.opacity(0.48))
          segment(61, a + 30, a + 60, 2, tone.opacity(0.7))
          segment(107, a - 2, a + 2, 2, tone)
        }
        for i in 0..<72 { segment(70, Double(i) * 5, Double(i) * 5 + 3, 3, tone.opacity(0.45)) }
        segment(80, 0, 360, 9, tone.opacity(0.08))
        var start = 0.0
        for phase in Phase.current {
          let count = jobs.filter { $0.phase == phase }.count
          guard count > 0 else { continue }
          let sweep = Double(count) * 360 / Double(max(1, jobs.count))
          let gap = min(1.6, sweep / 5)
          segment(80, start + gap, start + sweep - gap, 13, phase.color.opacity(0.19))
          segment(80, start + gap, start + sweep - gap, 8, phase.color)
          start += sweep
        }
      }.shadow(color: tone.opacity(0.32), radius: 5)
      if !reduceMotion && scene != .background && !ProcessInfo.processInfo.isLowPowerModeEnabled {
        Circle().trim(from: 0.02, to: 0.19)
          .stroke(
            AngularGradient(
              colors: [.clear, tone], center: .center, startAngle: .degrees(7),
              endAngle: .degrees(69)), style: StrokeStyle(lineWidth: 2, lineCap: .round)
          )
          .scaleEffect(0.842).shadow(color: tone, radius: 4)
          .rotationEffect(.degrees(rotate ? 360 : 0))
          .onAppear {
            rotate = false
            withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) {
              rotate = true
            }
          }.onDisappear { rotate = false }
      }
      Circle().trim(from: 0.06, to: 0.97)
        .stroke(tone.opacity(0.55), style: StrokeStyle(lineWidth: 4, dash: [2, 8]))
        .scaleEffect(0.49).rotationEffect(.degrees(rotate ? -360 : 0))
        .shadow(color: tone, radius: 6)
      VStack(spacing: 1) {
        Text("\(jobs.count)").font(.system(size: 43, weight: .medium, design: .rounded))
          .monospacedDigit()
        Text("JOBS").micro(9).foregroundStyle(tone)
      }
    }.aspectRatio(1, contentMode: .fit).accessibilityElement(children: .combine)
  }
}

struct Overview: View {
  @ObservedObject var model: Dashboard
  let compact: Bool
  var body: some View {
    HStack(spacing: 16) {
      HStack(spacing: compact ? 12 : 22) {
        Reactor(
          model: model, pulse: model.pulse, monitor: model.sentinel, hub: model.communications
        ).frame(maxWidth: compact ? 142 : 178)
        VStack(alignment: .leading, spacing: 0) {
          Text("JOB STATUS").micro().foregroundStyle(steel).padding(.bottom, 9)
          ForEach(Phase.current) { phase in
            Button {
              model.filter = model.filter == phase ? nil : phase
            } label: {
              HStack(spacing: 9) {
                Circle().fill(phase.color).frame(width: 7, height: 7).shadow(
                  color: phase.color, radius: 4)
                Text(phase.rawValue).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 6)
                Text("\(model.active.filter { $0.phase == phase }.count)").font(
                  .system(size: 16, weight: .semibold, design: .monospaced)
                ).foregroundStyle(phase.color)
              }.frame(height: compact ? 25 : 30).contentShape(Rectangle())
                .opacity(model.filter == nil || model.filter == phase ? 1 : 0.48)
            }.buttonStyle(.plain).help("Filter \(phase.rawValue.lowercased()) jobs")
          }
        }.frame(minWidth: 127, maxWidth: 210)
      }.padding(.horizontal, compact ? 15 : 23).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
          Lattice().mask(
            LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing))
        )
        .background(
          RadialGradient(
            colors: [ice.opacity(0.11), .clear], center: UnitPoint(x: 0.23, y: 0.5), startRadius: 4,
            endRadius: 198)
        )
        .panel()
      TimelineView(.everyMinute) { context in
        let upcoming = model.jobs.compactMap { j in j.upcoming(after: context.date).map { (j, $0) }
        }.sorted { $0.1 < $1.1 }
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Image(systemName: "calendar.badge.clock").foregroundStyle(ice).font(.system(size: 16))
            Text("Up next").font(.system(size: 17, weight: .semibold))
            Spacer()
            Text("MY JOBS").micro(9).foregroundStyle(steel)
          }.padding(.bottom, compact ? 7 : 12)
          if upcoming.isEmpty {
            Text("No upcoming daily or weekly jobs.").foregroundStyle(steel).frame(
              maxHeight: .infinity)
          }
          ForEach(Array(upcoming.prefix(3)), id: \.0.id) { j, date in
            Button {
              model.selection = j.id
            } label: {
              HStack(spacing: 12) {
                VStack(spacing: 3) {
                  Text(clockTime(date)).font(
                    .system(size: 14, weight: .semibold, design: .monospaced)
                  ).foregroundStyle(ice)
                  Text(date.formatted(.dateTime.weekday(.abbreviated).day())).font(
                    .system(size: 10, weight: .medium)
                  ).foregroundStyle(steel)
                }.frame(width: 51)
                Rectangle().fill(ice.opacity(0.45)).frame(width: 2, height: 25)
                Text(j.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(
                  .middle)
                Spacer(minLength: 1)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(steel)
              }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).help(j.name + " • " + date.formatted())
          }
        }.padding(.vertical, compact ? 9 : 14).padding(.horizontal, 20).frame(
          maxWidth: .infinity, maxHeight: .infinity
        ).panel()
          .help("Next calendar times for enabled daily and weekly Jobdeck agents, in local time.")
      }
    }.frame(height: compact ? 148 : 186)
  }
}
