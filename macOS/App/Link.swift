import CryptoKit
import Foundation
import Network
import Security

struct LinkKey: Codable {
  let id: UUID
  let secret: Data
  init() {
    id = UUID()
    secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
  }
  var code: String { id.uuidString + "." + secret.base64EncodedString() }
  init?(code: String) {
    let parts = code.split(separator: ".")
    guard parts.count == 2, let uuid = UUID(uuidString: String(parts[0])),
      let value = Data(base64Encoded: String(parts[1])), value.count == 32
    else { return nil }
    id = uuid
    secret = value
  }
  var name: String { "JD-" + id.uuidString }
  static let service = "_jobdeck5._tcp"
  func parameters() -> NWParameters {
    let tls = NWProtocolTLS.Options()
    let options = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
    // ECDHE-PSK with ChaCha20-Poly1305. The Bonjour name never carries the PSK.
    sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: 0xCCAC)!)
    let key = secret.withUnsafeBytes { DispatchData(bytes: $0) }
    let identity = Data(name.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_add_pre_shared_key(
      options, key as __DispatchData, identity as __DispatchData)
    sec_protocol_options_set_tls_tickets_enabled(options, false)
    return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
  }
}
enum PhoneCommand: UInt8 {
  case pair = 1
  case summary = 2
  case replies = 3
  case schedules = 4
  case both = 5
  case health = 6
}
struct PhoneSummary: Codable {
  var date = Date()
  var running, issues, priority: Int?
  var cpu, ram, free: Double?
  var accounts: [String]
  var queue: String
  var result: String?
  var routineDate: Date? = nil
}

enum PairStore {
  private static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "local.jobdeck.link5", kSecAttrAccount as String: "companion",
    ]
  }
  static func read() -> LinkKey? {
    var q = query
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data,
      let code = String(data: bytes, encoding: .utf8)
    else { return nil }
    return LinkKey(code: code)
  }
  @discardableResult static func remove() -> Bool {
    let status = SecItemDelete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }
  static func store(_ key: LinkKey) -> Bool {
    var q = query
    q[kSecValueData as String] = Data(key.code.utf8)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    return remove() && SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }
}

struct PocketHealth {
  let major, minor, battery, charging, ownerAuth, biometrics, watch: UInt8
  let date = Date()
  init?(_ data: Data) {
    let bytes = Array(data)
    guard bytes.count == 7, (17...99).contains(bytes[0]), bytes[1] < 100,
      bytes[2] <= 100 || bytes[2] == 255,
      bytes[3...].allSatisfy({ $0 <= 2 })
    else { return nil }
    (major, minor, battery, charging, ownerAuth, biometrics, watch) = (
      bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6]
    )
  }
  var fresh: Bool { Date().timeIntervalSince(date) < 65 }
  var detail: String {
    let charge =
      battery == 255 ? "Battery unknown" : "\(battery)%" + (charging == 1 ? " · charging" : "")
    let available = ["unavailable", "available", "unknown"]
    return "iOS \(major).\(minor) · " + charge + "\nDevice authentication "
      + available[Int(ownerAuth)] + " · biometrics " + available[Int(biometrics)] + "\nReported "
      + date.formatted() + " · " + (fresh ? "current" : "stale")
  }
}
