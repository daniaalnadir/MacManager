import Foundation
import IOKit
import Stats

let cores = ProcessInfo.processInfo.activeProcessorCount
let ram = Double(ProcessInfo.processInfo.physicalMemory)

struct Identity: Hashable, Sendable {
  let pid: Int32
  let start: UInt64
}

struct Traffic: Sendable {
  var incoming = 0.0
  var outgoing = 0.0
  var total: Double { incoming + outgoing }
  static func + (a: Self, b: Self) -> Self {
    Self(incoming: a.incoming + b.incoming, outgoing: a.outgoing + b.outgoing)
  }
  func rate(from old: Self, seconds: Double) -> Self {
    Self(
      incoming: max(0, incoming - old.incoming) / seconds,
      outgoing: max(0, outgoing - old.outgoing) / seconds)
  }
}

struct Row: Identifiable, Sendable {
  let id: Identity
  let parent: Int32
  var name: String
  var cpu: Double
  var memory: Double
  var disk: Traffic
  var network: Traffic
  var gpu: Double?
  var coreWork: CoreWork?
  var count = 1
  var system = false
  var limited = false
  var resident: Double?
}

struct Sample: Sendable {
  var pressure: Pressure = .unknown
  var rows = [Int32: Row]()
  var devices = [Int32: SimulatorDevice]()
  var coreLoads: [Double?] = []
  var cpu: Double?
  var wired = 0.0
  var compressed = 0.0
  var swap: Double?
  var memory = 0.0
  var gpu: Double?
  var disk = Traffic()
  var network: Traffic?
}

func share(ticks: UInt64, elapsed: UInt64, processors: Int) -> Double {
  guard elapsed > 0, processors > 0 else { return 0 }
  return min(100, Double(ticks) / Double(elapsed) * 100 / Double(processors))
}

func gpuLoad() -> Double? {
  var iterator: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
      == KERN_SUCCESS
  else { return nil }
  defer { IOObjectRelease(iterator) }
  while case let service = IOIteratorNext(iterator), service != 0 {
    defer { IOObjectRelease(service) }
    if let stats = IORegistryEntryCreateCFProperty(
      service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
      as? [String: Any],
      let load = stats["Device Utilization %"] as? NSNumber
    {
      return min(100, max(0, load.doubleValue))
    }
  }
  return nil
}

func parseNetwork(_ csv: String) -> [Int32: Traffic]? {
  guard csv.contains("bytes_in,bytes_out") else { return nil }
  var result = [Int32: Traffic]()
  for line in csv.split(whereSeparator: \.isNewline) {
    let columns = line.split(separator: ",")
    guard columns.count >= 3,
      let pid = columns[columns.count - 3].split(separator: ".").last.flatMap({ Int32($0) }),
      let received = Double(columns[columns.count - 2]), let sent = Double(columns.last!)
    else { continue }
    result[pid] = Traffic(incoming: received, outgoing: sent)
  }
  return result
}

// Start the independent nettop subprocess before collecting local counters. Read
// its complete output after libproc and ps, without suspending the sampler actor
// midway through a frame or keeping a stale stream alive while paused.
private struct NetworkRequest {
  private let process = Process()
  private let pipe = Pipe()

  init?() {
    process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
    process.arguments = ["-n", "-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
  }

  func finish() -> [Int32: Traffic]? {
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0
      ? parseNetwork(String(decoding: data, as: UTF8.self)) : nil
  }
}

actor Sampler {
  private var catalog = SimulatorCatalog()
  private var systemCounters = SystemCounters()
  private var lastClients = [UInt64: GPUClient]()
  private var lastCores = [CoreTicks]()
  private var lastTime: UInt64 = 0
  private var previous = [Identity: (UInt64, UInt64, Traffic)]()
  private var lastSystem = SystemUsage()
  private var lastNet: [Int32: Traffic]?
  private var missing = [Int32](repeating: 0, count: 4096)
  private var buffer = [Usage](repeating: Usage(), count: 4096)

  // Group large process trees on the sampler actor, off the SwiftUI main actor.
  func groupedSample(names: [Int32: String]) -> (Sample, ActivityGroups) {
    let next = sample()
    return (next, ActivityGroups(next, names: names))
  }

  func sample() -> Sample {
    let network = NetworkRequest()
    let now = mach_absolute_time()
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let elapsed = now - lastTime
    let seconds = Double(elapsed) * Double(scale.numer) / Double(scale.denom) / 1e9
    let clients = gpuClients()
    let shares = gpuShares(clients, previous: lastClients, seconds: seconds)
    lastClients = clients
    let sys = systemUsage()
    let busy = Double(sys.busy &- lastSystem.busy)
    let total = busy + Double(sys.idle &- lastSystem.idle)
    var frame = Sample(
      pressure: Pressure.read(),
      cpu: lastTime > 0 && total > 0 ? busy * 100 / total : nil,
      wired: Double(sys.wired), compressed: Double(sys.compressed),
      swap: sys.swap == .max ? nil : Double(sys.swap),
      memory: Double(sys.used), gpu: gpuLoad())
    var current = [CoreTicks](repeating: CoreTicks(), count: ProcessInfo.processInfo.processorCount)
    let capacity = Int32(current.count)
    let n = readCoreTicks(&current, capacity)
    current = Array(current.prefix(Int(n)))
    frame.coreLoads = loads(current, previous: lastCores)
    lastCores = current

    var missingCount: Int32 = 0
    var count = processes(&buffer, Int32(buffer.count), &missing, &missingCount)
    while Int(count + missingCount) >= buffer.count && buffer.count < 131072 {
      buffer = [Usage](repeating: Usage(), count: buffer.count * 2)
      missing = [Int32](repeating: 0, count: buffer.count)
      count = processes(&buffer, Int32(buffer.count), &missing, &missingCount)
    }
    frame.rows.reserveCapacity(Int(count + missingCount))
    var next = [Identity: (UInt64, UInt64, Traffic)]()
    next.reserveCapacity(Int(count))
    systemCounters.supplement(
      &frame, interval: seconds, gpu: shares, missing: missing.prefix(Int(missingCount)))
    let net = network?.finish()
    if net != nil && lastNet != nil { frame.network = Traffic() }
    for var u in buffer.prefix(Int(count)) {
      let id = Identity(pid: u.pid, start: u.start)
      let name = withUnsafeBytes(of: &u.name) {
        String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
      }
      let disk = Traffic(incoming: Double(u.read), outgoing: Double(u.written))
      next[id] = (u.cpu, u.performance, disk)
      var row = Row(
        id: id, parent: u.parent, name: name, cpu: 0, memory: Double(u.memory), disk: Traffic(),
        network: Traffic(), system: u.system != 0, resident: Double(u.resident))
      if let (ticks, oldPerformance, oldDisk) = previous[id] {
        row.gpu = shares[u.pid]
        if u.cpu >= ticks {
          row.cpu = share(ticks: u.cpu - ticks, elapsed: elapsed, processors: cores)
          row.coreWork = CoreWork(
            total: u.cpu - ticks, performance: u.performance, previous: oldPerformance,
            elapsed: elapsed)
        }
        row.disk = disk.rate(from: oldDisk, seconds: seconds)
        if let current = net?[u.pid], let old = lastNet?[u.pid] {
          row.network = current.rate(from: old, seconds: seconds)
        }
      }
      frame.disk = frame.disk + row.disk
      if let sum = frame.network { frame.network = sum + row.network }
      frame.rows[u.pid] = row
    }
    frame.devices = catalog.devices(in: frame.rows)
    lastTime = now
    previous = next
    lastNet = net
    lastSystem = sys
    return frame
  }
}
