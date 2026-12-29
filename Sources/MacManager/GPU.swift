import Foundation
import IOKit
import os

struct GPUClient: Sendable {
  let pid: Int32
  let nanoseconds: UInt64
}

// The GPU registry and libproc are independent. Keep the sampler actor
// non-reentrant while both collect counters for the same interval.
struct GPURequest {
  private let done = DispatchGroup()
  private let result = OSAllocatedUnfairLock(initialState: GPUSnapshot())
  init(previous: [UInt64: GPUClient]) {
    DispatchQueue.global(qos: .userInitiated).async(group: done) { [result] in
      let snapshot = gpuSnapshot(previous: previous)
      result.withLock { $0 = snapshot }
    }
  }
  func finish() -> GPUSnapshot {
    done.wait()
    return result.withLock { $0 }
  }
}

struct GPUSnapshot {
  var clients = [UInt64: GPUClient]()
  var load: Double?
}

func gpuSnapshot(previous: [UInt64: GPUClient] = [:]) -> GPUSnapshot {
  var result = GPUSnapshot()
  result.clients.reserveCapacity(previous.count)
  var services: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services)
      == KERN_SUCCESS
  else { return result }
  defer { IOObjectRelease(services) }
  while case let service = IOIteratorNext(services), service != 0 {
    defer { IOObjectRelease(service) }
    if result.load == nil,
      let stats = IORegistryEntryCreateCFProperty(
        service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        as? NSDictionary,
      let load = stats["Device Utilization %"] as? NSNumber
    {
      result.load = min(100, max(0, load.doubleValue))
    }
    var children: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS
    else { continue }
    defer { IOObjectRelease(children) }
    while case let client = IOIteratorNext(children), client != 0 {
      defer { IOObjectRelease(client) }
      var id: UInt64 = 0
      guard IORegistryEntryGetRegistryEntryID(client, &id) == KERN_SUCCESS else { continue }
      // Registry IDs identify a single driver client for its lifetime. Only
      // ownership is stable. Queue counters must be read on every sample.
      let pid: Int32
      if let known = previous[id] {
        pid = known.pid
      } else {
        guard IOObjectConformsTo(client, "AGXDeviceUserClient") != 0,
          let creator = IORegistryEntryCreateCFProperty(
            client, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            as? String, creator.hasPrefix("pid "),
          let owner = Int32(creator.dropFirst(4).prefix(while: \.isNumber))
        else { continue }
        pid = owner
      }
      guard
        let usage = IORegistryEntryCreateCFProperty(
          client, "AppUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
          as? [NSDictionary]
      else { continue }
      var total: UInt64?
      for queue in usage {
        if let value = queue["accumulatedGPUTime"] as? NSNumber {
          total = (total ?? 0) &+ value.uint64Value
        }
      }
      if let total { result.clients[id] = GPUClient(pid: pid, nanoseconds: total) }
    }
  }
  return result
}

// Compare stable driver clients, so opening or closing one doesn't reset the whole PID.
func gpuShares(_ clients: [UInt64: GPUClient], previous: [UInt64: GPUClient], seconds: Double)
  -> [Int32: Double]
{
  guard seconds > 0 else { return [:] }
  var times = [Int32: Double]()
  for (id, client) in clients {
    guard let old = previous[id], old.pid == client.pid, client.nanoseconds >= old.nanoseconds
    else { continue }
    times[client.pid, default: 0] += Double(client.nanoseconds - old.nanoseconds)
  }
  // Concurrent queues can account for more than one second per second.
  let capacity = max(seconds * 1e9, times.values.reduce(0, +))
  return times.mapValues { min(100, 100 * $0 / capacity) }
}
