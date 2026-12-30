// Standalone, unprivileged helper. Only operates on the installed Jobdeck and
// a pre-staged sibling on the same volume after the initiating process exits.
import AppKit
import Darwin

let args = CommandLine.arguments
let target = "/Applications/Jobdeck.app"
let releases = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
  ".local/share/mac-job-dashboard/controls/Releases")
guard args.count == 5, let pid = Int32(args[1]), pid > 1,
  let parent = NSRunningApplication(processIdentifier: pid), parent.bundleURL?.path == target,
  pid == getppid(), releases.resolvingSymlinksInPath().path == releases.path
else { exit(2) }
let stage = URL(fileURLWithPath: args[2])
guard stage.deletingLastPathComponent().path == releases.path, stage.pathExtension == "app",
  UUID(uuidString: stage.deletingPathExtension().lastPathComponent) != nil,
  stage.resolvingSymlinksInPath().path == stage.path
else { exit(3) }
func check(_ path: String, _ digest: String) -> Bool {
  guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else { return false }
  for flags in [["--verify", "--strict", "--deep"], ["-d", "--verbose=4"]] {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    p.arguments = flags + [path]
    p.standardError = pipe
    p.standardOutput = pipe
    do { try p.run() } catch { return false }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    if p.terminationStatus != 0 { return false }
    if flags[0] == "-d"
      && !output.components(separatedBy: "\n").contains("CandidateCDHashFull sha256=" + digest)
    {
      return false
    }
  }
  return true
}
func launch() -> Bool {
  let app = URL(fileURLWithPath: target)
  var done = false
  var handle: NSRunningApplication?
  NSWorkspace.shared.openApplication(at: app, configuration: .init()) { instance, _ in
    handle = instance
    done = true
  }
  let end = Date().addingTimeInterval(20)
  while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
  if !done { return true }  // Indeterminate launch. Never swap beneath a running app.
  guard let handle else { return false }
  RunLoop.main.run(until: Date().addingTimeInterval(6))
  return !handle.isTerminated
}
try FileHandle.standardOutput.write(contentsOf: Data([1]))
for _ in 0..<300 where !parent.isTerminated {
  RunLoop.main.run(until: Date().addingTimeInterval(0.1))
}
guard parent.isTerminated, check(target, args[4]) else { exit(4) }
guard check(stage.path, args[3]), renamex_np(target, stage.path, UInt32(RENAME_SWAP)) == 0 else {
  _ = launch()
  exit(5)
}
if !check(target, args[3]) || !launch() {
  guard check(stage.path, args[4]), renamex_np(target, stage.path, UInt32(RENAME_SWAP)) == 0 else {
    exit(6)
  }
  _ = launch()
}
