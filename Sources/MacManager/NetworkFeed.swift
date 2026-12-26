import Foundation
import os

struct NetworkReport: Sendable {
  let start: UInt64
  let end: UInt64
  let rates: [Int32: Traffic]
}

private let header = Data(",bytes_in,bytes_out,".utf8)

// nettop repeats the header before each report. Only publish a complete report,
// including when a pipe read splits a line or coalesces multiple reports.
struct NetworkDecoder {
  private var line = Data()
  private var report = Data()
  private var previous: (time: UInt64, counters: [Int32: Traffic])?
  private(set) var latest: NetworkReport?
  private(set) var lastHeader: UInt64?
  private static let scale: Double = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return Double(info.numer) / Double(info.denom) / 1e9
  }()
  static func seconds(_ start: UInt64, _ end: UInt64) -> Double {
    end > start ? Double(end - start) * scale : 0
  }
  mutating func receive(_ data: Data, at now: UInt64) {
    line.append(data)
    while let newline = line.firstIndex(of: 10) {
      let part = line[...newline]
      if part.starts(with: header) {
        if let start = lastHeader,
          let counters = parseNetwork(String(decoding: report, as: UTF8.self))
        {
          if let previous {
            let interval = Self.seconds(previous.time, start)
            if (0.5...3).contains(interval) {
              var rates = [Int32: Traffic]()
              for (pid, current) in counters {
                if let old = previous.counters[pid] {
                  rates[pid] = current.rate(from: old, seconds: interval)
                }
              }
              latest = NetworkReport(start: previous.time, end: start, rates: rates)
            } else {
              latest = nil
            }
          }
          previous = (start, counters)
        }
        report.removeAll(keepingCapacity: true)
        lastHeader = now
      }
      if lastHeader != nil { report.append(part) }
      line.removeSubrange(...newline)
    }
    if line.count + report.count > 4_194_304 { self = Self() }
  }
}

// The sampler owns the child. Only the pipe callback touches the decoder concurrently.
final class NetworkFeed {
  private let process = Process()
  private let pipe = Pipe()
  private let decoder = OSAllocatedUnfairLock(initialState: NetworkDecoder())
  private let launched = mach_absolute_time()

  init?() {
    process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
    process.arguments = ["-n", "-P", "-L", "0", "-s", "1", "-x", "-J", "bytes_in,bytes_out"]
    process.environment = ["STDBUF1": "L", "LC_ALL": "C"]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    pipe.fileHandleForReading.readabilityHandler = { [decoder] handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        return
      }
      let now = mach_absolute_time()
      decoder.withLock { $0.receive(chunk, at: now) }
    }
  }
  var healthy: Bool {
    process.isRunning
      && NetworkDecoder.seconds(
        decoder.withLock { $0.lastHeader } ?? launched, mach_absolute_time()) < 4
  }
  var report: NetworkReport? {
    guard let r = decoder.withLock({ $0.latest }),
      NetworkDecoder.seconds(r.end, mach_absolute_time()) < 3
    else { return nil }
    return r
  }
  deinit {
    pipe.fileHandleForReading.readabilityHandler = nil
    if process.isRunning { process.terminate() }
  }
}
