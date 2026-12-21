import Foundation
import Testing

@testable import MacManager

@Test func simulatorArguments() {
  var root = Row(
    id: Identity(pid: 42, start: 1), parent: 1, name: "launchd_sim", cpu: 0, memory: 0,
    disk: Traffic(), network: Traffic())
  let id = UUID().uuidString
  func target(_ udid: String) -> ShutdownTarget {
    ShutdownTarget(root: root, device: SimulatorDevice(name: "iPhone 17", udid: udid))
  }
  #expect(target(id).arguments == ["simctl", "shutdown", id])
  for invalid in ["all", "booted", "", "iPhone 17", "--help", "123456"] {
    #expect(target(invalid).arguments == nil)
  }
  #expect(target(id).verifiedArguments() == nil)
  root.name = "other"
  #expect(target(id).arguments == nil)
}

@Test func criticalTasks() {
  for path in [
    "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock", "/usr/libexec/trustd",
    "/sbin/launchd", "/tmp/launchd_sim",
    "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
    "/Library/Developer/CoreSimulator/Volumes/iOS/Example.simruntime/Contents/Resources/RuntimeRoot/usr/bin/test",
    "",
  ] {
    #expect(TaskPolicy.protectedPath(path))
  }
  #expect(!TaskPolicy.protectedPath("/Applications/Example.app/Contents/MacOS/Example"))
  #expect(!TaskPolicy.protectedPath("/Users/test/Library/Example/Service"))
}

@Test func livePreflight() async {
  let sample = await Sampler().sample()
  for (pid, device) in sample.devices where !device.udid.isEmpty {
    guard let root = sample.rows[pid] else { continue }
    #expect(TaskPolicy.reason(root) != nil)
    let target = ShutdownTarget(root: root, device: device)
    if let args = target.verifiedArguments() {
      #expect(args == ["simctl", "shutdown", device.udid])
    }
  }
  for row in sample.rows.values
  where row.id.pid == getpid() || row.system || row.name == "Dock" || row.name == "Finder" {
    #expect(TaskPolicy.reason(row) != nil)
  }
}
