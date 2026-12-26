import Foundation

// One bounded snapshot per refresh. Keeping nettop attached to every socket
// between refreshes can consume a full core on Macs with many simulators.
struct NetworkRequest {
  private let process = Process()
  private let pipe = Pipe()
  init?() {
    process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
    process.arguments = ["-n", "-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]
    process.environment = ["LC_ALL": "C"]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
  }
  func finish() -> [Int32: Traffic]? {
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return parseNetwork(String(decoding: data, as: UTF8.self))
  }
}

struct NetworkFeed {
  private var previous: [Int32: Traffic]?
  mutating func rates(_ counters: [Int32: Traffic]?, seconds: Double) -> [Int32: Traffic]? {
    defer { previous = counters }
    guard let previous, let counters, seconds > 0, seconds <= 5 else { return nil }
    var result = [Int32: Traffic]()
    for (pid, current) in counters {
      if let old = previous[pid] { result[pid] = current.rate(from: old, seconds: seconds) }
    }
    return result
  }
}
