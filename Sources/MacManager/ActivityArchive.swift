import Foundation

enum TimeRange: Int, CaseIterable, Identifiable {
  case minutes = 300
  case hour = 3600
  case day = 86400
  var id: Self { self }
  var label: String {
    switch self {
    case .minutes: "5 minutes"
    case .hour: "1 hour"
    case .day: "24 hours"
    }
  }
  var step: Double { Double(rawValue) / 120 }
}

enum HistoryKey: Hashable {
  case mac
  case group(ActivityGroup)
  case app(Identity)
  case process(Identity)
  case simulator(Identity)
}
struct HistoryTarget: Hashable {
  let key: HistoryKey
  let title: String
  static let mac = HistoryTarget(key: .mac, title: "Whole Mac")
  static func row(_ row: Row, grouped: Bool) -> Self {
    Self(key: grouped ? .app(row.id) : .process(row.id), title: "\(row.name) · \(row.id.pid)")
  }
  static func device(_ device: DeviceActivity) -> Self {
    Self(key: .simulator(device.id), title: device.device.label)
  }
}

// Keep numeric samples only. Sharing immutable snapshots across tiers avoids storing
// process names, NSImages and the full process tree for every point in a day.
struct Reading {
  let cpu, memory, disk, network, gpu: Float
  init(_ s: Sample) {
    cpu = Float(s.cpu ?? .nan)
    memory = Float(s.memory)
    disk = Float(Metric.disk.value(s) ?? .nan)
    network = Float(s.network?.total ?? .nan)
    gpu = Float(s.gpu ?? .nan)
  }
  init(_ row: Row, sample: Sample) {
    cpu = sample.cpu == nil ? .nan : Float(row.cpu)
    memory = Float(row.resident ?? .nan)
    disk = row.limited || sample.cpu == nil ? .nan : Float(row.disk.total)
    network = row.limited || sample.network == nil ? .nan : Float(row.network.total)
    gpu = Float(row.gpu ?? .nan)
  }
  func value(_ metric: Metric) -> Double? {
    let raw: Float =
      switch metric {
      case .cpu: cpu
      case .memory: memory
      case .gpu: gpu
      case .disk: disk
      case .network: network
      }
    return raw.isFinite ? Double(raw) : nil
  }
}

struct HistoryPoint: Identifiable {
  let date: Date
  let value: Double
  let segment: Int
  var id: Date { date }
}

struct ActivityArchive {
  private struct Snapshot {
    let date: Date
    let segment: Int
    let special: [HistoryKey: Reading]
    // For the live point, share the sampler's copy-on-write rows until a tier needs
    // a compact snapshot. No full process trees are kept in the history tiers.
    enum Tasks {
      case live(Sample)
      case recorded([Identity: Reading])
    }
    let tasks: Tasks
    func reading(_ key: HistoryKey) -> Reading? {
      if case .process(let id) = key {
        switch tasks {
        case .recorded(let readings): return readings[id]
        case .live(let sample):
          guard let row = sample.rows[id.pid], row.id == id else { return nil }
          return Reading(row, sample: sample)
        }
      }
      return special[key]
    }
  }
  private var storage = [TimeRange: [Snapshot]]()
  private var segment = 0
  private var latest: Snapshot?
  mutating func interrupt() { segment += 1 }
  mutating func record(_ sample: Sample, groups: ActivityGroups, at date: Date) {
    if let last = latest, date <= last.date { self = Self() }
    var values: [HistoryKey: Reading] = [.mac: Reading(sample)]
    for (group, row) in groups.totals { values[.group(group)] = Reading(row, sample: sample) }
    for row in groups.members[.apps] ?? [] { values[.app(row.id)] = Reading(row, sample: sample) }
    for device in groups.devices {
      values[.simulator(device.id)] = Reading(device.total, sample: sample)
    }
    let due = TimeRange.allCases.filter { range in
      let cutoff = date.addingTimeInterval(-Double(range.rawValue))
      if let first = storage[range]?.first, first.date < cutoff {
        storage[range]?.removeAll { $0.date < cutoff }
      }
      guard let last = storage[range]?.last else { return true }
      return date.timeIntervalSince(last.date) >= range.step
    }
    if due.isEmpty {
      latest = Snapshot(date: date, segment: segment, special: values, tasks: .live(sample))
      return
    }
    var tasks = [Identity: Reading](minimumCapacity: sample.rows.count)
    for row in sample.rows.values { tasks[row.id] = Reading(row, sample: sample) }
    let point = Snapshot(date: date, segment: segment, special: values, tasks: .recorded(tasks))
    latest = point
    for range in due { storage[range, default: []].append(point) }
  }
  func series(_ key: HistoryKey, metric: Metric, range: TimeRange) -> [HistoryPoint] {
    guard let latest else { return [] }
    // Fill the recent end of long ranges with higher-resolution readings.
    var tiers = [ArraySlice<Snapshot>]()
    var cutoff = Date.distantFuture
    var capacity = 1
    for tier in TimeRange.allCases where tier.rawValue <= range.rawValue {
      guard let samples = storage[tier], let first = samples.first, first.date < cutoff else {
        continue
      }
      let prefix = samples.prefix { $0.date < cutoff }
      tiers.append(prefix)
      capacity += prefix.count
      cutoff = first.date
    }
    var points = [HistoryPoint]()
    points.reserveCapacity(capacity)
    var section = 0
    var previous: Int?
    func append(_ sample: Snapshot) {
      guard let value = sample.reading(key)?.value(metric) else {
        previous = nil
        return
      }
      if sample.segment != previous { section += 1 }
      previous = sample.segment
      points.append(HistoryPoint(date: sample.date, value: value, segment: section))
    }
    for tier in tiers.reversed() {
      for sample in tier { append(sample) }
    }
    if tiers.first?.last?.date != latest.date { append(latest) }
    return points
  }
}

extension Array where Element == HistoryPoint {
  // Samples are chronological, even when a pause leaves a gap.
  func nearest(to date: Date) -> HistoryPoint? {
    var low = 0
    var high = count
    while low < high {
      let mid = (low + high) / 2
      if self[mid].date < date { low = mid + 1 } else { high = mid }
    }
    if low == 0 { return first }
    if low == count { return last }
    let before = self[low - 1]
    let after = self[low]
    return date.timeIntervalSince(before.date) <= after.date.timeIntervalSince(date)
      ? before : after
  }
}

extension Array where Element == HistoryPoint {
  // Integrate the plotted line within each continuous segment. Never interpolate
  // across a pause or missing counter, or weight dense recent points more heavily.
  var timeAverage: Double? {
    var area = 0.0
    var duration = 0.0
    for (a, b) in zip(self, dropFirst()) where a.segment == b.segment {
      let seconds = b.date.timeIntervalSince(a.date)
      guard seconds > 0 else { continue }
      area += (a.value + b.value) * 0.5 * seconds
      duration += seconds
    }
    return duration > 0 ? area / duration : nil
  }

  func adjacent(to date: Date?, direction: Int) -> HistoryPoint? {
    guard let last else { return nil }
    guard let date else { return direction < 0 ? dropLast().last ?? last : last }
    if direction < 0 { return self.last { $0.date < date } ?? first }
    return first { $0.date > date } ?? last
  }
}
