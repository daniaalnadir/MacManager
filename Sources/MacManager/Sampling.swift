import Foundation
import Stats

let cores = ProcessInfo.processInfo.activeProcessorCount
let ram = Double(ProcessInfo.processInfo.physicalMemory)

struct Identity: Hashable, Sendable {
  let pid: Int32
  let start: UInt64
}

struct Traffic: Equatable, Sendable {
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

struct Row: Equatable, Identifiable, Sendable {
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

func decimal(_ digits: Slice<UnsafeBufferPointer<UInt8>>) -> UInt64? {
  guard !digits.isEmpty else { return nil }
  var value: UInt64 = 0
  for c in digits {
    guard (48...57).contains(c) else { return nil }
    let (scaled, overflow) = value.multipliedReportingOverflow(by: 10)
    let (next, carry) = scaled.addingReportingOverflow(UInt64(c - 48))
    guard !overflow && !carry else { return nil }
    value = next
  }
  return value
}

func parseNetwork(_ csv: String) -> [Int32: Traffic]? {
  // nettop -x yields integer byte counters. Read the last three fields from
  // the right because process names may contain commas, dots or non-ASCII text.
  var csv = csv
  return csv.withUTF8 { data in
    var result = [Int32: Traffic]()
    var start = 0
    var foundHeader = false
    let header = ",bytes_in,bytes_out".utf8
    while start < data.count {
      var end = start
      while end < data.count && data[end] != 10 { end += 1 }
      let next = end + 1
      defer { start = next }
      if end > start && data[end - 1] == 13 { end -= 1 }
      guard end > start else { continue }
      if data[start..<end].starts(with: header) {
        foundHeader = true
        continue
      }
      if data[end - 1] == 44 { end -= 1 }
      var sent = end
      while sent > start && data[sent - 1] != 44 { sent -= 1 }
      guard sent > start else { continue }
      var received = sent - 1
      while received > start && data[received - 1] != 44 { received -= 1 }
      guard received > start else { continue }
      var pidStart = received - 1
      while pidStart > start && data[pidStart - 1] != 46 { pidStart -= 1 }
      guard let number = decimal(data[pidStart..<(received - 1)]), let pid = Int32(exactly: number),
        let incoming = decimal(data[received..<(sent - 1)]),
        let outgoing = decimal(data[sent..<end])
      else { continue }
      result[pid] = Traffic(incoming: Double(incoming), outgoing: Double(outgoing))
    }
    return foundHeader ? result : nil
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
  private var network = NetworkFeed()
  private var pendingNetwork: NetworkRequest?
  private var lastNetwork: ContinuousClock.Instant?
  private var lastProtected: ContinuousClock.Instant?

  private func interval(_ start: ContinuousClock.Instant, since previous: ContinuousClock.Instant?)
    -> Double
  {
    guard let duration = previous?.duration(to: start).components else { return 0 }
    return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
  }

  // Start one bounded nettop process near the end of the idle interval.
  // A forced refresh can consume it early. Never reuse a pre-sleep reading.
  func prepareSnapshot() {
    systemCounters.prepare()
    if pendingNetwork == nil { pendingNetwork = NetworkRequest() }
  }

  func stopNetwork() {
    systemCounters.cancel()
    lastProtected = nil
    pendingNetwork?.cancel()
    pendingNetwork = nil
    lastNetwork = nil
    network = NetworkFeed()
  }

  private func networkRequest() -> NetworkRequest? {
    defer { pendingNetwork = nil }
    if let pendingNetwork {
      if pendingNetwork.started.duration(to: .now) < .milliseconds(200) { return pendingNetwork }
      pendingNetwork.cancel()
    }
    return NetworkRequest()
  }
  private var missing = [Int32](repeating: 0, count: 4096)
  private var buffer = [Usage](repeating: Usage(), count: 4096)

  // Group large process trees on the sampler actor, off the SwiftUI main actor.
  func groupedSample(names: [Int32: String]) -> (Sample, ActivityGroups) {
    let next = sample()
    return (next, ActivityGroups(next, names: names))
  }

  func sample() -> Sample {
    let request = networkRequest()
    let gpu = GPURequest(previous: lastClients)
    let now = mach_absolute_time()
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let elapsed = now - lastTime
    let seconds = Double(elapsed) * Double(scale.numer) / Double(scale.denom) / 1e9
    var missingCount: Int32 = 0
    var count = processes(&buffer, Int32(buffer.count), &missing, &missingCount)
    while Int(count + missingCount) >= buffer.count && buffer.count < 131072 {
      buffer = [Usage](repeating: Usage(), count: buffer.count * 2)
      missing = [Int32](repeating: 0, count: buffer.count)
      count = processes(&buffer, Int32(buffer.count), &missing, &missingCount)
    }
    // Collect protected process counters while reading the GPU and building rows.
    let protectedTasks = systemCounters.take(missing.prefix(Int(missingCount)))
    let snapshot = gpu.finish()
    let clients = snapshot.clients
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
      memory: Double(sys.used), gpu: snapshot.load)
    var current = [CoreTicks](repeating: CoreTicks(), count: ProcessInfo.processInfo.processorCount)
    let capacity = Int32(current.count)
    let n = readCoreTicks(&current, capacity)
    current = Array(current.prefix(Int(n)))
    frame.coreLoads = loads(current, previous: lastCores)
    lastCores = current

    frame.rows.reserveCapacity(Int(count + missingCount))
    var next = [Identity: (UInt64, UInt64, Traffic)]()
    next.reserveCapacity(Int(count))
    // Rate denominators use the network snapshot's own start time.
    let networkTime = request?.started ?? .now
    let networkSeconds = interval(networkTime, since: lastNetwork)
    lastNetwork = networkTime
    let net = network.rates(request?.finish(), seconds: networkSeconds)
    if net != nil { frame.network = Traffic() }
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
        if let rate = net?[u.pid] {
          row.network = rate
        }
      }
      frame.disk = frame.disk + row.disk
      if let sum = frame.network { frame.network = sum + row.network }
      frame.rows[u.pid] = row
    }
    let protectedTime = protectedTasks?.started ?? .now
    systemCounters.supplement(
      &frame, interval: interval(protectedTime, since: lastProtected), gpu: shares,
      request: protectedTasks)
    lastProtected = protectedTime
    frame.devices = catalog.devices(in: frame.rows)
    lastTime = now
    previous = next
    lastSystem = sys
    return frame
  }
}
