import Foundation
import Stats

enum TaskPolicy {
  static let critical: Set<String> = [
    "kernel_task", "launchd", "launchd_sim", "WindowServer", "loginwindow", "Finder", "Dock",
    "SystemUIServer",
    "ControlCenter", "SecurityAgent", "securityd", "trustd", "tccd", "runningboardd", "coreaudiod",
    "backboardd",
    "SpringBoard", "SimMetalHost", "SimRenderServer", "CoreSimulatorService",
    "com.apple.CoreSimulator.CoreSimulatorService",
  ]

  static func protectedPath(_ path: String) -> Bool {
    guard path.hasPrefix("/"), !critical.contains(String(path.split(separator: "/").last ?? ""))
    else { return true }
    if path.hasPrefix("/System/Applications/") { return false }
    return [
      "/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/",
      "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/",
    ].contains(where: path.hasPrefix)
      || path.contains(".simruntime/Contents/Resources/RuntimeRoot/")
  }

  static func reason(_ row: Row) -> String? {
    if row.limited || row.system || row.id.pid <= 1 { return "Protected system process" }
    if row.id.pid == getpid() { return "Quit MacManager from its app menu" }
    if critical.contains(row.name) { return "Protected service" }
    var path = [CChar](repeating: 0, count: 4096)
    guard ownedExecutable(row.id.pid, &path, Int32(path.count)) > 0 else {
      return "Process ownership or path unavailable"
    }
    let executable = path.withUnsafeBytes {
      String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
    if protectedPath(executable) { return "Protected system or simulator service" }
    guard matchesProcess(row.id.pid, row.id.start) != 0 else {
      return "Process has changed or exited"
    }
    return nil
  }
}

struct ShutdownTarget: Sendable {
  let root: Row
  let device: SimulatorDevice

  var arguments: [String]? {
    guard UUID(uuidString: device.udid) != nil, root.name == "launchd_sim", !root.system,
      !root.limited, root.id.pid > 1
    else { return nil }
    return ["simctl", "shutdown", device.udid]
  }

  func verifiedArguments() -> [String]? {
    guard let arguments, matchesProcess(root.id.pid, root.id.start) != 0 else { return nil }
    var catalog = SimulatorCatalog()
    guard let live = catalog.devices(in: [root.id.pid: root])[root.id.pid],
      live.udid == device.udid, matchesProcess(root.id.pid, root.id.start) != 0
    else { return nil }
    return arguments
  }

  func shutdown() async -> String? {
    await Task.detached(priority: .userInitiated) {
      guard let args = verifiedArguments() else {
        return "This simulator has stopped or changed. Refresh the list and try again."
      }
      let tool = Process()
      let pipe = Pipe()
      tool.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
      tool.arguments = args
      tool.standardError = pipe
      tool.standardOutput = FileHandle.nullDevice
      do { try tool.run() } catch { return error.localizedDescription }
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      tool.waitUntilExit()
      if tool.terminationStatus == 0 { return nil }
      let message = String(decoding: data, as: UTF8.self).trimmingCharacters(
        in: .whitespacesAndNewlines)
      return message.isEmpty ? "Xcode couldn’t shut down this simulator." : message
    }.value
  }
}
