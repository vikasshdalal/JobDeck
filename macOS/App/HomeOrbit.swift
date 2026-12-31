import SwiftUI

/// Orthographic projection of editable room volumes. Only aggregate occupancy of
/// the drawing (never camera imagery) is needed for the ambient instrument.
struct HomeMap: View {
  var rooms: [HomeZone]
  var points: [HousePoint]
  var assignments: [String: UUID]
  var minutes: Int
  var anonymous = false
  var plans: [Int: FloorReference]?
  @Binding var selected: UUID?
  @State private var angle = -27.0
  @State private var floor = 0
  @State private var plan = false
  var floors: [Int] { Array(Set(rooms.map(\.floor))).sorted() }
  var visible: [HomeZone] {
    rooms.filter { $0.floor == (floors.contains(floor) ? floor : floors.first) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Picker(
          "Level",
          selection: Binding(
            get: { floors.contains(floor) ? floor : floors.first ?? 0 },
            set: {
              floor = $0
              selected = nil
            })
        ) {
          ForEach(floors, id: \.self) { n in Text("Floor \(n+1)").tag(n) }
        }.fixedSize()
        Toggle("Top view", isOn: $plan)
        if !plan {
          Image(systemName: "rotate.3d")
          Slider(value: $angle, in: -65...65).frame(maxWidth: 155).accessibilityLabel(
            "Rotate rooms")
        }
      }
      GeometryReader { g in
        let size = g.size
        let projected = Volumes(
          zones: visible, size: size, angle: plan ? 0 : angle, flat: plan,
          aspect: plans?[visible.first?.floor ?? 0]?.aspect ?? 1.48)
        ZStack {
          Canvas { ctx, _ in
            for i in 0...12 {
              let x = Double(i) / 4
              for line in [
                [projected.at(x, 0), projected.at(x, 3)], [projected.at(0, x), projected.at(3, x)],
              ] {
                var path = Path()
                path.addLines(line)
                ctx.stroke(path, with: .color(ice.opacity(0.10)), lineWidth: 0.65)
              }
            }
            for room in projected.ordered {
              let rows = points.filter { assignments[$0.id] == room.id }
              let color = tint(rows)
              let lo = projected.corners(room, base: true)
              let hi = projected.corners(room)
              func polygon(_ corners: [CGPoint]) -> Path {
                var p = Path()
                p.addLines(corners)
                p.closeSubpath()
                return p
              }
              if !plan {
                for i in 0...3 {
                  let j = (i + 1) % 4
                  let wall = polygon([lo[i], lo[j], hi[j], hi[i]])
                  ctx.fill(wall, with: .color(color.opacity(0.13)))
                  ctx.stroke(wall, with: .color(color.opacity(0.46)), lineWidth: 0.9)
                }
              }
              let top = polygon(hi)
              ctx.fill(top, with: .color(deck))
              ctx.fill(top, with: .color(color.opacity(room.id == selected ? 0.36 : 0.14)))
              ctx.stroke(top, with: .color(color), lineWidth: room.id == selected ? 2.6 : 1.1)
              for index in 0..<min(6, rows.count) {
                let r = rows[index]
                let pt = projected.position(room, CGPoint(x: 0.16 + Double(index) * 0.135, y: 0.87))
                let box = CGRect(x: pt.x - 2.7, y: pt.y - 2.7, width: 5.4, height: 5.4)
                ctx.fill(Path(ellipseIn: box), with: .color(tint([r])))
              }
            }
          }.accessibilityHidden(true)
          ForEach(projected.ordered) { room in
            let rows = points.filter { assignments[$0.id] == room.id }
            let review = rows.filter { $0.issue(.now, minutes: minutes) != nil }.count
            let label = anonymous ? "Zone \((rooms.firstIndex(of:room) ?? 0)+1)" : room.name
            let pt = projected.position(room, CGPoint(x: 0.5, y: 0.5))
            Button {
              selected = room.id
            } label: {
              VStack(spacing: 2) {
                Text(label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                  .minimumScaleFactor(0.78)
                Text(
                  review > 0
                    ? "\(review) to check"
                    : rows.isEmpty
                      ? "No data" : "\(rows.filter{!$0.unknown}.count)/\(rows.count) read"
                )
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(tint(rows))
              }.padding(.horizontal, 4).padding(.vertical, 5).frame(
                width: min(120, projected.scale * 0.76)
              )
              .background(deck.opacity(0.87), in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).position(pt)
          }
        }
      }.frame(height: 350).background(
        RadialGradient(
          colors: [ice.opacity(0.085), .clear], center: .center, startRadius: 8, endRadius: 350))
      HStack(spacing: 15) {
        ForEach(["Active", "Idle", "Review", "Missing"], id: \.self) { label in
          Label(label, systemImage: "circle.fill").foregroundStyle(
            label == "Review"
              ? gold : label == "Active" ? mintLight : label == "Missing" ? steel : ice)
        }
      }.font(.caption)
      if let r = visible.first(where: { $0.id == selected }) {
        let rows = points.filter { assignments[$0.id] == r.id }
        if anonymous {
          Text(
            "\(rows.filter(\.active).count) active · \(rows.filter(\.unknown).count) unavailable")
        } else {
          Text(r.name).font(.headline)
          if rows.isEmpty {
            Text("No readings mapped. Assign devices in Sources.").foregroundStyle(steel)
          }
          ForEach(rows) { item in
            HStack {
              Text(item.label)
              Spacer()
              Text(item.reading).foregroundStyle(tint([item]))
            }
          }
        }
      }
    }
  }
  func tint(_ rows: [HousePoint]) -> Color {
    if rows.contains(where: { $0.issue(.now, minutes: minutes) != nil }) { return gold }
    if rows.isEmpty || rows.contains(where: \.unknown) { return steel }
    return rows.contains(where: \.active) ? mintLight : ice
  }
  struct Volumes {
    let zones: [HomeZone], size: CGSize, angle: Double, flat: Bool
    var aspect = 1.0
    func position(_ r: HomeZone, _ pt: CGPoint, base: Bool = false) -> CGPoint {
      let a = r.area
      return at(
        (a.minX + a.width * pt.x) * 3, (a.minY + a.height * pt.y) * 3, flat || base ? 0 : 0.22)
    }
    func corners(_ r: HomeZone, base: Bool = false) -> [CGPoint] {
      [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)].map {
        position(r, $0, base: base)
      }
    }
    static func path(_ points: [CGPoint]) -> Path {
      var path = Path()
      path.addLines(points)
      path.closeSubpath()
      return path
    }
    var c: Double { cos(angle * .pi / 180) }
    var s: Double { sin(angle * .pi / 180) }
    var width: Double { 3 * (aspect * abs(c) + abs(s)) }
    var scale: Double {
      min(
        (size.width - 15) / width,
        (size.height - 12) / (flat ? 3 : 3 * (aspect * abs(s) + abs(c)) * 0.58 + 0.22))
    }
    func at(_ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint {
      let dx = (x - 1.5) * aspect
      let dy = y - 1.5
      return CGPoint(
        x: size.width / 2 + scale * (dx * c - dy * s),
        y: size.height / 2 + scale * ((dx * s + dy * c) * (flat ? 1 : 0.58) - z + (flat ? 0 : 0.11))
      )
    }
    var ordered: [HomeZone] {
      zones.sorted {
        position($0, CGPoint(x: 0.5, y: 0.5)).y < position($1, CGPoint(x: 0.5, y: 0.5)).y
      }
    }
  }
}
struct OrbitHome: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var care: CareMonitor
  @ObservedObject var controls: ControlRoom
  @Environment(\.dismiss) var dismiss
  @State private var selected: UUID?
  var body: some View {
    TimelineView(.periodic(from: .now, by: 5)) { tick in
      let config = station.preferences
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("O R B I T    /    H O M E").micro(15).foregroundStyle(ice)
          Spacer()
          Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        if care.covered {
          Text("Concealed")
        } else {
          if config.rooms.isEmpty {
            Text("Set up rooms in Smart Home to activate the map.")
          } else {
            HomeMap(
              rooms: config.rooms, points: station.fresh(tick.date) ? station.points : [],
              assignments: config.assigned, minutes: config.longOn, anonymous: true,
              plans: config.plans,
              selected: $selected)
          }
          if !station.fresh(tick.date) {
            Text("Home Assistant readings unavailable").foregroundStyle(gold)
          }
          if station.hasRoom(tick.date), let packet = station.room {
            Text("Pocket · \(packet.items.count) readings shared temporarily")
          }
        }
      }.padding(24).frame(width: 650).background(deck).preferredColorScheme(.dark)
    }.onChange(of: care.covered) { _, on in if on { dismiss() } }
  }
}
