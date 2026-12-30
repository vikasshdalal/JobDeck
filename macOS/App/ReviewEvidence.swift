import SwiftUI

enum ProcessOrder: String, CaseIterable {
  case overall = "Combined"
  case processor = "CPU"
  case memory = "Memory"
  func rank(_ values: [String: [Int]]) -> [(String, [Int])] {
    func score(_ v: [Int]) -> Int {
      switch self {
      case .overall: return max(v[0], v[1] / 20)
      case .processor: return v[0]
      case .memory: return v[1]
      }
    }
    return values.filter { $0.value.count == 2 && $0.value.allSatisfy { $0 >= 0 } }
      .map { ($0.key, $0.value) }.sorted { a, b in
        let left = score(a.1)
        let right = score(b.1)
        return left == right ? a.0 < b.0 : left > right
      }
  }
}

extension MachineEvidence {
  static func recent(_ date: Date?, at now: Date = .now) -> Bool {
    guard let date else { return false }
    return (0..<600).contains(now.timeIntervalSince(date))
  }
  static func network(_ points: [CarePoint], samples: [Checkpoint]) -> String {
    let recent = points.suffix(8)
    let probes = recent.compactMap(\.loss)
    let weak = recent.compactMap(\.signal).filter { $0 < -75 }.count
    let dns = Set(recent.map(\.date))
    let timings = samples.filter { dns.contains($0.date) }.compactMap(\.dns)
    var lines = [String]()
    if weak > 0 {
      lines.append("Wi-Fi below −75 dBm in \(weak) samples. Compare nearer the access point.")
    }
    if probes.contains(where: { $0 > 0 }) {
      lines.append(
        "Packet loss in \(probes.filter{$0>0}.count) of \(probes.count) probes. The endpoint may filter ICMP."
      )
    }
    if timings.contains(where: { $0 < 0 }) {
      lines.append("DNS lookup failed. Check resolver settings and compare the packet test.")
    } else if timings.contains(where: { $0 > 500 }) {
      lines.append("A DNS lookup took over 500 ms. Compare with earlier resolver timings.")
    }
    if lines.isEmpty {
      return probes.isEmpty && timings.isEmpty
        ? "No active test data in these samples."
        : "No flagged readings among available tests in these samples."
    }
    return lines.joined(separator: "\n")
  }
  static func grantChanges(_ prior: String?, _ current: [String]) -> String {
    guard let prior else { return "Initial observation · " + current.joined(separator: ", ") }
    let previous = Set(prior.components(separatedBy: ", "))
    let observed = Set(current)
    var rows = [String]()
    for item in observed.subtracting(previous).sorted() { rows.append("Now visible · " + item) }
    for item in previous.subtracting(observed).sorted() {
      rows.append("Previously visible · " + item)
    }
    return rows.joined(separator: " / ")
  }
}

struct NetworkComparison {
  let date: Date
  let baseline: Date?
  let groups: [String]
  let added: [String]
  let absent: [String]
  let capped: Bool
  init?(raw: [String], previous: [String], baseline: Date?, now: Date = .now) {
    var current = Set<String>()
    for row in raw {
      let parts = row.components(separatedBy: "  ·  ")
      guard parts.count == 4, !parts[0].isEmpty, ["local", "external"].contains(parts[1]),
        parts[2].range(of: #"^(TCP|UDP) [0-9]{1,5}$"#, options: .regularExpression) != nil,
        let count = Int(parts[3]), count > 0
      else { return nil }
      current.insert(parts.dropLast().joined(separator: " · "))
    }
    self.baseline = baseline
    date = now
    capped = raw.count >= 300
    groups = current.sorted()
    added = current.subtracting(previous).sorted()
    absent = Set(previous).subtracting(current).sorted()
  }
  var summary: String {
    if baseline == nil { return "\(groups.count) visible groups · no saved baseline" }
    return "\(groups.count) visible · \(added.count) new · \(absent.count) no longer visible"
  }
  var rows: [String] {
    added.map { (baseline == nil ? "Observed · " : "New · ") + $0 }
      + absent.map { "Absent · " + $0 }
  }
}

struct InspectionResult {
  let mode: String
  var summary: String
  var items: [String] = []
  var privatePage: Bool { ["cloud", "release", "personal"].contains(mode) }
}
struct InspectionPanel: View {
  @ObservedObject var center: ControlRoom
  let privatePage: Bool
  @State private var search = ""
  var body: some View {
    if let result = center.inspection, result.privatePage == privatePage {
      HStack {
        Text(result.summary).foregroundStyle(ice)
        Spacer()
        Button("Dismiss") {
          center.inspection = nil
          search = ""
        }.disabled(center.busy)
      }
      if let summary = result.items.first {
        Text(summary).foregroundStyle(summary.contains("limit reached") ? gold : mintLight)
        if result.items.count > 6 {
          TextField("Filter observations", text: $search).textFieldStyle(.roundedBorder)
        }
        Lines(
          result.items.dropFirst().filter {
            search.isEmpty || result.items.count <= 6 || $0.localizedCaseInsensitiveContains(search)
          })
      }
    }
  }
}

extension AccessNote {
  func matches(_ text: String, destination: String) -> Bool {
    (destination.isEmpty || self.destination == destination)
      && (text.isEmpty || action.localizedCaseInsensitiveContains(text)
        || self.destination.localizedCaseInsensitiveContains(text))
  }
}

struct ContainmentStatus: View {
  @ObservedObject var hub: Communications
  @ObservedObject var center: ControlRoom
  static func label(_ state: Bool?, current: Bool) -> String {
    guard current, let state else { return "Unconfirmed" }
    return state ? "Paused" : "Not paused"
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 10)) { tick in
      let now = tick.date
      let current =
        !hub.pausing && !hub.checking && !center.containing
        && hub.lastCheck >= center.pauseRequested
        && (0..<120).contains(now.timeIntervalSince(hub.lastCheck))
      let flags: [Bool?] = [hub.account[1]?.paused, hub.account[2]?.paused, hub.queue?.paused]
      let names = ["Account 1", "Account 2", "Scheduler"]
      Values(items: flags.indices.map { (names[$0], Self.label(flags[$0], current: current)) })
      if !current || flags.contains(where: { $0 != true }) {
        Text("Verify each unconfirmed or active service before relying on this pause.")
          .foregroundStyle(gold)
      }
    }
    Button("Recheck pause status") { Task { await hub.check() } }.disabled(
      hub.checking || hub.pausing || center.containing)
  }
}
