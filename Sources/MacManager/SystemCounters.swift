import Foundation

// Ask ps only for accounting fields. Arguments are requested separately for launchd_sim.
struct ProcessList {
  let started = ContinuousClock.now
  private let process = Process()
  private let pipe = Pipe()
  init?(_ args: [String]) {
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.environment = ["LC_ALL": "C"]
    process.arguments = args
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
  }
  func cancel() {
    if process.isRunning { process.terminate() }
    try? pipe.fileHandleForReading.close()
  }

  func finish() -> String {
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    // EOF completes the snapshot. Foundation reaps the child asynchronously.
    return String(decoding: data, as: UTF8.self)
  }
}

struct SystemCounters {
  private var previous = [Identity: Double]()
  private var lastPIDs = [Int32]()
  private var pending: ProcessList?

  mutating func prepare() {
    if stable && pending == nil { pending = Self.request(lastPIDs[...]) }
  }

  mutating func cancel() {
    pending?.cancel()
    pending = nil
  }

  // Never insert a protected process that has exited or become readable.
  // Avoid speculative queries during churn until two samples agree again.
  private var stable = false
  mutating func take(_ missing: ArraySlice<Int32>) -> ProcessList? {
    stable = lastPIDs.elementsEqual(missing)
    if !stable { lastPIDs = Array(missing) }
    if let pending, stable, pending.started.duration(to: .now) < .milliseconds(200) {
      self.pending = nil
      return pending
    }
    cancel()
    return Self.request(missing)
  }

  static func duration(_ text: Substring) -> Double? {
    let parts = text.split(separator: ":")
    guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else {
      return nil
    }
    return minutes * 60 + seconds
  }

  static func request(_ missing: ArraySlice<Int32>) -> ProcessList? {
    guard !missing.isEmpty else { return nil }
    // Only query tasks unavailable through libproc. Fall back to the full list if
    // a large PID list could exceed the command-line length limit.
    let filter =
      missing.count < 4096 ? ["-p", missing.map(String.init).joined(separator: ",")] : ["-A"]
    return ProcessList(filter + ["-o", "uid=,pid=,ppid=,time=,lstart=,rss=,ucomm="])
  }
  mutating func supplement(
    _ sample: inout Sample, interval: Double, gpu: [Int32: Double], request: ProcessList?
  ) {
    guard let output = request?.finish() else {
      previous.removeAll()
      return
    }
    supplement(&sample, interval: interval, gpu: gpu, output: output)
  }

  mutating func supplement(
    _ sample: inout Sample, interval: Double, gpu: [Int32: Double], output: String
  ) {
    var next = [Identity: Double](minimumCapacity: previous.count)
    var output = output
    output.withUTF8 { bytes in
      var start = 0
      while start < bytes.count {
        var end = start
        while end < bytes.count && bytes[end] != 10 { end += 1 }
        var line = CounterLine(bytes: bytes[start..<end])
        start = end + 1
        guard let uid = line.number(), uid < 500,
          let pid = line.number(), pid > 0, sample.rows[pid] == nil,
          let parent = line.number(), let time = line.time(),
          let stamp = line.startStamp()
        else { continue }
        let resident = decimal(line.field()).map { Double($0) * 1024 }
        guard let name = line.name() else { continue }
        let id = Identity(pid: pid, start: stamp)
        next[id] = time
        var row = Row(
          id: id, parent: parent, name: name, cpu: 0, memory: 0, disk: Traffic(),
          network: Traffic(),
          system: true, limited: true, resident: resident)
        if let old = previous[id], time >= old, interval > 0 {
          row.cpu = min(100, 100 * (time - old) / interval / Double(cores))
          row.gpu = gpu[pid]
        }
        sample.rows[pid] = row
      }
    }
    previous = next
  }
}

// ps uses the C locale. Scan the fixed numeric prefix in place and decode
// only the name, which can contain whitespace and non-ASCII characters.
private struct CounterLine {
  var bytes: Slice<UnsafeBufferPointer<UInt8>>

  mutating func skipSpace() {
    while let byte = bytes.first, byte == 32 || byte == 9 { bytes.removeFirst() }
  }

  mutating func field() -> Slice<UnsafeBufferPointer<UInt8>> {
    skipSpace()
    let start = bytes.startIndex
    while let byte = bytes.first, byte != 32 && byte != 9 { bytes.removeFirst() }
    return bytes.base[start..<bytes.startIndex]
  }

  mutating func number() -> Int32? {
    guard let n = decimal(field()) else { return nil }
    return Int32(exactly: n)
  }

  mutating func time() -> Double? {
    let token = field()
    guard let colon = token.firstIndex(of: 58), let minutes = decimal(token[..<colon]) else {
      return nil
    }
    let seconds = token[(colon + 1)...]
    // ps normally prints hundredths. Keep the general parser for other formats.
    if seconds.count == 5, seconds[seconds.startIndex + 2] == 46,
      let whole = decimal(seconds.prefix(2)), let fraction = decimal(seconds.suffix(2))
    {
      return Double(minutes) * 60 + Double(whole * 100 + fraction) / 100
    }
    return SystemCounters.duration(String(decoding: token, as: UTF8.self)[...])
  }

  mutating func startStamp() -> UInt64? {
    // Hash the same five lstart fields on every sample, independent of padding.
    var hash = Hasher()
    for _ in 0..<5 {
      let part = field()
      guard !part.isEmpty else { return nil }
      hash.combine(part.count)
      hash.combine(bytes: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: part)))
    }
    return UInt64(bitPattern: Int64(hash.finalize()))
  }

  mutating func name() -> String? {
    skipSpace()
    while let byte = bytes.last, byte == 32 || byte == 9 || byte == 13 { bytes.removeLast() }
    return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
  }
}

struct SimulatorDevice: Sendable {
  let name: String
  let udid: String
  var label: String { udid.isEmpty ? name : name + " · " + udid.prefix(6) }
}

struct SimulatorCatalog {
  private var cached = [Identity: SimulatorDevice]()
  private var refresh = 0

  mutating func devices(in rows: [Int32: Row]) -> [Int32: SimulatorDevice] {
    let roots = rows.values.filter { $0.name == "launchd_sim" }
    let ids = Set(roots.map(\.id))
    cached = cached.filter { ids.contains($0.key) }
    let missing = roots.filter { cached[$0.id] == nil || refresh == 0 }
    refresh = (refresh + 1) % 30
    if !missing.isEmpty {
      let pids = missing.map { String($0.id.pid) }.joined(separator: ",")
      let listing = ProcessList(["-ww", "-p", pids, "-o", "pid=,command="])?.finish() ?? ""
      for line in listing.split(separator: "\n") {
        let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " })
        guard parts.count == 2, let pid = Int32(parts[0]), let root = rows[pid],
          ids.contains(root.id),
          let folder = Self.folder(String(parts[1])),
          let data = try? Data(contentsOf: folder.appendingPathComponent("device.plist")),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any],
          let name = plist["name"] as? String, let udid = plist["UDID"] as? String,
          udid == folder.lastPathComponent
        else { continue }
        cached[root.id] = SimulatorDevice(name: name, udid: udid)
      }
    }
    var devices = [Int32: SimulatorDevice]()
    for root in roots {
      devices[root.id.pid] =
        cached[root.id] ?? SimulatorDevice(name: "Simulator · PID \(root.id.pid)", udid: "")
    }
    return devices
  }

  static func folder(_ command: String) -> URL? {
    let suffix = "/data/var/run/launchd_bootstrap.plist"
    guard command.hasPrefix("launchd_sim /"), command.hasSuffix(suffix) else { return nil }
    let folder = URL(
      fileURLWithPath: String(command.dropFirst("launchd_sim ".count).dropLast(suffix.count)))
    return UUID(uuidString: folder.lastPathComponent) == nil ? nil : folder
  }
}
