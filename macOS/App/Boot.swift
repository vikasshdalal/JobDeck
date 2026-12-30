import SwiftUI

struct Boot: View {
  @ObservedObject var sequence: LaunchSequence
  @ObservedObject var reply: VoiceReply
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var step: Int { sequence.stage?.rawValue ?? LaunchSource.allCases.count }
  var body: some View {
    GeometryReader { geo in
      let short = geo.size.height < 720
      let margin: CGFloat = short ? 36 : 54
      ZStack {
        space
        RadialGradient(
          colors: [ice.opacity(0.115), .clear], center: UnitPoint(x: 0.27, y: 0.46),
          startRadius: 10, endRadius: geo.size.width * 0.46)
        Lattice().opacity(0.52)
        VStack(spacing: 0) {
          HStack(spacing: 12) {
            Image(systemName: "bolt.circle.fill").font(.system(size: 27)).foregroundStyle(ice)
            Text("JOBDECK").font(.system(size: 19, weight: .bold, design: .rounded)).tracking(3)
            Text("/").foregroundStyle(steel)
            Text("NEXUS").micro(13).foregroundStyle(ice)
            Spacer()
            Image(systemName: "lock.shield").foregroundStyle(mintLight)
            Text("LOCAL BRIEFING").micro(11).foregroundStyle(steel)
          }
          Spacer(minLength: 14)
          HStack(spacing: 32) {
            VStack(spacing: short ? 8 : 16) {
              ZStack {
                CalibrationDial(step: step, beat: reply.talking ? reply.beat : 0)
                Image(systemName: sequence.stage?.icon ?? "bolt.fill")
                  .font(.system(size: short ? 44 : 54, weight: .light))
                  .foregroundStyle(.white)
                  .shadow(color: ice, radius: 12)
                  .contentTransition(reduced ? .identity : .symbolEffect(.replace))
              }.frame(width: short ? 266 : 326, height: short ? 266 : 326).accessibilityHidden(true)
              Text(sequence.stage?.prompt ?? "Your briefing").font(
                .system(size: short ? 25 : 30, weight: .semibold, design: .rounded)
              )
              .lineLimit(1).minimumScaleFactor(0.75)
              Text(sequence.caption).font(.system(size: short ? 14 : 16, weight: .medium))
                .multilineTextAlignment(.center).foregroundStyle(
                  sequence.stage == nil ? .white : ice
                )
                .lineLimit(4).minimumScaleFactor(0.78).frame(
                  height: short ? 66 : 84, alignment: .top)
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: short ? 5 : 9) {
              HStack {
                Text("STARTUP CHECKS").micro(12).foregroundStyle(steel)
                Spacer()
                Text(
                  sequence.stage == nil
                    ? "SUMMARY"
                    : String(format: "%02d   /   %02d", step + 1, LaunchSource.allCases.count)
                ).micro(12)
                  .foregroundStyle(ice)
              }.padding(.bottom, 8)
              ForEach(LaunchSource.allCases) { source in row(source, short: short) }
            }.frame(width: min(465, geo.size.width * 0.43))
          }
          Spacer(minLength: 8)
          HStack(spacing: 6) {
            ForEach(LaunchSource.allCases) { source in
              Capsule().fill(
                source.id < step ? mintLight : source.id == step ? ice : steel.opacity(0.18)
              )
              .frame(height: 3)
            }
          }.accessibilityHidden(true)
          HStack(spacing: 14) {
            Image(systemName: sequence.mode == .visual ? "speaker.slash" : "waveform")
              .foregroundStyle(ice).font(.system(size: 18))
            Text(sequence.quietReason.isEmpty ? sequence.mode.rawValue : sequence.quietReason)
              .foregroundStyle(steel)
            Spacer()
            if sequence.mode != .visual {
              Button("Mute") { sequence.mute() }.buttonStyle(ControlStyle(tint: ice))
            }
            Button {
              sequence.skip()
            } label: {
              HStack {
                Text("Skip")
                Text("ESC").micro(9)
              }
            }
            .buttonStyle(ControlStyle(primary: true)).keyboardShortcut(.cancelAction)
          }.padding(.top, short ? 15 : 22)
        }.padding(.horizontal, margin).padding(.top, short ? 38 : 52).padding(
          .bottom, short ? 22 : 36
        ).frame(maxWidth: 1220, maxHeight: 880)
      }.animation(reduced ? nil : .easeInOut(duration: 0.28), value: step)
    }.contentShape(Rectangle())
  }
  private func row(_ source: LaunchSource, short: Bool) -> some View {
    let current = source.id == step
    let upcoming = source.id > step
    let reading = sequence.report[source]
    let tint: Color =
      reading.state == .attention
      ? gold : reading.state == .off ? steel : reading.state == .pending ? ice : mintLight
    let symbol =
      reading.state == .attention
      ? "exclamationmark.circle"
      : reading.state == .off
        ? "minus.circle" : reading.state == .pending ? "clock" : "checkmark.circle.fill"
    return HStack(spacing: 12) {
      Image(systemName: source.icon).foregroundStyle(current ? ice : steel).frame(width: 21)
      Text(source.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
      Spacer(minLength: 4)
      Text(upcoming ? "Waiting" : reading.detail).font(
        .system(size: 12, weight: .medium, design: .monospaced)
      )
      .foregroundStyle(upcoming ? steel : tint).lineLimit(1).minimumScaleFactor(0.74)
      Image(systemName: upcoming ? "circle" : symbol)
        .foregroundStyle(upcoming ? stroke : tint).frame(width: 16)
    }.padding(.horizontal, 15).frame(height: short ? 43 : 50)
      .background(
        current ? ice.opacity(0.105) : deck.opacity(0.55), in: RoundedRectangle(cornerRadius: 10)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(
          current ? ice.opacity(0.74) : stroke, lineWidth: current ? 1.2 : 0.55)
      )
      .opacity(upcoming ? 0.74 : 1)
      .accessibilityElement(children: .combine)
  }
}

private struct CalibrationDial: View {
  let step: Int
  let beat: Double
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.scenePhase) private var scene
  var body: some View {
    TimelineView(
      .animation(
        minimumInterval: ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.12 : 1.0 / 24,
        paused: reduced || scene != .active)
    ) { tick in
      Canvas { context, size in
        let t =
          reduced
          ? 0
          : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120)
            * Double.pi / 60
        let r = min(size.width, size.height) * 0.48
        let angle = t * 16
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        func point(_ a: Double, _ radius: Double) -> CGPoint {
          CGPoint(x: center.x + cos(a) * radius * r, y: center.y + sin(a) * radius * r)
        }
        func ring(
          _ radius: Double, _ from: Double, _ length: Double, _ color: Color, _ width: CGFloat
        ) {
          var p = Path()
          p.addArc(
            center: center, radius: r * radius, startAngle: .radians(from),
            endAngle: .radians(from + length), clockwise: false)
          context.stroke(p, with: .color(color), lineWidth: width)
        }
        let turn = 2 * Double.pi
        let top = -Double.pi / 2
        let power = reduced ? 0 : beat
        context.fill(
          Path(ellipseIn: CGRect(origin: .zero, size: size)),
          with: .radialGradient(
            Gradient(colors: [ice.opacity(0.3 + power * 0.15), ice.opacity(0.04), .clear]),
            center: center, startRadius: 0, endRadius: r))
        for i in 0..<120 {
          let a = turn * Double(i) / 120
          var p = Path()
          p.move(to: point(a, i % 10 == 0 ? 0.91 : 0.966))
          p.addLine(to: point(a, 1))
          context.stroke(
            p, with: .color(ice.opacity(i % 10 == 0 ? 0.94 : 0.38)),
            lineWidth: i % 10 == 0 ? 1.6 : 0.8)
        }
        for i in LaunchSource.allCases.indices {
          let start = top + turn * Double(i) / Double(LaunchSource.allCases.count) + 0.032
          ring(
            0.875, start, turn / Double(LaunchSource.allCases.count) - 0.064,
            i < step ? mintLight : i == step ? ice : ice.opacity(0.14), 4)
        }
        ring(0.825, 0, turn, ice.opacity(0.33), 0.7)
        for i in 0..<3 {
          let phase = turn * Double(i) / 3
          ring(0.78, phase + angle, 1.14, ice.opacity(0.85), 1.6)
          ring(0.74, phase - angle * 0.5, 0.46, lilac, 2.4)
          let p = point(phase + angle, 0.78)
          context.fill(
            Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
            with: .color(.white))
        }
        for i in 0..<10 {
          let phase = Double(i) * turn / 10
          var path = Path()
          for j in 0...120 {
            let a = turn * Double(j) / 120
            let wave = sin(a * 3 + angle + phase) * 0.07 + cos(a * 5 - angle * 2 + phase) * 0.032
            let p = point(a, 0.545 + wave * (1 + power * 0.38) + Double(i) * 0.006)
            if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
          }
          context.stroke(
            path, with: .color((i % 3 == 0 ? lilac : ice).opacity(0.45)), lineWidth: 0.95)
        }
        ring(0.375, 0, turn, ice.opacity(0.48), 1)
        ring(0.345, top - angle, turn * 0.73, ice, 1.4)
      }
    }
  }
}
