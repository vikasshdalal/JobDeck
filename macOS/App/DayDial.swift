import SwiftUI

struct DayDial: View {
  let today: HorizonDay
  let until: Date?
  let minutes: Int
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    TimelineView(.periodic(from: today.now, by: until == nil || reduced ? 30 : 1)) { tick in
      let stamp = until == nil ? today.now : tick.date
      let left = max(0, Int(ceil((until ?? stamp).timeIntervalSince(stamp))))
      ZStack {
        Circle().fill(
          RadialGradient(
            colors: [ice.opacity(0.11), space.opacity(0.7)], center: .center, startRadius: 1,
            endRadius: 110)
        ).padding(18)
        Canvas { g, size in
          let c = CGPoint(x: size.width / 2, y: size.height / 2)
          func angle(_ n: Double) -> Double { (132 + n * 276) * Double.pi / 180 }
          func point(_ n: Double, _ r: Double) -> CGPoint {
            CGPoint(x: c.x + cos(angle(n)) * r, y: c.y + sin(angle(n)) * r)
          }
          func arc(_ a: Double, _ b: Double, _ radius: Double, _ width: Double, _ color: Color) {
            guard b > a else { return }
            var p = Path()
            p.addArc(
              center: c, radius: radius, startAngle: .radians(angle(a)),
              endAngle: .radians(angle(b)), clockwise: false)
            g.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .butt))
          }
          arc(0, 1, 102, 13, steel.opacity(0.18))
          arc(0, 1, 86, 1, ice.opacity(0.35))
          for i in 0...96 {
            let n = Double(i) / 96
            var p = Path()
            p.move(to: point(n, 113))
            p.addLine(to: point(n, i % 6 == 0 ? 124 : 117))
            g.stroke(p, with: .color(ice.opacity(i % 6 == 0 ? 0.85 : 0.4)), lineWidth: 1)
          }
          guard let window = today.window else { return }
          func x(_ date: Date) -> Double {
            max(0, min(1, date.timeIntervalSince(window.start) / window.duration))
          }
          if today.known {
            for slot in today.busy { arc(x(slot.start), x(slot.end), 102, 13, lilac) }
            for slot in today.gaps { arc(x(slot.start), x(slot.end), 102, 13, ice.opacity(0.68)) }
            if let fit = today.matches(minutes).first {
              arc(
                x(fit.start), x(fit.start.addingTimeInterval(Double(minutes) * 60)), 90, 4,
                mintLight)
            }
          }
          arc(0, x(stamp), 102, 13, space.opacity(0.7))
          for item in today.deadlines where item.due >= window.start && item.due <= window.end {
            let pt = point(x(item.due), 79)
            g.fill(
              Path(ellipseIn: CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5)),
              with: .color(gold))
          }
          if window.contains(stamp) {
            let spot = point(x(stamp), 102)
            g.fill(
              Path(ellipseIn: CGRect(x: spot.x - 9, y: spot.y - 9, width: 18, height: 18)),
              with: .color(ice.opacity(0.35)))
            g.fill(
              Path(ellipseIn: CGRect(x: spot.x - 5, y: spot.y - 5, width: 10, height: 10)),
              with: .color(.white))
          }
        }.accessibilityHidden(true)
        VStack(spacing: 5) {
          Text(left > 0 ? "FOCUS" : "LOCAL").micro(11).foregroundStyle(ice)
          Text(
            left > 0
              ? String(format: "%02d:%02d", left / 60, left % 60)
              : stamp.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
          )
          .font(.system(size: 39, weight: .light, design: .rounded)).monospacedDigit()
          if let window = today.window {
            Text(LifePlanner.clock(window.start) + " – " + LifePlanner.clock(window.end)).font(
              .caption
            ).foregroundStyle(steel)
          }
        }
        VStack {
          Spacer()
          HStack(spacing: 9) {
            Text("Free").foregroundStyle(ice)
            Text("Busy").foregroundStyle(lilac)
            Text("Due").foregroundStyle(gold)
          }.font(.caption.bold())
        }.padding(.bottom, 13)
      }
    }
  }
}
