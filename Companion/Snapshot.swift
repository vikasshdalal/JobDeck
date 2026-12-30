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

#if os(iOS)
  import Security
  import WidgetKit

  struct PocketCounts: Codable {
    let date: Date
    let priority, issues, pending, cpu, memory: Int?
    var expired: Bool { abs(date.timeIntervalSinceNow) > 600 }
    static var key: [String: Any]? {
      guard let group = Bundle.main.object(forInfoDictionaryKey: "GlanceGroup") as? String,
        !group.isEmpty
      else { return nil }
      return [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "jobdeck.glance",
        kSecAttrAccount as String: "counts", kSecAttrAccessGroup as String: group,
      ]
    }
    static func read() -> Self? {
      guard var q = key else { return nil }
      q[kSecReturnData as String] = true
      var raw: CFTypeRef?
      guard SecItemCopyMatching(q as CFDictionary, &raw) == errSecSuccess, let data = raw as? Data,
        let value = try? JSONDecoder().decode(Self.self, from: data), !value.expired
      else { return nil }
      return value
    }
    @discardableResult static func store(_ value: Self?) -> Bool {
      guard var q = key else { return false }
      let removed = SecItemDelete(q as CFDictionary)
      guard let value else { return removed == errSecSuccess || removed == errSecItemNotFound }
      guard let bytes = try? JSONEncoder().encode(value) else { return false }
      q[kSecValueData as String] = bytes
      q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    func number(_ x: Int?) -> String { x.map(String.init) ?? "—" }
    var line: String {
      "Priorities \(number(priority)), job issues \(number(issues)), pending approvals \(number(pending)). CPU \(number(cpu)) percent, memory \(number(memory)) percent."
    }
  }
#endif
