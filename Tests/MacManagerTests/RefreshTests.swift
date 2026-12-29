import Foundation
import Stats
import Testing

@testable import MacManager

@Test func networkLinesAreBoundedAndParsedFromTheRight() {
  let csv =
    ",bytes_in,bytes_out,\r\n" + "app,with.名.52,012,300,\r\n"
    + "missing.34,,17,\ninvalid.91,18446744073709551616,1,\n"
    + "oversized.9999999999,7,1,\nnegative.12,-1,3,\nother.77,10,23"
  let result = parseNetwork(csv)
  #expect(result?.count == 2)
  #expect(result?[52]?.total == 312)
  #expect(result?[77]?.total == 33)
  #expect(parseNetwork("app.93,200,300,") == nil)
}

@Test func networkUsesOnlyCompleteIntervals() {
  var feed = NetworkFeed()
  let first: [Int32: Traffic] = [12: Traffic(incoming: 100, outgoing: 200)]
  let second: [Int32: Traffic] = [12: Traffic(incoming: 500, outgoing: 100)]
  #expect(feed.rates(first, seconds: 1) == nil)
  let next = feed.rates(second, seconds: 2)
  #expect(next?[12]?.incoming == 200)
  #expect(next?[12]?.outgoing == 0)
  #expect(feed.rates(nil, seconds: 1) == nil)
  #expect(feed.rates(second, seconds: 1) == nil)
  #expect(feed.rates(first, seconds: 10) == nil)
}

@Test func historyCursorSearch() {
  let start = Date(timeIntervalSince1970: 100)
  let points = [0, 5, 7, 100].map {
    HistoryPoint(date: start.addingTimeInterval(Double($0)), value: Double($0), segment: 0)
  }
  for t in -5...110 {
    let date = start.addingTimeInterval(Double(t))
    let reference = points.min {
      abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
    }
    #expect(points.nearest(to: date)?.date == reference?.date)
  }
  #expect([HistoryPoint]().nearest(to: start) == nil)
}

@Test func nativeSamplerPartitionsProcesses() {
  for capacity in [64, 8192] {
    var buffer = Array(repeating: Usage(), count: capacity)
    var missing = Array(repeating: Int32(0), count: capacity)
    var skipped: Int32 = 0
    let count = processes(&buffer, Int32(capacity), &missing, &skipped)
    #expect(count + skipped <= capacity)
    let pids = buffer.prefix(Int(count)).map(\.pid) + missing.prefix(Int(skipped))
    #expect(pids.allSatisfy { $0 > 0 })
    #expect(Set(pids).count == pids.count)
    if Int(count + skipped) < capacity { #expect(pids.contains(getpid())) }
  }
}

@Test func listCacheInvalidatesOnSampleAndQueryChanges() {
  let cache = VisibleListCache()
  var builds = 0
  func display(_ time: Double, _ query: String) {
    _ = cache.rows(
      for: .init(
        updated: Date(timeIntervalSince1970: time), page: .apps, query: query, column: .cpu,
        descending: true, open: [], overrides: [], locale: .current)
    ) {
      builds += 1
      return []
    }
  }
  display(1, "")
  display(1, "")
  #expect(builds == 1)
  display(2, "")
  display(2, "worker")
  #expect(builds == 3)
}

@Test func outlineUpdatesOnRenameAndDeviceExit() {
  let index = OutlineIndex()
  let order = TableOrder(column: .cpu, descending: true, groups: CoreGroups([]))
  let root = Identity(pid: 80, start: 4)
  let device = SimulatorDevice(name: "Simulator", udid: "ABCDEF")
  var sample = Sample(devices: [80: device], cpu: 20)
  for i in 80...83 {
    let pid = Int32(i)
    sample.rows[pid] = Row(
      id: Identity(pid: pid, start: 4), parent: i == 80 ? 1 : pid - 1, name: "Task \(i)",
      cpu: Double(i - 80), memory: 0, disk: Traffic(), network: Traffic())
  }
  func matches(_ query: String) -> [Int32] {
    let groups = ActivityGroups(sample, names: [82: "Nested app"])
    return groups.items(
      open: [.group(.apps), .device(root)], query: query, index: index, order: order
    ).compactMap { $0.row?.id.pid }
  }
  #expect(matches("") == [83, 82, 81, 80])
  sample.rows[82]?.name = "Example"
  #expect(matches("example") == [82])
  sample.devices = [:]
  #expect(matches("") == [82])
  #expect(matches("Nested app") == [82])
}

@Test func rowScaleOnlyTracksRelevantTotals() {
  var sample = Sample(cpu: 12, disk: Traffic(incoming: 100), network: Traffic(incoming: 1))
  var row = Row(
    id: Identity(pid: 23, start: 4), parent: 1, name: "Test", cpu: 1, memory: 0, disk: Traffic(),
    network: Traffic())
  let initial = RowScale(sample, row: row)
  sample.disk.incoming = 200
  sample.network?.incoming = 1200
  #expect(initial == RowScale(sample, row: row))
  row.disk.incoming = 5
  #expect(initial != RowScale(sample, row: row))
  sample.network = nil
  #expect(RowScale(sample, row: row).network == nil)
}

@Test func protectedCountersKeepIdentityAndFullNames() throws {
  var counters = SystemCounters()
  func read(_ date: String, _ time: String, spaces: String = " ") throws -> Row {
    let text = """
        0   92   1  \(time)  Tue Dec\(spaces)2 12:29:15 \(date)  512   helper with café  \r
        501 93 1 0:11.11 Tue Dec 2 12:29:15 2026 200 app
        0 91 1 missing
        0 999999999999999999999 1 1:00.23 Tue Dec 2 12:29:15 2026 100 invalid
      """
    var frame = Sample()
    counters.supplement(&frame, interval: 2, gpu: [92: 4], output: text)
    #expect(frame.rows.count == 1)
    return try #require(frame.rows[92])
  }
  let first = try read("2025", "10:59.50")
  let second = try read("2025", "11:01.50", spaces: "  ")
  #expect(first.name == "helper with café")
  #expect(first.limited && first.system && first.resident == 524288)
  #expect(second.id == first.id)
  #expect(second.cpu == 100 / Double(cores))
  #expect(second.gpu == 4)
  let replacement = try read("2026", "11:02.50")
  #expect(replacement.id != first.id)
  #expect(replacement.cpu == 0 && replacement.gpu == nil)
}

@Test func deepAncestrySeparatesDevicesHelpersAndCycles() {
  var sample = Sample()
  for pid in Int32(2)...1001 {
    sample.rows[pid] = Row(
      id: Identity(pid: pid, start: 1), parent: pid - 1, name: "Child", cpu: 0.01,
      memory: 1, disk: Traffic(), network: Traffic())
  }
  for pid in [Int32(300), 700] {
    sample.devices[pid] = SimulatorDevice(name: "Device", udid: String(pid))
  }
  let groups = ActivityGroups(sample, names: [2: "App", 303: "Nested"])
  #expect(groups.members[.apps]?.first?.count == 298)
  #expect(groups.devices.map(\.rows.count).sorted() == [302, 400])
  sample.rows[2] = Row(
    id: Identity(pid: 2, start: 1), parent: 299, name: "Cycle", cpu: 0,
    memory: 1, disk: Traffic(), network: Traffic())
  let cycled = ActivityGroups(sample, names: [:])
  #expect(cycled.members[.background]?.count == 298)
}

@Test func repeatedSortsReuseOnlyTheCurrentSample() {
  let cache = VisibleListCache()
  var calls = 0
  func toggle(_ reverse: Bool, _ time: Double = 0, query: String = "") {
    _ = cache.rows(
      for: .init(
        updated: Date(timeIntervalSince1970: time), page: .apps, query: query,
        column: .cpu, descending: reverse, open: ActivityGroups.initiallyOpen, overrides: [],
        locale: .current)
    ) {
      calls += 1
      return []
    }
  }
  toggle(true)
  toggle(false)
  toggle(true)
  toggle(false)
  #expect(calls == 2)
  toggle(true, 1)
  toggle(false, 1)
  toggle(true, 1, query: "new")
  toggle(false, 1, query: "new")
  #expect(calls == 6)
}

@Test func snapshotCancellationResetsNetworkBaseline() async throws {
  let sampler = Sampler()
  _ = await sampler.sample()
  await sampler.prepareSnapshot()
  await sampler.stopNetwork()
  let resumed = await sampler.sample()
  #expect(resumed.network == nil)
  #expect(resumed.rows[getpid()] != nil)
}

@Test func protectedPrefetchRejectsChangedMembership() {
  var counters = SystemCounters()
  for _ in 0..<2 { _ = counters.take([1])?.finish() }
  counters.prepare()
  #expect(counters.take([]) == nil)
}

@Test func nameSortKeepsPIDTiesAcrossChurn() {
  let index = ProcessIndex()
  var rows = [Int32: Row]()
  for i in Int32(2)...5 {
    rows[i] = Row(
      id: Identity(pid: i, start: 1), parent: 1, name: i == 5 ? "B" : "a", cpu: 0, memory: 0,
      disk: Traffic(), network: Traffic())
  }
  func ids() -> [Int32] {
    index.items(rows, query: "", column: nil, descending: true, groups: CoreGroups([])).compactMap {
      $0.row?.id.pid
    }
  }
  #expect(ids() == [5, 2, 3, 4])
  rows[3]?.name = "Z"
  #expect(ids() == [3, 5, 2, 4])
  rows[2] = nil
  #expect(ids() == [3, 5, 4])
}
