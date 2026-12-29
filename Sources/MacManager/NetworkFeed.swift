import Foundation
import os

// One bounded snapshot per refresh. Keeping nettop attached to every socket
// between refreshes can consume a full core on Macs with many simulators.
struct NetworkRequest {
  let started = ContinuousClock.now
  private let process = Process()
  private let completed = DispatchGroup()
  private let result = OSAllocatedUnfairLock<[Int32: Traffic]?>(initialState: nil)
  init?() {
    process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
    process.arguments = ["-n", "-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]
    process.environment = ["LC_ALL": "C"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    // The actor may resume on a different thread. Do not depend on the
    // launch thread's run loop for waitUntilExit, or wait on a full pipe.
    completed.enter()
    process.terminationHandler = { [completed] _ in completed.leave() }
    do { try process.run() } catch {
      process.terminationHandler = nil
      completed.leave()
      return nil
    }
    DispatchQueue.global(qos: .utility).async(group: completed) { [result] in
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      let counters = parseNetwork(String(decoding: data, as: UTF8.self))
      result.withLock { $0 = counters }
    }
  }
  func cancel() {
    if process.isRunning { process.terminate() }
  }
  func finish() -> [Int32: Traffic]? {
    guard completed.wait(timeout: .now() + .milliseconds(150)) == .success else {
      cancel()
      return nil
    }
    guard process.terminationStatus == 0 else { return nil }
    return result.withLock { $0 }
  }
}

struct NetworkFeed {
  private var previous: [Int32: Traffic]?
  mutating func rates(_ counters: [Int32: Traffic]?, seconds: Double) -> [Int32: Traffic]? {
    defer { previous = counters }
    guard let previous, let counters, seconds > 0, seconds <= 5 else { return nil }
    var result = [Int32: Traffic](minimumCapacity: counters.count)
    for (pid, current) in counters {
      if let old = previous[pid] { result[pid] = current.rate(from: old, seconds: seconds) }
    }
    return result
  }
}
