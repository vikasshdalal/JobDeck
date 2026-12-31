import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct FloorReference: Codable, Equatable {
  var id = UUID()
  var aspect: Double
  func url(_ folder: URL) -> URL { folder.appendingPathComponent("floor-\(id.uuidString).jpg") }
  func load(_ folder: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url(folder) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
  }
  // Rasterize only the chosen local file. No original path, PDF actions or photo metadata are kept.
  static func raster(_ url: URL) throws -> CGImage {
    let v = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard url.isFileURL, v.isRegularFile == true, (v.fileSize ?? Int.max) <= 32_000_000 else {
      throw CocoaError(.fileReadTooLarge)
    }
    if url.pathExtension.lowercased() == "pdf" {
      guard let document = PDFDocument(url: url), let page = document.page(at: 0) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      defer { withExtendedLifetime(document) {} }
      let rect = page.bounds(for: .cropBox)
      let k = 1600 / max(rect.width, rect.height)
      guard k.isFinite, k > 0, min(rect.width, rect.height) * k >= 160,
        let img = page.thumbnail(
          of: CGSize(width: rect.width * k, height: rect.height * k), for: .cropBox
        ).cgImage(forProposedRect: nil, context: nil, hints: nil)
      else { throw CocoaError(.fileReadCorruptFile) }
      return img
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let img = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 1800,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { throw CocoaError(.fileReadCorruptFile) }
    return img
  }
  static func save(_ image: CGImage, in folder: URL) throws -> Self {
    let aspect = Double(image.width) / Double(image.height)
    guard (0.2...5).contains(aspect), DeepClean.direct(folder),
      let bytes = NSBitmapImageRep(cgImage: image).representation(
        using: .jpeg, properties: [.compressionFactor: 0.9])
    else { throw CocoaError(.fileWriteUnknown) }
    let ref = Self(aspect: aspect)
    try bytes.write(to: ref.url(folder), options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600], ofItemAtPath: ref.url(folder).path)
    return ref
  }
  // Flood-fill light space inside dark walls. Reject exterior and sparse, nonrectangular areas.
  static func enclosed(_ image: CGImage, at seed: CGPoint) -> CGRect? {
    let w = 384
    let h = max(1, Int(Double(w) * Double(image.height) / Double(image.width)))
    guard h <= 2048,
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let data = ctx.data
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: w, height: h)
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(bounds)
    ctx.draw(image, in: bounds)
    let pixels = data.assumingMemoryBound(to: UInt8.self)
    let x = Int(seed.x * Double(w))
    let y = Int(seed.y * Double(h))
    guard x > 0, x < w - 1, y > 0, y < h - 1, pixels[y * w + x] > 174 else { return nil }
    var queue = [y * w + x]
    var i = 0
    var l = x
    var r = x
    var t = y
    var b = y
    pixels[queue[0]] = 0
    while i < queue.count {
      let p = queue[i]
      let u = p % w
      let v = p / w
      guard u > 0, u < w - 1, v > 0, v < h - 1 else { return nil }
      l = min(l, u)
      r = max(r, u)
      t = min(t, v)
      b = max(b, v)
      for q in [p - 1, p + 1, p - w, p + w] where pixels[q] > 174 {
        pixels[q] = 0
        queue.append(q)
      }
      i += 1
    }
    guard queue.count * 5 > (r - l + 1) * (b - t + 1) * 3 else { return nil }
    return CGRect(
      x: Double(l) / Double(w), y: Double(t) / Double(h), width: Double(r - l + 1) / Double(w),
      height: Double(b - t + 1) / Double(h))
  }
}

struct HomePlanEditor: View {
  @ObservedObject var station: HomeStation
  @ObservedObject var controls: ControlRoom
  @Binding var selected: UUID?
  @Binding var level: Int
  @State private var name = ""
  @State private var draft: CGRect?
  @State private var drawing: CGRect?
  @State private var image: CGImage?
  @State private var notice = ""
  @State private var remove = false
  @State private var clear = false
  @State private var editing: UUID?
  var prefs: HomePreferences { station.preferences }
  var rooms: [HomeZone] { prefs.rooms.filter { $0.floor == level } }
  var folder: URL { controls.file.deletingLastPathComponent() }
  var reference: FloorReference? { prefs.plans?[level] }
  var title: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48)) }
  var valid: Bool {
    guard let draft, draft.width >= 0.03, draft.height >= 0.03, !title.isEmpty else { return false }
    return !rooms.contains {
      $0.id != editing && $0.name.caseInsensitiveCompare(title) == .orderedSame
    }
  }
  func choose(_ id: UUID?) {
    editing = id
    let room = rooms.first { $0.id == id }
    draft = room?.area
    name = room?.name ?? ""
    notice = ""
  }
  func replace(_ value: FloorReference?) {
    let old = reference
    station.edit { p in
      if p.plans == nil { p.plans = [:] }
      p.plans?[level] = value
    }
    if controls.issue.isEmpty && reference == value {
      if let old { try? FileManager.default.removeItem(at: old.url(folder)) }
      image = value?.load(folder)
      notice = ""
    } else {
      notice = "Could not save the plan. Check control storage."
    }
  }
  func browse() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg, .heic, .pdf]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let url = panel.url, !CareMonitor.isHidden else { return }
    do { replace(try FloorReference.save(FloorReference.raster(url), in: folder)) } catch {
      notice = "Choose a readable PNG, JPEG, HEIC or PDF under 32 MB with a standard page shape."
    }
  }
  var body: some View {
    Panel("Floor studio   /   Local only") {
      HStack {
        Picker("Level", selection: $level) {
          ForEach(0..<6, id: \.self) { Text("Floor \($0+1)").tag($0) }
        }.fixedSize()
        Button(reference == nil ? "Import plan…" : "Replace plan…") { browse() }
        if reference != nil { Button("Clear image") { clear = true } }
        if prefs.rooms.isEmpty {
          Button("Six-room starter") {
            station.edit {
              $0.rooms = HomeConsole.demo.map { z in
                var r = z
                r.floor = level
                return r
              }
            }
          }
        }
      }
      Text(
        "Import a PNG, JPEG, HEIC or PDF (first page). Click inside a closed, light room to detect its bounds, or drag a rectangle on the grid. Verify each outline before saving."
      ).foregroundStyle(steel)
      HStack {
        Picker("Room", selection: Binding(get: { editing }, set: choose)) {
          Text("New room").tag(UUID?.none)
          ForEach(rooms) { r in Text(r.name).tag(Optional(r.id)) }
        }.frame(maxWidth: 230)
        TextField("Room name", text: $name)
        if let id = editing {
          Menu("Move to…") {
            ForEach(0..<6, id: \.self) { n in
              Button("Floor \(n+1)") {
                station.edit { p in
                  guard let i = p.rooms.firstIndex(where: { $0.id == id }) else { return }
                  p.rooms[i].floor = n
                }
                level = n
              }.disabled(n == level || prefs.rooms.contains { $0.floor == n && $0.name == name })
            }
          }.fixedSize()
          Button("Remove") { remove = true }
        }
      }
      GeometryReader { g in
        let ratio = reference?.aspect ?? 1.48
        let w = min(g.size.width, g.size.height * ratio)
        let h = w / ratio
        ZStack {
          if let image { Image(decorative: image, scale: 1).resizable().opacity(0.84) }
          Canvas { ctx, _ in
            for n in 0...20 {
              let v = Double(n) / 20
              var grid = Path()
              grid.move(to: CGPoint(x: w * v, y: 0))
              grid.addLine(to: CGPoint(x: w * v, y: h))
              grid.move(to: CGPoint(x: 0, y: h * v))
              grid.addLine(to: CGPoint(x: w, y: h * v))
              ctx.stroke(grid, with: .color(ice.opacity(0.16)), lineWidth: 0.7)
            }
            func box(_ rect: CGRect, _ label: String, _ color: Color) {
              let b = rect.applying(CGAffineTransform(scaleX: w, y: h))
              ctx.fill(Path(b), with: .color(deck.opacity(0.6)))
              ctx.stroke(Path(b), with: .color(color), lineWidth: 2)
              ctx.draw(Text(label).bold().foregroundColor(color), at: CGPoint(x: b.midX, y: b.midY))
            }
            for r in rooms where r.id != editing { box(r.area, r.name, ice) }
            if let rect = drawing ?? draft { box(rect, title.isEmpty ? "New" : title, gold) }
          }
        }.frame(width: w, height: h).contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0).onChanged { v in
              let a = v.startLocation
              let b = v.location
              let box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
                .intersection(CGRect(x: 0, y: 0, width: w, height: h))
              if !box.isNull { drawing = box.applying(CGAffineTransform(scaleX: 1 / w, y: 1 / h)) }
            }.onEnded { v in
              defer { drawing = nil }
              var box = drawing
              if abs(v.translation.width) + abs(v.translation.height) < 6 {
                let pt = CGPoint(x: v.startLocation.x / w, y: v.startLocation.y / h)
                box = image.flatMap { FloorReference.enclosed($0, at: pt) }
              }
              guard let box, box.width >= 0.03, box.height >= 0.03 else {
                notice = "No enclosed room found. Drag across the room to trace it."
                return
              }
              draft = box
              notice = ""
            }
          ).position(x: g.size.width / 2, y: g.size.height / 2)
      }.frame(height: 420).background(space)
      if !notice.isEmpty { Text(notice).foregroundStyle(gold) }
      if let d = draft, rooms.contains(where: { $0.id != editing && $0.area.intersects(d) }) {
        Text("Outline overlaps another room. Check the floor before saving.").foregroundStyle(gold)
      }
      HStack {
        Button(editing == nil ? "Add room" : "Save changes") {
          guard valid, let box = draft else { return }
          let id = editing ?? UUID()
          station.edit { p in
            if let i = p.rooms.firstIndex(where: { $0.id == id }) {
              p.rooms[i].name = title
              p.rooms[i].footprint = box
            } else {
              p.rooms.append(HomeZone(id: id, name: title, floor: level, footprint: box))
            }
          }
          selected = id
          choose(nil)
        }.buttonStyle(ControlStyle(primary: true, tint: ice)).disabled(!valid)
        Button("Reset draft") { choose(editing) }
        Text("\(rooms.count) rooms  ·  Floor \(level+1)").foregroundStyle(steel)
      }
      Text(
        "Redraw an existing room to resize it. Its assignments follow the outline. Imported images stay in private local storage."
      ).font(.caption)
    }
    .onAppear {
      image = reference?.load(folder)
      choose(rooms.first { $0.id == selected }?.id)
    }
    .onChange(of: level) { _, _ in
      image = reference?.load(folder)
      choose(nil)
      selected = nil
    }
    .confirmationDialog("Remove this room and its assignments?", isPresented: $remove) {
      Button("Remove room", role: .destructive) {
        if let id = editing {
          station.edit { $0.remove(id) }
          choose(nil)
          selected = nil
        }
      }
    }
    .confirmationDialog(
      "Remove this floor’s local image? Rooms and assignments are kept.", isPresented: $clear
    ) {
      Button("Clear image", role: .destructive) { replace(nil) }
    }
  }
}
