import Foundation

struct Instrument: Codable, Hashable, Identifiable {
  let title: String
  let reading: String
  var id: String { title }
}
struct Glance: Codable, Hashable {
  let date: Date
  let values: [Instrument]
  let warning: Bool
  var stale: Bool { Date().timeIntervalSince(date) > 90 }
}
#if os(iOS)
  import ActivityKit
  struct PocketActivity: ActivityAttributes {
    typealias ContentState = Glance
  }
#endif
