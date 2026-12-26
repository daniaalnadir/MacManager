import Foundation

// Ask ps only for accounting fields. Arguments are requested separately for launchd_sim.
struct ProcessList {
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
  func finish() -> String {
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    // EOF completes the snapshot. Foundation reaps the child asynchronously.
    return String(decoding: data, as: UTF8.self)
  }
}

struct SystemCounters {
  private var previous = [Identity: Double]()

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
    var next = [Identity: Double]()
    for line in output.split(separator: "\n") {
      let fields = line.split(maxSplits: 10, whereSeparator: { $0 == " " || $0 == "\t" })
      guard fields.count == 11, let uid = UInt32(fields[0]), uid < 500,
        let pid = Int32(fields[1]), sample.rows[pid] == nil,
        let parent = Int32(fields[2]), let time = Self.duration(fields[3])
      else { continue }
      // A stable start timestamp distinguishes reused PIDs. These rows are read-only.
      let id = Identity(pid: pid, start: UInt64(bitPattern: Int64(fields[4...8].hashValue)))
      next[id] = time
      let name = fields[10].trimmingCharacters(in: .whitespaces)
      var row = Row(
        id: id, parent: parent, name: name, cpu: 0, memory: 0, disk: Traffic(), network: Traffic(),
        system: true, limited: true, resident: Double(fields[9]).map { $0 * 1024 })
      if let old = previous[id], time >= old, interval > 0 {
        row.cpu = min(100, 100 * (time - old) / interval / Double(cores))
        row.gpu = gpu[pid]
      }
      sample.rows[pid] = row
    }
    previous = next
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
