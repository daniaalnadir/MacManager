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

@Test func streamedNetworkUsesOnlyCompleteIntervals() throws {
  var timebase = mach_timebase_info_data_t()
  mach_timebase_info(&timebase)
  let second = UInt64(1_000_000_000) * UInt64(timebase.denom) / UInt64(timebase.numer)
  let header = ",bytes_in,bytes_out,\n"
  var decoder = NetworkDecoder()
  decoder.receive(Data((header + "test.12,100,2").utf8), at: second)
  decoder.receive(Data("00,\n,bytes_i".utf8), at: second)
  decoder.receive(Data("n,bytes_out,\ntest.12,500,100,\n".utf8), at: second * 3)
  #expect(decoder.latest == nil)
  decoder.receive(Data(header.utf8), at: second * 4)
  let result = try #require(decoder.latest)
  #expect(result.start == second && result.end == second * 3)
  #expect(abs((result.rates[12]?.incoming ?? 0) - 200) < 0.01)
  #expect(result.rates[12]?.outgoing == 0)
  decoder.receive(Data((header + header).utf8), at: second * 12)
  #expect(decoder.latest == nil)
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
      open: [.group(.simulators), .device(root)], query: query, index: index, order: order
    ).compactMap { $0.row?.id.pid }
  }
  #expect(matches("") == [83, 82, 81, 80])
  sample.rows[82]?.name = "Example"
  #expect(matches("example") == [82])
  sample.devices = [:]
  #expect(matches("") == [])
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
