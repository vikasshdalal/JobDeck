import Darwin
import Foundation
import IOKit.ps

func capacity(_ bytes: Double) -> String {
  ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

struct Readout {
  var cpu: Double?, memory: Double?, free: Double?, total: Double?, swap: Double?
  var down: Double?, up: Double?
  var temperature: Double?, diskRead: Double?, diskWrite: Double?
  #if !SAVER
    var sensors = ChipSensor.Discovery()
  #endif
  var previousDisk: (Double, Double, Double)?
  var temperatureText: String { temperature.map { String(Int($0.rounded())) + "°C" } ?? thermal }
  var diskPercent: Double? {
    guard let total, let free, total > 0 else { return nil }
    return min(100, max(0, (1 - free / total) * 100))
  }
  var thermal = "Unknown", battery = "No battery reported"
  var previousCPU: (Double, Double)?, previousNet: (Double, Double, Double)?
  var pressure: Bool { ["Serious", "Critical"].contains(thermal) || (free ?? .infinity) < 10e9 }
  var uptime: String {
    let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
    return "\(minutes/1440)d \(minutes/60%24)h \(minutes%60)m"
  }
  mutating func sample() {
    diskRead = nil
    diskWrite = nil
    if let counts = diskCounters() {
      let stamp = ProcessInfo.processInfo.systemUptime
      if let (r, w, t) = previousDisk, stamp > t, counts.read >= r, counts.write >= w {
        diskRead = (counts.read - r) / (stamp - t)
        diskWrite = (counts.write - w) / (stamp - t)
      }
      previousDisk = (counts.read, counts.write, stamp)
    }
    #if !SAVER
      temperature = ChipSensor.peak(using: &sensors)
    #endif
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var ticks = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: ticks) / 4)
    let result = withUnsafeMutablePointer(to: &ticks) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    cpu = nil
    if result == KERN_SUCCESS {
      let t = ticks.cpu_ticks
      let active = Double(t.0) + Double(t.1) + Double(t.3)
      let sum = active + Double(t.2)
      if let p = previousCPU, sum > p.1, active >= p.0 {
        cpu = min(100, 100 * (active - p.0) / (sum - p.1))
      }
      previousCPU = (active, sum)
    }
    var vm = vm_statistics64()
    count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / 4)
    let ok = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    let used =
      Double(vm.internal_page_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)
      - Double(vm.purgeable_count)
    memory =
      ok == KERN_SUCCESS
      ? min(
        100,
        max(0, used * Double(vm_page_size) * 100 / Double(ProcessInfo.processInfo.physicalMemory)))
      : nil
    var x = xsw_usage()
    var n = MemoryLayout<xsw_usage>.size
    swap = sysctlbyname("vm.swapusage", &x, &n, nil, 0) == 0 ? Double(x.xsu_used) : nil
    let fs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
    free = (fs?[.systemFreeSize] as? NSNumber)?.doubleValue
    total = (fs?[.systemSize] as? NSNumber)?.doubleValue
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "Nominal"
    case .fair: thermal = "Fair"
    case .serious: thermal = "Serious"
    case .critical: thermal = "Critical"
    @unknown default: thermal = "Unknown"
    }
    var first: UnsafeMutablePointer<ifaddrs>?
    down = nil
    up = nil
    if getifaddrs(&first) == 0, let head = first {
      defer { freeifaddrs(head) }
      var rx = 0.0
      var tx = 0.0
      var cursor = first
      while let ptr = cursor {
        let i = ptr.pointee
        cursor = i.ifa_next
        guard i.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
          String(cString: i.ifa_name).hasPrefix("en"),
          let stats = i.ifa_data?.assumingMemoryBound(to: if_data.self).pointee
        else { continue }
        rx += Double(stats.ifi_ibytes)
        tx += Double(stats.ifi_obytes)
      }
      let now = ProcessInfo.processInfo.systemUptime
      if let p = previousNet, now > p.2, rx >= p.0, tx >= p.1 {
        down = (rx - p.0) / (now - p.2)
        up = (tx - p.1) / (now - p.2)
      }
      previousNet = (rx, tx, now)
    }
    battery = "No battery reported"
    if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
    {
      for source in list {
        guard
          let data = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue()
            as? [String: Any],
          let charge = data[kIOPSCurrentCapacityKey] as? Int,
          let maxCharge = data[kIOPSMaxCapacityKey] as? Int, maxCharge > 0
        else { continue }
        battery =
          "\(100*charge/maxCharge)% · " + (data[kIOPSPowerSourceStateKey] as? String ?? "Battery")
        if data[kIOPSIsChargingKey] as? Bool == true { battery += " · Charging" }
        if let health = data["BatteryHealth"] as? String { battery += " · " + health }
        break
      }
    }
  }
}
