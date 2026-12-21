import Foundation
import Stats
import Testing

@testable import MacManager

@Test func capacity() {
  #expect(share(ticks: 1000, elapsed: 1000, processors: 14) == 100.0 / 14)
  #expect(share(ticks: 14000, elapsed: 1000, processors: 14) == 100)
  #expect(share(ticks: 15000, elapsed: 1000, processors: 14) == 100)
  #expect(share(ticks: 0, elapsed: 0, processors: 14) == 0)
}
@Test func network() {
  let parsed = parseNetwork(",bytes_in,bytes_out,\ncom.test.app.321,400,200,\n")
  #expect(parsed?[321]?.total == 600)
  #expect(parseNetwork("") == nil)
  #expect(parsed?[321]?.rate(from: Traffic(incoming: 500, outgoing: 50), seconds: 2).total == 75)
}
private func grouped(_ rows: [Int32: Row], names: [Int32: String]) -> [Row] {
  ActivityGroups(Sample(rows: rows), names: names).members[.apps] ?? []
}
@Test func groups() {
  let rows = (2...5).map { i in
    Row(
      id: Identity(pid: Int32(i), start: 1), parent: Int32(i - 1), name: "p", cpu: 10, memory: 12,
      disk: Traffic(), network: Traffic())
  }
  let result = grouped(
    Dictionary(uniqueKeysWithValues: rows.map { ($0.id.pid, $0) }), names: [2: "App", 5: "Other"])
  #expect(result.count == 2)
  #expect(result.first { $0.name == "App" }?.cpu == 30)
  #expect(result.first { $0.name == "Other" }?.memory == 12)
}
@Test func liveSample() async throws {
  let sampler = Sampler()
  _ = await sampler.sample()
  try await Task.sleep(for: .seconds(1))
  let s = await sampler.sample()
  #expect(s.rows[getpid()] != nil)
  #expect((s.rows[getpid()]?.resident ?? 0) > 0)
  #expect(s.wired > 0 && s.compressed + s.wired <= s.memory)
  #expect(s.cpu.map { (0...100).contains($0) } == true)
  #expect(s.memory > 0 && s.memory <= ram)
  #expect(s.rows.values.allSatisfy { (0...100).contains($0.cpu) })
}
@Test func units() {
  #expect(bytes(38_654_705_664, memory: true) == "36 GB")
  #expect(bytes(12_000_000) == "12 MB")
}

@Test func coreDeltas() {
  let old = [CoreTicks(busy: UInt32.max - 1, idle: 7), CoreTicks(busy: 10, idle: 10)]
  let new = [CoreTicks(busy: 0, idle: 13), CoreTicks(busy: 10, idle: 10)]
  #expect(loads(new, previous: old) == [25, nil])
  #expect(loads(new, previous: []) == [nil, nil])
  var h = CoreHistory(kinds: [.efficiency, .performance, .performance])
  h.append([10, 50, 100])
  #expect(h.average(.performance) == [75])
  #expect(h.average(.efficiency) == [10])
}
@Test func liveCores() async throws {
  let sampler = Sampler()
  _ = await sampler.sample()
  try await Task.sleep(for: .seconds(1))
  let s = await sampler.sample()
  for row in s.rows.values {
    guard let work = row.coreWork else { continue }
    #expect(
      abs(min(100, (work.performance + work.efficiency) * 100 / Double(cores)) - row.cpu) < 0.00001)
  }
  let kinds = coreKinds(count: s.coreLoads.count)
  #expect(kinds.count == ProcessInfo.processInfo.processorCount)
  #expect(s.coreLoads.compactMap { $0 }.count == kinds.count)
}

@Test func queueDeltas() {
  let old: [UInt64: GPUClient] = [
    1: .init(pid: 2, nanoseconds: 10), 2: .init(pid: 2, nanoseconds: 100),
    3: .init(pid: 3, nanoseconds: 0), 4: .init(pid: 4, nanoseconds: 9),
  ]
  var now = old
  now[1] = .init(pid: 2, nanoseconds: 100_000_010)
  now[2] = .init(pid: 2, nanoseconds: 150_000_100)
  now[4] = .init(pid: 4, nanoseconds: 0)
  now[5] = .init(pid: 5, nanoseconds: 99)
  let shares = gpuShares(now, previous: old, seconds: 1)
  #expect(shares == [2: 25, 3: 0])
  let overlap = gpuShares(now, previous: old, seconds: 0.1)
  #expect(overlap[2] == 100)
  now[1] = .init(pid: 6, nanoseconds: 100_000_010)
  #expect(gpuShares(now, previous: old, seconds: 1)[6] == nil)
}
@Test func helperGPU() {
  func make(_ pid: Int32, _ gpu: Double?) -> Row {
    Row(
      id: Identity(pid: pid, start: 1), parent: pid - 1, name: "x", cpu: 0, memory: 0,
      disk: Traffic(), network: Traffic(), gpu: gpu)
  }
  let apps = grouped([2: make(2, nil), 3: make(3, 12), 4: make(4, 8)], names: [2: "App"])
  #expect(apps.first?.gpu == 20)
  #expect(apps.compactMap { ProcessColumn.gpu.value($0, groups: CoreGroups([])) } == [20])
}

@Test func coreCapacityAndTime() throws {
  let work = try #require(CoreWork(total: 300, performance: 225, previous: 25, elapsed: 100))
  #expect(work.capacity(.performance, count: 10) == 20)
  #expect(work.capacity(.efficiency, count: 4) == 25)
  #expect(abs((work.performanceFraction ?? 0) - 66.66667) < 0.001)
  #expect(CoreWork(total: 0, performance: 0, previous: 0, elapsed: 10)?.performanceFraction == nil)
  #expect(CoreWork(total: 1, performance: 10, previous: 0, elapsed: 100) == nil)
  #expect(CoreWork(total: 1, performance: 0, previous: 1, elapsed: 100) == nil)
  #expect(CoreWork(total: 1, performance: .max, previous: 0, elapsed: 100) == nil)
}
@Test func coreGroup() throws {
  func row(_ pid: Int32, _ total: UInt64, _ p: UInt64) -> Row {
    Row(
      id: Identity(pid: pid, start: 1), parent: pid - 1, name: "x", cpu: Double(total) / 14,
      memory: 0, disk: Traffic(), network: Traffic(),
      coreWork: CoreWork(total: total, performance: p, previous: 0, elapsed: 100))
  }
  let app = try #require(
    grouped([2: row(2, 100, 100), 3: row(3, 300, 0)], names: [2: "App"]).first)
  let work = try #require(app.coreWork)
  #expect(work.performanceFraction == 25)
  #expect(work.capacity(.efficiency, count: 4) == 75)
  #expect(work.capacity(.performance, count: 10) == 10)
}

@Test func coreColumnOrder() {
  let groups = CoreGroups(
    Array(repeating: .performance, count: 10) + Array(repeating: .efficiency, count: 4),
    expected: 14)
  func row(_ pid: Int32, _ p: UInt64) -> Row {
    Row(
      id: Identity(pid: pid, start: 1), parent: 1, name: "x", cpu: 0, memory: 0, disk: Traffic(),
      network: Traffic(), coreWork: CoreWork(total: 100, performance: p, previous: 0, elapsed: 100))
  }
  let fast = row(2, 100)
  let efficient = row(3, 0)
  let missing = row(4, .max)
  let p = ProcessColumn.performance
  let e = ProcessColumn.efficiency
  #expect(p.value(fast, groups: groups) == 10)
  #expect(e.value(efficient, groups: groups) == 25)
  #expect(e.value(fast, groups: groups) == 0)
  #expect(p.value(fast, groups: CoreGroups([])) == nil)
  for descending in [true, false] {
    #expect(p.precedes(fast, efficient, groups: groups, descending: descending) == descending)
    #expect(e.precedes(fast, efficient, groups: groups, descending: descending) == !descending)
    for column in [p, e] {
      #expect(column.precedes(fast, missing, groups: groups, descending: descending) == true)
      #expect(column.precedes(missing, fast, groups: groups, descending: descending) == false)
      #expect(column.precedes(fast, fast, groups: groups, descending: descending) == nil)
    }
  }
}
