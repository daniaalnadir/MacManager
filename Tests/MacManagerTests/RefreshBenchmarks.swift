import AppKit
import Foundation
import Testing

@testable import MacManager

// Run explicitly in release mode. Never fail CI on a machine-dependent timing.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MACMANAGER_BENCHMARK"] == "1"))
func refreshBenchmarks() async {
  let groups = CoreGroups([])
  let index = ProcessIndex()
  var s = Sample(cpu: 50)
  for i in Int32(1)...3000 {
    s.rows[i] = Row(
      id: Identity(pid: i, start: 1), parent: 1, name: "Worker \((i * 1777) % 3000)",
      cpu: Double(i % 31 == 0 ? 1 : 0), memory: 1234, disk: Traffic(), network: Traffic(),
      resident: Double((i * 7919) % 3000))
  }
  let grouped = ActivityGroups(s, names: [:])
  let open: Set<ActivityItem.Key> = [.group(.background)]
  let outline = OutlineIndex()
  let order = TableOrder(column: .cpu, descending: true, groups: groups)
  var checksum = 0
  func time(_ label: String, _ f: () -> Int) {
    var samples = [UInt64]()
    for _ in 0..<21 {
      let t = DispatchTime.now().uptimeNanoseconds
      checksum &+= f()
      samples.append(DispatchTime.now().uptimeNanoseconds - t)
    }
    print("BENCH", label, Double(samples.sorted()[10]) / 1e6, "ms")
  }
  time("expanded") { grouped.items(open: open, query: "", index: outline, order: order).count }
  time("filtered") {
    grouped.items(open: open, query: "ker 12", index: outline, order: order).count
  }
  time("all") {
    index.items(s.rows, query: "", column: .cpu, descending: true, groups: groups).count
  }
  time("new search") {
    var n = 0
    for q in ["w", "wo", "wor", "work", "worker", "worker 2"] {
      n += index.items(s.rows, query: q, column: .cpu, descending: true, groups: groups).count
    }
    return n
  }
  let base = Date(timeIntervalSince1970: 0)
  var archive = ActivityArchive()
  for i in 0...8640 {
    let f = Sample(cpu: Double(i % 100))
    archive.record(
      f, groups: ActivityGroups(f, names: [:]), at: base.addingTimeInterval(Double(i * 10)))
  }
  let points = archive.series(.mac, metric: .cpu, range: .day)
  time("history 1000 pointer positions") {
    var n = 0
    for i in 0..<1000 {
      let date = base.addingTimeInterval(Double(i) * 86.4)
      let nearest = points.nearest(to: date)
      n += Int(nearest?.value ?? 0)
    }
    return n
  }
  let csv =
    ",bytes_in,bytes_out,\n" + (0..<1000).map { "com.example.App.\($0),12345,67890,\n" }.joined()
  time("traffic 1000") { parseNetwork(csv)?.count ?? 0 }
  time("grouping") { ActivityGroups(s, names: [:]).members[.background]?.count ?? 0 }
  var times = [UInt64]()
  let sampler = Sampler()
  let desktop = await MainActor.run {
    let t = DispatchTime.now().uptimeNanoseconds
    var n = 0
    for _ in 0..<50 {
      let apps = Dictionary(
        NSWorkspace.shared.runningApplications.filter {
          $0.activationPolicy == .regular && $0.processIdentifier > 0
        }.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
      n += apps.compactMapValues { $0.localizedName }.count
    }
    return (n, Double(DispatchTime.now().uptimeNanoseconds - t) / 50e6)
  }
  print("BENCH desktop apps", desktop)
  var clients = gpuClients()
  time("GPU snapshot") {
    clients = gpuClients(previous: clients)
    return clients.count
  }

  _ = await sampler.sample()
  try? await Task.sleep(for: .milliseconds(2300))
  var size = 0
  for _ in 0..<31 {
    let t = DispatchTime.now().uptimeNanoseconds
    let result = await sampler.groupedSample(names: [:])
    size = result.0.rows.count
    if times.isEmpty { print("BENCH network available", result.0.network != nil) }
    checksum &+=
      index.items(result.0.rows, query: "", column: .cpu, descending: true, groups: groups).count
    times.append(DispatchTime.now().uptimeNanoseconds - t)
  }
  print("BENCH live sample, group, sort", size, "tasks", Double(times.sorted()[15]) / 1e6, "ms")
  print("BENCH checksum", checksum)
}
