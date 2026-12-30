import Foundation

// This file is compiled into the saver too. Only device metrics are needed here.
struct OrbitSignal: Equatable, Identifiable {
  enum Target: String { case health, storage, network, security, wa, timeline, brief, learning }
  enum Level: Int { case urgent, review, info }
  let id: String
  let level: Level
  let target: Target
  let label: String
  let headline: String
  let detail: String

  init(
    _ id: String, _ level: Level, _ target: Target, _ label: String, _ headline: String,
    _ detail: String
  ) {
    self.id = id
    self.level = level
    self.target = target
    self.label = label
    self.headline = headline
    self.detail = detail
  }

  static func ordered(_ items: [Self]) -> [Self] {
    items.sorted { $0.level.rawValue < $1.level.rawValue }
  }

  static func device(_ r: Readout, _ trace: [Readout]) -> [Self] {
    var signals = [Self]()
    if ["Serious", "Critical"].contains(r.thermal) {
      signals.append(
        Self(
          "heat", .urgent, .health, "THERMAL", "Thermal pressure is \(r.thermal.lowercased())",
          "Review processor load and defer heavy tasks."))
    }
    if let free = r.free, free < 10e9 {
      signals.append(
        Self(
          "lowSpace", .urgent, .storage, "STORAGE", "Only \(capacity(free)) available",
          "Review disk usage before starting large transfers."))
    }
    for (key, name, limit) in [(\Readout.cpu, "CPU", 85.0), (\Readout.memory, "Memory", 90.0)] {
      let recent = trace.suffix(5).compactMap { $0[keyPath: key] }
      if recent.count == 5 && recent.allSatisfy({ $0 >= limit }) {
        signals.append(
          Self(
            name, .review, .health, "LOAD", "\(name) at or above \(Int(limit))% for five samples",
            "Check active processes and memory use in Mac health."))
      }
    }
    let samples = trace.suffix(20).compactMap(\.cpu)
    if samples.count >= 5 {
      let mean = Int((samples.reduce(0, +) / Double(samples.count)).rounded())
      let peak = Int((samples.max() ?? 0).rounded())
      signals.append(
        Self(
          "cpu", .info, .health, "LOAD", "CPU averaged \(mean)% across \(samples.count) samples",
          "Peak \(peak)%   ·   \(ProcessInfo.processInfo.activeProcessorCount) active cores   ·   Thermal state \(r.thermal.lowercased())"
        ))
    } else {
      signals.append(
        Self(
          "sampler", .info, .health, "SYSTEM",
          "\(ProcessInfo.processInfo.activeProcessorCount) active cores   ·   \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB installed",
          "Thermal state \(r.thermal.lowercased())   ·   Collecting the first five CPU samples"))
    }
    if let used = r.diskPercent, let free = r.free, let total = r.total, free >= 10e9 {
      signals.append(
        Self(
          "space", .info, .storage, "STORAGE", "\(capacity(free)) free of \(capacity(total))",
          "\(Int(used.rounded()))% used   ·   Swap in use \(r.swap.map(capacity) ?? "unavailable")")
      )
    }
    let traffic = trace.suffix(20).compactMap(\.down)
    if let peak = traffic.max(), traffic.count >= 5 {
      signals.append(
        Self(
          "traffic", .info, .network, "NETWORK", "Peak download \(capacity(peak))/s",
          "Average \(capacity(traffic.reduce(0,+)/Double(traffic.count)))/s over \(traffic.count) samples   ·   Ethernet and Wi-Fi interfaces"
        ))
    }
    return ordered(signals)
  }
}

enum OrbitTheme:String,CaseIterable {
  case orbital = "Orbital", cyberpunk = "Cyberpunk", deep = "Deep Space"
  case minimal = "Minimalist", tactical = "Tactical"
}

struct OrbitData {
  var adaptive = false
  var theme = OrbitTheme.orbital
  var reading = Readout()
  var trace = [Readout]()
  var summary: [(String, String)] = []
  var scene = "PRIVATE"
  var signals = [OrbitSignal]()
  var index = 0
  var selected: OrbitSignal? { signals.indices.contains(index) ? signals[index] : signals.first }
  var alertCount: Int { signals.filter { $0.level != .info }.count }
}
