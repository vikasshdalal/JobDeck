import Foundation
import IOKit

// Read only temperature keys. SMC support and the set of sensors vary by model.
#if !SAVER
  enum ChipSensor {
    private static let candidates = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
      .map {
        ("Tp0" + String($0)).utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
      }
    private static func read(_ connection: io_connect_t, key: UInt32, info: Bool) -> UInt32? {
      var packet = [UInt32](repeating: 0, count: 20)
      packet[0] = key
      packet[7] = info ? 0 : 4
      packet[10] = (info ? 9 : 5) << 16
      var result = [UInt32](repeating: 0, count: 20)
      var size = 80
      let status = packet.withUnsafeBytes { input in
        result.withUnsafeMutableBytes { out in
          IOConnectCallStructMethod(
            connection, 2, input.baseAddress, input.count, out.baseAddress, &size)
        }
      }
      guard status == KERN_SUCCESS, size == 80, result[10] & 0xff == 0 else { return nil }
      if info { return result[7] == 4 && result[8] == 0x666c_7420 ? key : nil }
      return result[12]
    }
    // Probe the supported keys once per sampler. Rediscover on a failed
    // read and periodically to pick up additional sensors.
    struct Discovery {
      var keys: [UInt32] = []
      var nextProbe = 0.0
    }
    static func peak(using cache: inout Discovery) -> Double? {
      let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
      guard service != 0 else { return nil }
      defer { IOObjectRelease(service) }
      var connection: io_connect_t = 0
      guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else {
        return nil
      }
      defer { IOServiceClose(connection) }
      let now = ProcessInfo.processInfo.systemUptime
      if now >= cache.nextProbe {
        cache.keys = candidates.filter { read(connection, key: $0, info: true) != nil }
        cache.nextProbe = now + 600
      }
      let peak = cache.keys.compactMap { key -> Double? in
        guard let bits = read(connection, key: key, info: false) else { return nil }
        let value = Double(Float(bitPattern: bits))
        return (12...125).contains(value) ? value : nil
      }.max()
      if peak == nil && !cache.keys.isEmpty { cache.nextProbe = 0 }
      return peak
    }
  }

#endif

func diskCounters() -> (read: Double, write: Double)? {
  var iterator: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(
      kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
  else { return nil }
  defer { IOObjectRelease(iterator) }
  var read = 0.0
  var write = 0.0
  var found = false
  while true {
    let entry = IOIteratorNext(iterator)
    guard entry != 0 else { break }
    defer { IOObjectRelease(entry) }
    guard
      let data = IORegistryEntryCreateCFProperty(
        entry, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        as? [String: NSNumber],
      let r = data["Bytes (Read)"], let w = data["Bytes (Write)"]
    else { continue }
    read += r.doubleValue
    write += w.doubleValue
    found = true
  }
  return found ? (read, write) : nil
}
