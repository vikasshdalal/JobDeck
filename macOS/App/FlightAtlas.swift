import SwiftUI

struct FlightAtlas: View {
  let model: Dashboard
  @ObservedObject var flight: FlightCenter
  @ObservedObject var home: HomeStation
  @State private var angle = 32.0
  @State private var gap = 160.0
  @State private var selected: UUID?
  @State private var lon = 0.0
  @State private var lat = 20.0
  @State private var place = ""
  @State private var pair = ""
  var pins: [FlightPin] {
    var list = flight.servers
    if model.controls.allowed(.maps) {
      if let weather = FlightPin("Weather", model.personal.weatherLocation) { list.append(weather) }
      list += model.personal.trip?.routePins ?? []
    }
    return list
  }
  var body: some View {
    let config = home.preferences
    let floors = Array(Set(config.rooms.map(\.floor))).sorted()
    let points = home.fresh(.now) ? home.points : []
    Panel("Habitat  /  Exploded floors") {
      if floors.isEmpty {
        Text("Create floors and assign readings in Smart Home to build this view.")
      } else {
        HStack {
          Text("Rotation")
          Slider(value: $angle, in: -80...80)
          Text("Separation")
          Slider(value: $gap, in: 75...295)
        }
        ZStack(alignment: .topLeading) {
          ForEach(Array(floors.enumerated()), id: \.element) { i, n in
            let rooms = config.rooms.filter { $0.floor == n }
            FloorSlice(
              zones: rooms, points: points, config: config, angle: angle, selection: $selected
            )
            .frame(height: 290).offset(y: gap * Double(floors.count - i - 1))
            Text("L\(n+1)").micro(14).foregroundStyle(ice).offset(
              x: 10, y: gap * Double(floors.count - i - 1) + 22)
          }
        }.frame(height: 290 + Double(floors.count - 1) * gap, alignment: .top)
        Text("Mint · active    Blue · idle    Amber · review    Gray · missing").font(.caption)
          .foregroundStyle(steel)
        if let zone = config.rooms.first(where: { $0.id == selected }) {
          Text(zone.name).font(.headline)
          Lines(
            points.filter { config.assigned[$0.id] == zone.id }.map {
              $0.label + " · " + $0.reading
            })
        }
      }
      if !home.fresh(.now) { Text("Live home readings unavailable").foregroundStyle(gold) }
      Button("Smart Home sources") { model.open(.smartHome) }
    }
    Panel("Globe  /  Local projection") {
      let list = pins
      FlightGlobe(pins: list, latitude: $lat, longitude: $lon).frame(height: 365)
      Text(
        "Drag to rotate · select a pin to center it. Server pins are manual references. Transfer rates cover this Mac, with no IP geolocation."
      ).foregroundStyle(steel)
      Text(
        "↓ " + rate(model.pulse.reading.down) + "   ↑ " + rate(model.pulse.reading.up) + "   /   "
          + flight.route + "   /   " + model.personal.currentWeather)
      ForEach(list) { pin in
        HStack {
          Button(pin.title) {
            lon = pin.longitude
            lat = pin.latitude
          }
          Text(String(format: "%.1f°, %.1f°", pin.latitude, pin.longitude))
          if flight.servers.contains(where: { $0.id == pin.id }) {
            Button("Remove") { flight.servers.removeAll { $0.id == pin.id } }
          }
        }
      }
      HStack {
        TextField("Authorized server label", text: $place)
        TextField("Latitude, longitude", text: $pair)
        Button("Add for session") {
          guard let p = FlightPin(place, pair) else { return }
          flight.servers.append(p)
          lon = p.longitude
          lat = p.latitude
          place = ""
          pair = ""
        }.disabled(FlightPin(place, pair) == nil || flight.servers.count >= 12)
      }
    }
  }
}
struct FloorSlice: View {
  let zones: [HomeZone], points: [HousePoint], config: HomePreferences, angle: Double
  @Binding var selection: UUID?
  var body: some View {
    GeometryReader { g in
      let p = HomeMap.Volumes(zones: zones, size: g.size, angle: angle, flat: false)
      ZStack {
        ForEach(p.ordered) { room in
          let devices = points.filter { config.assigned[$0.id] == room.id }
          let active = devices.filter(\.active).count
          let color =
            devices.contains { $0.issue(.now, minutes: config.longOn) != nil }
            ? gold
            : devices.isEmpty || devices.contains(where: \.unknown)
              ? steel : active > 0 ? mintLight : ice
          let x = Double(room.column)
          let y = Double(room.row)
          let corners = [
            (x + 0.03, y + 0.03), (x + 0.97, y + 0.03), (x + 0.97, y + 0.97), (x + 0.03, y + 0.97),
          ]
          Canvas { ctx, _ in
            let bottom = corners.map { p.at($0.0, $0.1, 0) }
            let top = corners.map { p.at($0.0, $0.1, 0.24) }
            for i in 0..<4 {
              let j = (i + 1) % 4
              var face = Path()
              face.addLines([bottom[i], bottom[j], top[j], top[i]])
              face.closeSubpath()
              ctx.fill(face, with: .color(color.opacity(0.12)))
              ctx.stroke(face, with: .color(color.opacity(0.55)), lineWidth: 1)
            }
            var lid = Path()
            lid.addLines(top)
            lid.closeSubpath()
            ctx.fill(lid, with: .color(color.opacity(selection == room.id ? 0.45 : 0.18)))
            ctx.stroke(lid, with: .color(color), lineWidth: 1.3)
          }.allowsHitTesting(false)
          Button {
            selection = room.id
          } label: {
            VStack(spacing: 2) {
              Text(room.name).fontWeight(.semibold).lineLimit(1)
              Text(devices.isEmpty ? "No data" : "\(active) active").foregroundStyle(color)
            }.font(.caption).padding(5).frame(width: 104).background(
              space.opacity(0.85), in: Capsule())
          }.buttonStyle(.plain).position(p.at(x + 0.5, y + 0.5, 0.24))
        }
      }
    }
  }
}
struct FlightGlobe: View {
  let pins: [FlightPin]
  @Binding var latitude: Double
  @Binding var longitude: Double
  @GestureState private var delta = CGSize.zero
  static func project(_ lat: Double, _ lon: Double, center: Double, tilt: Double) -> CGPoint? {
    let rad = Double.pi / 180
    let a = lat * rad
    let b = (lon - center) * rad
    let t = tilt * rad
    guard sin(a) * sin(t) + cos(a) * cos(b) * cos(t) >= 0 else { return nil }
    return CGPoint(x: cos(a) * sin(b), y: cos(a) * cos(b) * sin(t) - sin(a) * cos(t))
  }
  // Coarse silhouettes for orientation only, with latitude first.
  static let land: [[(Double, Double)]] = [
    [
      (66, -168), (71, -150), (71, -110), (78, -92), (72, -62), (54, -57), (46, -62), (40, -74),
      (26, -81), (30, -90), (20, -96), (22, -86), (9, -80), (16, -97), (24, -106), (34, -119),
      (50, -126), (60, -145), (58, -158), (66, -168),
    ],
    [
      (12, -72), (5, -51), (-6, -35), (-23, -42), (-36, -57), (-55, -68), (-44, -75), (-19, -70),
      (-5, -81), (9, -77), (12, -72),
    ],
    [
      (36, -6), (37, 11), (30, 32), (12, 44), (11, 51), (-2, 42), (-13, 40), (-34, 19), (-18, 12),
      (2, 10), (5, 0), (15, -17), (28, -13), (36, -6),
    ],
    [
      (36, -9), (44, -9), (49, -4), (56, 9), (60, 5), (71, 26), (65, 41), (71, 70), (76, 99),
      (72, 135), (66, 179), (60, 162), (52, 157), (56, 137), (43, 132), (39, 119), (23, 118),
      (20, 106), (9, 106), (17, 97), (6, 101), (22, 88), (8, 78), (23, 67), (27, 56), (14, 45),
      (32, 34), (40, 30), (37, 23), (44, 15), (37, 12), (43, 5), (36, -9),
    ],
    [
      (-11, 131), (-18, 140), (-11, 143), (-24, 153), (-38, 146), (-32, 132), (-35, 116),
      (-23, 113), (-11, 131),
    ],
    [(60, -44), (75, -59), (82, -47), (81, -19), (69, -25), (60, -44)],
  ]
  var body: some View {
    let center = longitude - delta.width * 0.45
    let tilt = max(-90, min(90, latitude + delta.height * 0.45))
    Canvas { ctx, size in
      let r = min(size.width, size.height) * 0.46
      let mid = CGPoint(x: size.width / 2, y: size.height / 2)
      let globe = Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2))
      ctx.fill(
        globe,
        with: .radialGradient(
          Gradient(colors: [ice.opacity(0.02), ice.opacity(0.19)]), center: mid, startRadius: 0,
          endRadius: r))
      ctx.stroke(globe, with: .color(ice.opacity(0.75)), lineWidth: 1.4)
      func project(_ a: Double, _ b: Double) -> CGPoint? {
        Self.project(a, b, center: center, tilt: tilt).map {
          CGPoint(x: mid.x + r * $0.x, y: mid.y + r * $0.y)
        }
      }
      func draw(_ points: [(Double, Double)], _ color: Color, _ width: Double) {
        var path = Path()
        var previous = false
        for (a, b) in points {
          if let p = project(a, b) {
            if previous { path.addLine(to: p) } else { path.move(to: p) }
            previous = true
          } else {
            previous = false
          }
        }
        ctx.stroke(path, with: .color(color), lineWidth: width)
      }
      for d in stride(from: -180, through: 180, by: 15) {
        draw(
          stride(from: -90, through: 90, by: 3).map { (Double($0), Double(d)) }, ice.opacity(0.25),
          0.55)
        if abs(d) < 90 {
          draw(
            stride(from: -180, through: 180, by: 3).map { (Double(d), Double($0)) },
            ice.opacity(0.25), 0.55)
        }
      }
      for coast in Self.land { draw(coast, mintLight.opacity(0.85), 1.45) }
      for (i, pin) in pins.enumerated() {
        guard let p = project(pin.latitude, pin.longitude) else { continue }
        for radius in [10.0, 4.0] {
          ctx.fill(
            Path(
              ellipseIn: CGRect(
                x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(gold.opacity(radius > 5 ? 0.25 : 1)))
        }
        ctx.draw(
          Text(pin.title).font(.caption.bold()).foregroundColor(.white),
          at: CGPoint(x: p.x, y: p.y + (i % 2 == 0 ? -14 : 14)))
      }
    }.contentShape(Rectangle()).gesture(
      DragGesture().updating($delta) { g, d, _ in d = g.translation }.onEnded { g in
        longitude -= g.translation.width * 0.45
        latitude = max(-90, min(90, latitude + g.translation.height * 0.45))
      }
    )
    .accessibilityLabel("Rotatable globe · \(pins.count) pins")
  }
}
