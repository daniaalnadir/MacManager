import Foundation
import Testing

@testable import MacManager

private let origin = Date(timeIntervalSince1970: 1_700_000_000)
private func frame(cpu: Double = 90, gpu: Double? = 95) -> Sample {
  Sample(cpu: cpu, memory: 1024, gpu: gpu)
}

@Test func pressureIsIndependentOfRAMUse() {
  #expect(Pressure(rawValue: 1) == .normal)
  #expect(Pressure(rawValue: 2) == .warning)
  #expect(Pressure(rawValue: 4) == .critical)
  #expect(Pressure(rawValue: 99) == nil)
  #expect(Sample(memory: ram).pressure == .unknown)
}

@Test func sustainedLoadRequiresCoverage() {
  var check = LoadCheck()
  for i in 0...9 { check.update(frame(), at: origin.addingTimeInterval(Double(i))) }
  #expect(!check.highCPU && !check.highGPU)
  check.update(frame(), at: origin.addingTimeInterval(10))
  #expect(check.highCPU && check.highGPU)
  check.update(frame(cpu: 40, gpu: nil), at: origin.addingTimeInterval(11))
  #expect(!check.highCPU && !check.highGPU)
  check.update(frame(), at: origin.addingTimeInterval(20))
  #expect(!check.ready)
}

@Test func historyKeepsAppAndProcessSeparate() {
  let id = Identity(pid: 100, start: 9)
  let parent = Row(
    id: id, parent: 1, name: "App", cpu: 2, memory: 400, disk: Traffic(), network: Traffic(),
    resident: 100)
  let helper = Row(
    id: Identity(pid: 101, start: 3), parent: 100, name: "Helper", cpu: 4, memory: 500,
    disk: Traffic(), network: Traffic(), resident: 300)
  let sample = Sample(rows: [100: parent, 101: helper], cpu: 12, memory: 2048)
  var archive = ActivityArchive()
  archive.record(sample, groups: ActivityGroups(sample, names: [100: "App"]), at: origin)
  func first(_ key: HistoryKey, _ metric: Metric) -> Double? {
    archive.series(key, metric: metric, range: .minutes).first?.value
  }
  #expect(first(.mac, .memory) == 2048)
  #expect(first(.app(id), .memory) == 400)
  #expect(first(.process(id), .memory) == 100)
  #expect(first(.app(id), .cpu) == 6)
  #expect(first(.group(.apps), .cpu) == 6)
  #expect(first(.process(Identity(pid: 100, start: 10)), .cpu) == nil)
  #expect(first(.process(id), .gpu) == nil)
}

@Test func historyRetentionAndInterruptions() {
  let s = frame()
  let groups = ActivityGroups(s, names: [:])
  var archive = ActivityArchive()
  for second in 0...800 {
    archive.record(s, groups: groups, at: origin.addingTimeInterval(Double(second)))
  }
  for range in TimeRange.allCases {
    let series = archive.series(.mac, metric: .cpu, range: range)
    #expect(series.count <= 122 * (TimeRange.allCases.firstIndex(of: range)! + 1))
    #expect(series.last?.date == origin.addingTimeInterval(800))
    #expect(
      series.allSatisfy { $0.date >= origin.addingTimeInterval(Double(800 - range.rawValue)) })
  }
  archive.interrupt()
  archive.record(s, groups: groups, at: origin.addingTimeInterval(820))
  #expect(Set(archive.series(.mac, metric: .cpu, range: .minutes).map(\.segment)).count == 2)
  archive.record(s, groups: groups, at: origin.addingTimeInterval(90_000))
  #expect(archive.series(.mac, metric: .cpu, range: .day).count == 1)
  archive.record(s, groups: groups, at: origin)
  #expect(archive.series(.mac, metric: .cpu, range: .day).count == 1)
}

@Test func recentSamplesRemainInLongerRanges() {
  var archive = ActivityArchive()
  let s = frame()
  let groups = ActivityGroups(s, names: [:])
  for second in 0...18 {
    archive.record(s, groups: groups, at: origin.addingTimeInterval(Double(second)))
  }
  let recent = archive.series(.mac, metric: .cpu, range: .minutes).map(\.date)
  #expect(recent.count > 1)
  for range in [TimeRange.hour, .day] {
    #expect(archive.series(.mac, metric: .cpu, range: range).map(\.date) == recent)
  }
}

@Test func liveHistoryBetweenStoredSamplesChecksIdentity() {
  let id = Identity(pid: 42, start: 100)
  let key = HistoryKey.process(id)
  var archive = ActivityArchive()
  var sample = frame()
  func append(_ time: Double, _ identity: Identity, _ cpu: Double) {
    sample.rows[42] = Row(
      id: identity, parent: 1, name: "worker", cpu: cpu, memory: 100, disk: Traffic(),
      network: Traffic())
    archive.record(
      sample, groups: ActivityGroups(sample, names: [:]), at: origin.addingTimeInterval(time))
  }
  append(0, id, 10)
  append(1, id, 20)
  #expect(archive.series(key, metric: .cpu, range: .minutes).map(\.value) == [10, 20])
  append(2, Identity(pid: 42, start: 101), 30)
  #expect(archive.series(key, metric: .cpu, range: .minutes).map(\.value) == [10])
}

@Test func systemFallbackOnlyQueriesMissingProcesses() {
  var s = Sample()
  var counters = SystemCounters()
  counters.supplement(&s, interval: 1, gpu: [:], request: SystemCounters.request([]))
  #expect(s.rows.isEmpty)
  counters.supplement(&s, interval: 1, gpu: [:], request: SystemCounters.request([1]))
  #expect(s.rows.keys.allSatisfy { $0 == 1 })
  #expect(s.rows.values.allSatisfy { $0.system && $0.limited })
}
