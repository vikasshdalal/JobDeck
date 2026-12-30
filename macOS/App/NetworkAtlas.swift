import SwiftUI

private struct RegionPin: Identifiable {
  let lat: Int, lon: Int, count: Int
  var id: String { "\(lat),\(lon)" }
  init?(_ row: String) {
    let parts = row.split(separator: ",").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    lat = parts[0]
    lon = parts[1]
    count = parts[2]
  }
}

struct NetworkAtlas: View {
  @State private var angle = 0.0
  @GestureState private var drag = 0.0
  @State private var pins = [RegionPin]()
  @State private var status = "Capture a local snapshot to count external connections."
  @State private var busy = false
  @AppStorage("studio.theme") private var theme = OrbitTheme.orbital
  var body: some View {
    Panel("Connection globe  /  Offline") {
      HStack(spacing: 20) {
        Canvas { ctx, size in
          let spin = angle + drag
          let r = min(size.width, size.height) / 2 - 9
          let center = CGPoint(x: size.width / 2, y: size.height / 2)
          func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint? {
            guard z * cos(spin) - x * sin(spin) >= 0 else { return nil }
            return CGPoint(x: center.x + r * (x * cos(spin) + z * sin(spin)), y: center.y - r * y)
          }
          let sphere = Path(
            ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
          ctx.fill(
            sphere,
            with: .radialGradient(
              Gradient(colors: [deck, theme.tint.opacity(0.2)]), center: center, startRadius: 0,
              endRadius: r))
          ctx.stroke(sphere, with: .color(theme.tint), lineWidth: 1)
          var land = Path()
          for v in OrbitDrawing.mesh {
            if let p = project(v.x, v.y, v.z) {
              land.addRect(CGRect(x: p.x, y: p.y, width: 1.6, height: 1.6))
            }
          }
          ctx.fill(land, with: .color(theme.tint.opacity(0.8)))
          for pin in pins {
            let lat = Double(pin.lat) * Double.pi / 180
            let lon = Double(pin.lon) * Double.pi / 180
            if let p = project(sin(lon) * cos(lat), sin(lat), cos(lon) * cos(lat)) {
              let d = 6 + min(14, sqrt(Double(pin.count)))
              let dot = Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
              ctx.fill(dot, with: .color(gold))
              ctx.stroke(dot, with: .color(.white), lineWidth: 1)
            }
          }
        }.frame(width: 228, height: 228).contentShape(Circle()).gesture(
          DragGesture().updating($drag) { v, d, _ in d = v.translation.width / 100 }.onEnded {
            angle += $0.translation.width / 100
          })
        VStack(alignment: .leading, spacing: 10) {
          Text(status).fixedSize(horizontal: false, vertical: true)
          Text(
            "Drag to rotate. Gold dots show approximate network regions from your optional offline index. They can be relays or hosting providers."
          ).foregroundStyle(steel)
          Button(busy ? "Reading…" : "Capture snapshot") {
            busy = true
            Task {
              defer { busy = false }
              do {
                let rows =
                  try await Engine.request(["operation": "diagnostics", "task": "atlas"]).rows ?? []
                status = rows.first ?? "No data"
                pins = rows.dropFirst().compactMap(RegionPin.init)
                angle = -Double(pins.first?.lon ?? 0) * Double.pi / 180
              } catch {
                pins = []
                status = "Snapshot unavailable."
              }
            }
          }.buttonStyle(ControlStyle(tint: ice)).disabled(busy)
          if !pins.isEmpty {
            Menu("Locate region") {
              ForEach(pins) { pin in
                Button("\(pin.lat)°, \(pin.lon)° · \(pin.count) connections") {
                  angle = -Double(pin.lon) * Double.pi / 180
                }
              }
            }
          }
        }
      }
    }
  }
}
