import AppKit

// Shared drawing code. The screen saver is compiled without the dashboard or any account adapters.
@MainActor enum OrbitDrawing {
  static let cyan = NSColor(srgbRed: 0.24, green: 0.88, blue: 1, alpha: 1)
  static let mint = NSColor(srgbRed: 0.38, green: 1, blue: 0.80, alpha: 1)
  static let gold = NSColor(srgbRed: 1, green: 0.74, blue: 0.39, alpha: 1)
  static let violet = NSColor(srgbRed: 0.64, green: 0.58, blue: 1, alpha: 1)
  static let ink = NSColor(srgbRed: 0.9, green: 0.97, blue: 1, alpha: 1)
  static let muted = NSColor(srgbRed: 0.53, green: 0.69, blue: 0.79, alpha: 1)
  static let clock: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm"
    return f
  }()
  static let day: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "EEE   dd MMM   yyyy"
    return f
  }()
  static let utc: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 0)
    f.dateFormat = "HH:mm"
    return f
  }()
  // Original stylized globe mesh in longitude and latitude. The illuminated
  // orbital markers represent the display, never real users or endpoints.
  struct Vertex {
    let x, y, z: Double
    let bright: Bool
  }
  static let mesh: [Vertex] = {
    let land = CGMutablePath()
    func polygon(_ xy: [Int]) {
      land.addLines(
        between: stride(from: 0, to: xy.count, by: 2).map { CGPoint(x: xy[$0], y: xy[$0 + 1]) })
      land.closeSubpath()
    }
    polygon([
      -168, 65, -155, 72, -139, 69, -125, 71, -110, 68, -93, 72, -80, 68, -86, 56, -78, 51, -77, 62,
      -62, 56, -58, 48, -68, 47, -75, 40, -81, 31, -80, 25, -84, 27, -87, 31, -95, 29, -97, 23, -93,
      18, -86, 22, -88, 16, -78, 8, -84, 9, -90, 14, -105, 20, -115, 29, -123, 39, -124, 49, -135,
      56, -147, 62, -161, 56,
    ])
    polygon([
      -82, 11, -70, 12, -61, 10, -50, 1, -35, -6, -41, -19, -49, -25, -55, -35, -64, -42, -68, -55,
      -75, -49, -73, -30, -80, -11,
    ])
    polygon([-73, 78, -40, 84, -15, 79, -25, 69, -44, 60, -55, 69])
    polygon([
      -17, 36, 10, 37, 24, 32, 33, 31, 43, 12, 51, 12, 42, 0, 39, -15, 31, -29, 18, -35, 12, -19, 8,
      -4, 10, 4, -5, 5, -16, 14,
    ])
    polygon([
      -9, 36, -9, 43, 1, 45, -4, 48, 9, 55, 22, 55, 11, 59, 5, 59, 21, 71, 32, 70, 34, 64, 44, 67,
      68, 72, 82, 70, 100, 77, 125, 72, 146, 72, 161, 68, 179, 68, 172, 61, 160, 58, 155, 49, 148,
      61, 137, 54, 141, 44, 128, 40, 128, 33, 120, 37, 121, 28, 109, 19, 106, 7, 101, 14, 104, 1,
      95, 16, 88, 23, 78, 7, 72, 20, 59, 25, 57, 18, 45, 12, 36, 31, 26, 38, 34, 44, 23, 43, 23, 37,
      13, 45, 17, 38, 8, 44, 3, 40,
    ])
    polygon([
      112, -22, 123, -17, 132, -11, 139, -16, 145, -11, 154, -27, 149, -38, 132, -32, 114, -35,
    ])
    polygon([95, 5, 104, 1, 115, -8, 108, -8, 99, -2])
    polygon([108, 3, 118, 7, 120, -3, 112, -4])
    polygon([130, -2, 142, -2, 152, -10, 139, -8])
    polygon([130, 31, 145, 45, 141, 35])
    polygon([46, -15, 51, -12, 47, -25, 43, -24])
    polygon([-9, 50, -3, 59, 2, 51])
    polygon([166, -47, 173, -40, 178, -37, 174, -44])
    var result = [Vertex]()
    for j in -47...47 {
      let latitude = Double(j) * 1.72
      let b = latitude * .pi / 180
      let count = Int(215 * cos(b))
      for i in 0..<count {
        let lon = (Double(i) + (j % 2 == 0 ? 0 : 0.5)) * 360 / Double(count) - 180
        let a = lon * .pi / 180
        if land.contains(CGPoint(x: lon, y: latitude), using: .evenOdd) {
          result.append(
            Vertex(
              x: sin(a) * cos(b), y: sin(b), z: cos(a) * cos(b),
              bright: (i * 139 + j * 67) % 11 == 0))
        }
      }
    }
    return result
  }()
  static func render(_ frame: CGRect, data: OrbitData, date: Date, motion: Bool, drift: Bool) {
    guard let c = NSGraphicsContext.current?.cgContext, frame.width > 0, frame.height > 0 else {
      return
    }
    c.saveGState()
    defer { c.restoreGState() }
    let r = data.reading
    let tau = 2 * Double.pi
    let seconds = date.timeIntervalSinceReferenceDate
    let t = motion ? seconds : 0.0
    let sec = (motion ? seconds : floor(seconds)).truncatingRemainder(dividingBy: 60)
    let origin = CGPoint(x: 640, y: 299)
    let bg = NSColor(srgbRed: 0.006, green: 0.02, blue: 0.048, alpha: 1)
    let cyan: NSColor, mint:NSColor, violet:NSColor, blue:NSColor
    switch data.theme {
    case .orbital: (cyan,mint,violet,blue)=(Self.cyan,Self.mint,Self.violet,NSColor(srgbRed:0.08,green:0.38,blue:1,alpha:1))
    case .cyberpunk: (cyan,mint,violet,blue)=(.systemPink,Self.cyan,.magenta,.purple)
    case .deep: (cyan,mint,violet,blue)=(Self.violet,Self.cyan,.systemIndigo,.systemPurple)
    case .minimal: (cyan,mint,violet,blue)=(Self.ink,Self.muted,Self.ink,.gray)
    case .tactical: (cyan,mint,violet,blue)=(Self.mint,.systemGreen,Self.gold,.systemTeal)
    }
    let coral = NSColor(srgbRed: 1, green: 0.38, blue: 0.34, alpha: 1)
    let faint = cyan.withAlphaComponent(0.18)
    c.setFillColor(bg.cgColor)
    c.fill(frame)
    let scale = min(frame.width / 1280, frame.height / 720)
    c.translateBy(x: frame.midX, y: frame.midY)
    c.scaleBy(x: scale, y: scale)
    if drift { c.translateBy(x: 14 * sin(t / 38), y: 10 * cos(t / 47)) }
    c.translateBy(x: -640, y: -360)
    func text(
      _ s: String, _ x: Double, _ y: Double, _ size: Double, _ color: NSColor,
      _ weight: NSFont.Weight = .regular, _ spacing: Double = 0, _ center: Bool = false,
      _ mono: Bool = false, limit: Double = 1000
    ) {
      let font =
        mono
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
      let a = NSAttributedString(
        string: s, attributes: [.font: font, .foregroundColor: color, .kern: spacing])
      let box = a.size()
      let ratio = min(1, limit / max(1, box.width))
      c.saveGState()
      c.translateBy(x: x, y: y)
      c.scaleBy(x: ratio, y: ratio)
      a.draw(at: CGPoint(x: center ? -box.width / 2 : 0, y: -box.height / 2))
      c.restoreGState()
    }
    func path(_ pts: [CGPoint], _ color: NSColor, _ width: Double = 1) {
      c.beginPath()
      c.addLines(between: pts)
      c.setLineWidth(width)
      c.setStrokeColor(color.cgColor)
      c.strokePath()
    }
    func line(
      _ x: Double, _ y: Double, _ x2: Double, _ y2: Double, _ color: NSColor, _ width: Double = 1
    ) {
      path([CGPoint(x: x, y: y), CGPoint(x: x2, y: y2)], color, width)
    }
    func glow(_ p: CGPoint, _ radius: Double, _ color: NSColor, _ alpha: Double) {
      let shades =
        [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
      guard
        let g = CGGradient(
          colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: shades, locations: nil)
      else { return }
      c.saveGState()
      c.clip(to: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
      c.drawRadialGradient(
        g, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
      c.restoreGState()
    }
    func point(_ radius: Double, _ a: Double) -> CGPoint {
      CGPoint(x: origin.x + radius * cos(a), y: origin.y + radius * sin(a))
    }
    func arc(_ radius: Double, _ start: Double, _ length: Double, _ shade: NSColor, _ width: Double)
    {
      guard length > 0 else { return }
      c.setStrokeColor(shade.cgColor)
      c.setLineWidth(width)
      c.beginPath()
      c.addArc(
        center: origin, radius: radius, startAngle: start, endAngle: start + length,
        clockwise: false)
      c.strokePath()
    }
    func dot(_ at: CGPoint, _ radius: Double, _ color: NSColor) {
      c.setFillColor(color.cgColor)
      c.fillEllipse(
        in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
    }
    func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: NSColor) {
      c.setFillColor(color.cgColor)
      c.fill(CGRect(x: x, y: y, width: w, height: h))
    }
    func beacon(_ p: CGPoint, _ color: NSColor, _ size: Double = 1) {
      glow(p, 16 * size, color, 0.6)
      dot(p, 3 * size, color)
      dot(p, 1.6 * size, ink)
    }
    func percent(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))%" } ?? "—" }
    func bytes(_ v: Double?) -> String {
      guard let v else { return "—" }
      if v < 1000 { return "\(Int(v)) B" }
      if v < 1e6 { return String(format: "%.0f KB", v / 1e3) }
      if v < 1e9 { return String(format: "%.1f MB", v / 1e6) }
      if v < 1e12 { return String(format: "%.1f GB", v / 1e9) }
      return String(format: "%.2f TB", v / 1e12)
    }
    func speed(_ v: Double?) -> String { v == nil ? "—" : bytes(v) + "/s" }
    // Star field, horizon and instrument grid extend past the safe area.
    glow(origin, 575, blue, 0.2)
    glow(CGPoint(x: 556, y: 234), 350, cyan, 0.15)
    glow(CGPoint(x: 753, y: 359), 305, violet, 0.11)
    for i in -24...24 {
      let x = 640 + Double(i) * 48
      line(x, -650, x, 1400, cyan.withAlphaComponent(0.033))
    }
    for i in -15...15 {
      let y = 299 + Double(i) * 48
      line(-500, y, 1800, y, cyan.withAlphaComponent(0.033))
    }
    for i in 0..<(data.theme == .minimal || data.theme == .tactical ? 0:data.theme == .deep ? 1850:1050) {
      let x = Double(i * 3011 % 2039) - 380
      let y = Double(i * i * 157 % 1201) - 250
      let intensity = 0.28 + 0.2 * sin(Double(i) + t * 0.45)
      rect(x, y, i % 8 == 0 ? 1.5 : 0.9, i % 8 == 0 ? 1.5 : 0.9, ink.withAlphaComponent(intensity))
      if i % 87 == 1 { glow(CGPoint(x: x, y: y), 6, cyan, intensity) }
    }
    // Three orbital planes. Front and back halves are composited around the sphere.
    func orbits(front: Bool) {
      if data.theme == .minimal { return }
      if data.theme == .tactical {
        line(310,299,970,299,cyan.withAlphaComponent(0.35))
        line(640,28,640,575,cyan.withAlphaComponent(0.35))
        return
      }
      for (i, color) in [cyan, violet, mint].enumerated() {
        let angle = [-0.41, 0.49, -0.86][i]
        let major = [306.0, 283.0, 246.0][i]
        let minor = [78.0, 105.0, 126.0][i]
        let spin = t * [0.115, 0.078, 0.145][i] + Double(i) * 2.22
        func place(_ a: Double) -> CGPoint {
          let u = major * cos(a)
          let v = minor * sin(a)
          return CGPoint(
            x: 640 + u * cos(angle) - v * sin(angle), y: 299 + u * sin(angle) + v * cos(angle))
        }
        let start = front ? 0.0 : Double.pi
        let pts = (0...100).map { place(start + Double($0) * Double.pi / 100) }
        path(pts, color.withAlphaComponent(front ? 0.44 : 0.22), 0.9)
        for j in 0...2 {
          let a = spin + Double(j) * tau / 3
          guard (sin(a) > 0) == front else { continue }
          path((0...18).map { place(a - Double($0) * 0.008) }, color.withAlphaComponent(0.82), 1.55)
          beacon(place(a), color, j == 0 ? 1.24 : 0.7)
        }
      }
    }
    orbits(front: false)
    let radius = 164.0
    let world = CGRect(x: 476, y: 135, width: 328, height: 328)
    c.saveGState()
    c.setShadow(offset: .zero, blur: 28 * scale, color: cyan.withAlphaComponent(0.56).cgColor)
    dot(origin, radius, bg)
    arc(radius, 0, tau, cyan, 1.65)
    c.restoreGState()
    c.saveGState()
    c.addEllipse(in: world)
    c.clip()
    let shades = [
      bg, NSColor(srgbRed: 0.025, green: 0.09, blue: 0.24, alpha: 1),
      NSColor(srgbRed: 0.03, green: 0.27, blue: 0.48, alpha: 1), cyan.withAlphaComponent(0.76),
    ]
    if let g = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: shades.map(\.cgColor) as CFArray,
      locations: [0, 0.72, 0.965, 1])
    {
      c.drawRadialGradient(
        g, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: radius, options: [])
    }
    let phase = t * 0.037 - 0.55
    let p = cos(phase)
    let q = sin(phase)
    func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
      let b = 0.955 * y - 0.296 * z
      return CGPoint(
        x: 640 + radius * (0.97 * x - 0.243 * b), y: 299 - radius * (0.243 * x + 0.97 * b))
    }
    c.beginPath()
    for i in -11...11 {
      let angle = Double(i) * tau / 24
      var pen = false
      for n in 0...96 {
        let a = Double(n) * tau / 96
        let lat = i < 0 ? (angle + Double.pi / 2) : a / 2 - Double.pi / 2
        let lon = (i < 0 ? a : angle * 2) + phase
        let y = sin(lat)
        let x = cos(lat) * sin(lon)
        let z = cos(lat) * cos(lon)
        if 0.955 * z + 0.296 * y < 0 {
          pen = false
          continue
        }
        let spot = project(x, y, z)
        if pen { c.addLine(to: spot) } else { c.move(to: spot) }
        pen = true
      }
    }
    c.setStrokeColor(cyan.withAlphaComponent(0.22).cgColor)
    c.setLineWidth(0.75)
    c.strokePath()
    var groups = [[CGRect]](repeating: [], count: 4)
    for v in mesh where data.theme != .minimal {
      let z = v.z * p - v.x * q
      let depth = 0.955 * z + 0.296 * v.y
      if depth <= 0 { continue }
      let a = project(v.x * p + v.z * q, v.y, z)
      let w = v.bright ? 2.6 : 1.25 + depth
      groups[v.bright ? 3 : depth > 0.75 ? 2 : depth > 0.4 ? 1 : 0].append(
        CGRect(x: a.x - w / 2, y: a.y - w / 2, width: w, height: w))
    }
    for (n, color) in [cyan.withAlphaComponent(0.52), cyan.withAlphaComponent(0.78), cyan, ink]
      .enumerated() where !groups[n].isEmpty
    {
      c.setFillColor(color.cgColor)
      c.fill(groups[n])
    }
    c.restoreGState()
    orbits(front: true)
    for rr in [168.0, 184, 208, 219] { arc(rr, 0, tau, faint, 0.8) }
    for i in 0..<180 {
      let a = Double(i) * tau / 180
      path(
        [point(207, a), point(i % 15 == 0 ? 195 : i % 5 == 0 ? 200 : 204, a)],
        cyan.withAlphaComponent(i % 5 == 0 ? 0.9 : 0.42), i % 15 == 0 ? 2 : 1)
    }
    for (idx, value) in [r.cpu, r.memory, r.diskPercent].enumerated() {
      let a = Double(idx) * tau / 3 - Double.pi / 2 + 0.04
      let color = [cyan, violet, mint][idx]
      let fraction = (value ?? 0) / 100
      let length = tau / 3 - 0.08
      arc(190, a, length, color.withAlphaComponent(0.15), 5)
      arc(190, a, length * fraction, color, 5)
      if value != nil { beacon(point(190, a + length * fraction), color, 0.85) }
      for j in 0..<32 {
        arc(
          215, a + length * Double(j) / 32, length / 32 * 0.7,
          color.withAlphaComponent(Double(j) / 32 < fraction ? 0.73 : 0.15), 2)
      }
    }
    let secondAngle = sec * tau / 60 - Double.pi / 2
    arc(174, -Double.pi / 2, sec * tau / 60, ink.withAlphaComponent(0.60), 1.1)
    beacon(point(174, secondAngle), ink, 0.82)
    // Clear the clock aperture while retaining the globe silhouette.
    c.saveGState()
    c.addEllipse(in: world)
    c.clip()
    if let g = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [0.0, 0.86, 0.96, 0.86, 0.0].map { bg.withAlphaComponent($0).cgColor } as CFArray,
      locations: [0, 0.21, 0.5, 0.79, 1])
    {
      c.drawLinearGradient(
        g, start: CGPoint(x: 640, y: 192), end: CGPoint(x: 640, y: 406), options: [])
    }
    c.restoreGState()
    text(
      "LOCAL   /   " + String(format: "%02d", Int(sec)), 640, 244, 14, cyan, .semibold, 2.1, true,
      true)
    text(clock.string(from: date), 640, 296, 81, ink, .light, -2.8, true)
    let calendar = Calendar.current
    if let range = calendar.dateInterval(of: .day, for: date) {
      let fraction = date.timeIntervalSince(range.start) / range.duration
      for i in 0..<48 {
        rect(
          546 + Double(i) * 4, 347, 2, i % 6 == 0 ? 8 : 4, Double(i) / 48 < fraction ? cyan : faint)
      }
      text("\(Int(fraction*100))%  OF DAY", 640, 371, 11, ink, .medium, 1.6, true, true)
    }
    // Spread the instruments into the available space on taller windows.
    let room = min(100, max(0, (frame.height / scale - 720) / 2))
    let lift = room * 0.43
    c.saveGState()
    c.translateBy(x: 0, y: -room * 0.68)
    // Flight display header and range marks.
    for side in [-1.0, 1] {
      line(640 + side * 596, 69, 640 + side * 212, 69, faint)
      line(640 + side * 596, 69, 640 + side * 525, 69, cyan, 2)
      path(
        [
          CGPoint(x: 640 + side * 212, y: 69), CGPoint(x: 640 + side * 195, y: 52),
          CGPoint(x: 640 + side * 166, y: 52),
        ], faint)
      for i in 0..<6 {
        let x = 640 + side * (225 + Double(i) * 7)
        line(x, 63, x + side * 4, 58, cyan.withAlphaComponent(0.7 - Double(i) * 0.1), 2)
      }
    }
    c.saveGState()
    c.translateBy(x: 65, y: 41)
    c.rotate(by: -0.52)
    c.setLineWidth(1.6)
    c.setStrokeColor(cyan.cgColor)
    c.strokeEllipse(in: CGRect(x: -21, y: -7, width: 42, height: 14))
    c.strokeEllipse(in: CGRect(x: -13, y: -13, width: 26, height: 26))
    dot(.zero, 4.3, cyan)
    dot(CGPoint(x: 19, y: 3), 2.4, ink)
    c.restoreGState()
    text("ORBIT", 98, 40, 22, ink, .bold, 4)
    text("JOBDECK", 205, 41, 13, muted, .medium, 2, false, true)
    text(day.string(from: date).uppercased(), 640, 42, 15, ink, .medium, 2.1, true, true)
    text(utc.string(from: date) + " UTC", 964, 41, 14, muted, .medium, 1.2, false, true)
    line(1074, 32, 1074, 50, faint)
    beacon(CGPoint(x: 1100, y: 41), mint, 0.83)
    text(data.scene, 1115, 41, 13, mint, .semibold, 1.3, false, true)
    if data.alertCount > 0 {
      let hue = data.signals.first?.level == .urgent ? coral : gold
      beacon(CGPoint(x: 330, y: 41), hue, 0.86)
      text("\(data.alertCount) TO CHECK", 345, 41, 12, hue, .medium, 1.25, false, true)
    }
    c.restoreGState()
    func instrument(
      _ x: Double, _ y: Double, _ title: String, _ value: String, _ detail: String,
      _ key: KeyPath<Readout, Double?>, _ hue: NSColor, _ fixed: Bool = false
    ) {
      let width = 268.0
      let corners = [
        CGPoint(x: x, y: y), CGPoint(x: x + width - 15, y: y), CGPoint(x: x + width, y: y + 15),
        CGPoint(x: x + width, y: y + 124), CGPoint(x: x + 12, y: y + 124),
        CGPoint(x: x, y: y + 112), CGPoint(x: x, y: y),
      ]
      c.beginPath()
      c.addLines(between: corners)
      c.setFillColor(NSColor(srgbRed: 0.018, green: 0.061, blue: 0.112, alpha: 0.79).cgColor)
      c.fillPath()
      path(corners, hue.withAlphaComponent(0.27))
      line(x, y, x + 45, y, hue, 1.6)
      line(x, y, x, y + 17, hue, 1.6)
      for j in 0..<3 {
        let xx = x + width - 26 - Double(j) * 7
        line(xx, y + 10, xx + 5, y + 15, hue.withAlphaComponent(0.72 - 0.19 * Double(j)), 2)
      }
      text(title, x + 16, y + 22, 13, hue, .semibold, 1.75, false, true)
      text(value, x + 15, y + 55, 32, ink, .medium, -0.8, false, false, limit: 232)
      text(detail, x + 16, y + 82, 13.5, muted, .medium, 0.3, false, false, limit: 235)
      let samples = data.trace.suffix(60).map { $0[keyPath: key] }
      let high =
        fixed
        ? 100.0
        : key == \Readout.free ? max(1, r.total ?? 1) : max(1, samples.compactMap { $0 }.max() ?? 1)
      var points = [CGPoint]()
      let floor = y + 115
      let start = x + 16
      for i in 0..<30 {
        rect(start + Double(i) * 8, floor - 2, 1, 2, hue.withAlphaComponent(0.23))
      }
      func plot() {
        guard let a = points.first, let b = points.last else { return }
        c.beginPath()
        c.addLines(between: points + [CGPoint(x: b.x, y: floor), CGPoint(x: a.x, y: floor)])
        c.setFillColor(hue.withAlphaComponent(0.13).cgColor)
        c.fillPath()
        path(points, hue, 1.45)
      }
      for (i, v) in samples.enumerated() {
        guard let v else {
          plot()
          points = []
          continue
        }
        let px = start + 236 - Double(samples.count - 1 - i) * 4
        points.append(CGPoint(x: px, y: floor - 1 - 18 * v / high))
      }
      plot()
      if let p = points.last { beacon(p, hue, 0.75) }
    }
    #if JOBDECK_SCREENSHOTS
      let cores = 8
      let ram = 32.0
    #else
      let cores = ProcessInfo.processInfo.activeProcessorCount
      let ram = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    #endif
    let used =
      r.memory.map { String(format: "%.1f of %.0f GB in use", ram * $0 / 100, ram) }
      ?? "\(Int(ram)) GB installed"
    let read = speed(r.diskRead)
    let write = speed(r.diskWrite)
    let peakDown = data.trace.compactMap(\.down).suffix(60).max()
    let peakUp = data.trace.compactMap(\.up).suffix(60).max()
    let storageFirst=data.adaptive && (r.free ?? .infinity)<10e9
    let heatFirst=data.adaptive && ["Serious","Critical"].contains(r.thermal)
    let showMeeting=data.adaptive && data.scene=="MEETING" && data.summary.count>=2 && !heatFirst
    instrument(
      44, storageFirst ? 376+lift : 98 - lift, "PROCESSOR", percent(r.cpu),
      "\(cores) cores   /   \(r.thermal)", \.cpu, cyan, true)
    instrument(44, 237, "MEMORY", percent(r.memory), used, \.memory, violet, true)
    instrument(
      44, storageFirst ? 98-lift : 376 + lift, "DISK FREE", bytes(r.free),
      percent(r.diskPercent) + " used   /   " + bytes(r.total) + " total", \.free, mint)
    instrument(
      968, heatFirst ? 376+lift : 98 - lift, showMeeting ? data.summary[0].0 : "DOWNLOAD", showMeeting ? data.summary[0].1 : speed(r.down), showMeeting ? "Down   /   "+speed(r.down) : "Recent peak   /   " + speed(peakDown), \.down,
      mint)
    instrument(968, 237, "UPLOAD", speed(r.up), "Recent peak   /   " + speed(peakUp), \.up, cyan)
    instrument(
      968, heatFirst ? 98-lift : 376 + lift, r.temperature == nil ? "THERMAL STATE" : "CHIP PEAK", r.temperatureText,
      r.temperature == nil ? "macOS thermal state" : "Thermal state   /   " + r.thermal,
      \.temperature, gold)
    for side in [-1.0, 1] {
      for row in -1...1 {
        let y = 299 + Double(row) * (139 + lift)
        let start = 640 + side * 328
        let end = 640 + side * (row == 0 ? 221 : 177)
        let dy = Double(row) * (-24 - lift)
        path(
          [
            CGPoint(x: start, y: y), CGPoint(x: start - side * 36, y: y),
            CGPoint(x: start - side * 60, y: y + dy), CGPoint(x: end, y: y + dy),
          ], cyan.withAlphaComponent(0.29))
        dot(CGPoint(x: start - side * 36, y: y), 2, cyan)
      }
    }
    c.translateBy(x: 0, y: room * 0.42)
    if let signal = data.selected {
      let hue = signal.level == .urgent ? coral : signal.level == .review ? gold : cyan
      rect(44, 536, 1192, 78, hue.withAlphaComponent(0.056))
      rect(44, 536, 3, 78, hue)
      line(47, 536, 1236, 536, hue.withAlphaComponent(0.32))
      line(47, 614, 1236, 614, hue.withAlphaComponent(0.23))
      beacon(CGPoint(x: 72, y: 558), hue, 0.88)
      text(
        signal.level == .urgent ? "PRIORITY" : signal.level == .review ? "REVIEW" : "INSIGHT", 86,
        558, 12, hue, .semibold, 1.8, false, true)
      text(signal.label, 70, 588, 14, ink, .semibold, 1.2, false, true, limit: 143)
      line(230, 551, 230, 599, hue.withAlphaComponent(0.35))
      text(signal.headline, 258, 559, 21, ink, .semibold, 0, false, false, limit: 748)
      text(signal.detail, 258, 589, 15.5, muted, .regular, 0, false, false, limit: 748)
      text(
        String(format: "%02d  /  %02d", data.index + 1, data.signals.count), 1136, 561, 16, hue,
        .medium, 1, true, true)
      let n = data.signals.count
      let step = min(16.0, 142 / Double(n))
      for i in 0..<n {
        let color =
          data.signals[i].level == .urgent ? coral : data.signals[i].level == .review ? gold : cyan
        rect(
          1136 + step * (Double(i) - Double(n) / 2), 586, step - 3, 4,
          color.withAlphaComponent(i == data.index ? 1 : 0.34))
      }
    }
    c.translateBy(x: 0, y: room * 0.23)
    let items =
      data.summary.isEmpty
      ? [("DISK READ", read), ("DISK WRITE", write), ("SWAP", bytes(r.swap)), ("UPTIME", r.uptime)]
      : data.summary
    for (n, item) in items.prefix(4).enumerated() {
      let x = 193 + 298 * Double(n)
      let color = [cyan, mint, gold, violet][n]
      if n > 0 { line(x - 149, 642, x - 149, 688, faint) }
      text(item.0, x, 647, 12.5, muted, .semibold, 1.7, true, true)
      text(item.1, x, 677, 21, color, .medium, 0, true, false, limit: 270)
    }
  }
}
