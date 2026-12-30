import CryptoKit
import Foundation
import Network
import Security
import SwiftUI
import UniformTypeIdentifiers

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
  case pocket = 7
  case parcel = 8
}
struct PhoneSummary: Codable {
  var date = Date()
  var running, issues, priority: Int?
  var cpu, ram, free: Double?
  var accounts: [String]
  var queue: String
  var result: String?
  var routineDate: Date? = nil
  var access: PocketAccess? = nil
  var download: PocketFile? = nil
  var reviewCard: String? = nil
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

struct PocketRequest: Codable {
  enum Kind: String, Codable {
    case enroll, approve, decline, ask, clear, wellness, diagnose, fetch, reviewCard, homeSnapshot
  }
  var kind: Kind
  var clientBuild: Int? = nil
  var id: UUID?
  var bytes: Data?
  var text: String?
  var wellness: Wellness?
  var home: RoomPacket? = nil
  func packet() throws -> Data {
    let body = try JSONEncoder().encode(self)
    guard body.count <= 2048 else { throw CocoaError(.fileWriteOutOfSpace) }
    return Data([PhoneCommand.pocket.rawValue, UInt8(body.count >> 8), UInt8(body.count & 255)])
      + body
  }
}
struct RoomPacket: Codable {
  struct Reading: Codable {
    let label, kind: String
    let value: Double
    var valid: Bool {
      guard RoomPacket.labelOK(label),value.isFinite else { return false }
      switch kind {
      case "light","switch","outlet","occupancy","motion","door","leak": return value == 0 || value == 1
      case "temperature": return (-100...150).contains(value)
      case "humidity","battery": return (0...100).contains(value)
      case "carbon_dioxide","illuminance": return (0...1_000_000).contains(value)
      default: return false
      }
    }
  }
  let room: String
  let date: Date
  let items: [Reading]
  static func labelOK(_ label:String) -> Bool {
    (1...48).contains(label.utf8.count) && !label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
      && !label.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
  }
  func valid(at now:Date) -> Bool {
    Self.labelOK(room) && (-10...60).contains(now.timeIntervalSince(date))
      && (1...10).contains(items.count) && items.allSatisfy(\.valid)
  }
}

struct Wellness: Codable {
  let date: Date
  let steps, minutes: Int?
  var valid: Bool {
    abs(date.timeIntervalSinceNow) < 3600 && Calendar.current.isDateInToday(date)
      && (steps != nil || minutes != nil) && (0...250000).contains(steps ?? 0)
      && (0...1440).contains(minutes ?? 0)
  }
  var briefing: String {
    let stats = [steps.map { "\($0.formatted()) steps" }, minutes.map { "\($0) exercise minutes" }]
      .compactMap { $0 }.joined(separator: " · ")
    return stats + " today · "
      + ((minutes ?? 0) > 0
        ? "Your exercise is included in today’s briefing."
        : "Choose a break in your next open calendar window.")
  }
}
struct PocketTicket: Identifiable, Codable, Equatable {
  var id = UUID()
  let title: String
  let pending: Bool
  var expires = Date().addingTimeInterval(120)
  func proof(_ accept: Bool) -> Data {
    Data("Jobdeck.Pocket.1|\(id.uuidString)|\(accept ? "approve":"decline")|\(title)".utf8)
  }
  func verifies(_ bytes: Data, key: Data, accept: Bool, now: Date = Date()) -> Bool {
    guard expires > now, let verifier = try? P256.Signing.PublicKey(x963Representation: key),
      let signature = try? P256.Signing.ECDSASignature(derRepresentation: bytes)
    else { return false }
    return verifier.isValidSignature(signature, for: proof(accept))
  }
}
struct PocketAccess: Codable {
  var macProtocol: Int? = nil
  var acceptsHome: Bool? = nil
  var tickets = [PocketTicket]()
  var enrolled: String?
  var handoff = false
  var diagnostics: Bool?
  var briefing: String?
  var proximity: UUID?
  var offer: FileOffer?
  var receiveID: UUID?
  var acceptHealth = false
  var turns = [String]()
  var expiry: Date?
  static func fingerprint(_ key: Data) -> String {
    SHA256.hash(data: key).prefix(8).map { String(format: "%02X", $0) }.joined()
  }
}
enum PrivateRoute {
  static func valid(_ host: String) -> Bool {
    guard let ip = IPv4Address(host), ip.debugDescription == host else { return false }
    let octets = Array(ip.rawValue)
    guard octets.count == 4 else { return false }
    switch (octets[0], octets[1]) {
    case (10, _), (172, 16...31), (192, 168), (100, 64...127): return true
    default: return false
    }
  }
  static func endpoint(_ host: String, _ port: String) -> NWEndpoint? {
    guard valid(host), let n = UInt16(port), n >= 1024, let port = NWEndpoint.Port(rawValue: n)
    else { return nil }
    return .hostPort(host: NWEndpoint.Host(host), port: port)
  }
}

struct FileOffer: Codable, Identifiable {
  let id: UUID
  let name: String
  let size: Int
  var label: String { "\(name) · \(size) bytes" }
}
struct PocketFile: Codable, FileDocument, Identifiable {
  static let limit = 512 * 1024
  static let wireLimit = 720000
  let id: UUID
  let name: String
  let content: Data
  var offer: FileOffer { FileOffer(id: id, name: name, size: content.count) }
  static var readableContentTypes: [UTType] { [.data] }
  static func valid(_ name: String) -> Bool {
    !name.hasPrefix(".") && !name.contains("..") && name.utf8.count <= 128
      && name.range(
        of: #"^[\p{L}\p{N}_() .-]+\.(pdf|png|jpg|jpeg|txt|md|csv|json|rtf)$"#,
        options: [.regularExpression, .caseInsensitive]) != nil
      && name.rangeOfCharacter(from: .newlines) == nil
  }
  var valid: Bool { Self.valid(name) && content.count <= Self.limit }
  init(id: UUID = UUID(), name: String, content: Data) throws {
    self.id = id
    self.name = name
    self.content = content
    guard valid else { throw CocoaError(.fileReadCorruptFile) }
  }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else {
      throw CocoaError(.fileReadCorruptFile)
    }
    try self.init(name: configuration.file.filename ?? "Document.txt", content: data)
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    guard valid else { throw CocoaError(.fileReadCorruptFile) }
    return FileWrapper(regularFileWithContents: content)
  }
  static func read(_ url: URL, id: UUID = UUID()) throws -> Self {
    let granted = url.startAccessingSecurityScopedResource()
    defer { if granted { url.stopAccessingSecurityScopedResource() } }
    let v = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard v.isRegularFile == true, v.isSymbolicLink != true, (v.fileSize ?? Int.max) <= limit,
      Self.valid(url.lastPathComponent)
    else { throw CocoaError(.fileReadCorruptFile) }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    return try Self(
      id: id, name: url.lastPathComponent, content: try file.read(upToCount: limit + 1) ?? Data())
  }
  func packet() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    let data = try encoder.encode(self)
    guard valid, data.count <= Self.wireLimit else { throw CocoaError(.fileReadCorruptFile) }
    var length = UInt32(data.count).bigEndian
    return Data([PhoneCommand.parcel.rawValue]) + withUnsafeBytes(of: &length) { Data($0) } + data
  }
}
struct SaveHandoff: View {
  @Binding var item: PocketFile?
  @State private var exporting = false
  @State private var status = ""
  var body: some View {
    if let item {
      Text("Received · " + item.offer.label).privacySensitive()
      Button("Save a copy…") { exporting = true }
        .fileExporter(
          isPresented: $exporting, document: item, contentType: .data, defaultFilename: item.name
        ) { result in
          if case .success = result {
            self.item = nil
          } else {
            status = "Could not save. Choose a different destination."
          }
        }
      Button("Discard") { self.item = nil }
      if !status.isEmpty { Text(status) }
    }
  }
}
