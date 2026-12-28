import Foundation
import Testing

@testable import MacManager

private func frame(_ megabytes: Double = 512, start: UInt64 = 1) -> Sample {
  let row = Row(
    id: Identity(pid: 25, start: start), parent: 1, name: "Editor", cpu: 12,
    memory: megabytes * 1_048_576, disk: Traffic(), network: Traffic(), resident: 400 * 1_048_576)
  return Sample(pressure: .normal, rows: [25: row], cpu: 20)
}
private func tick(_ detector: inout IncidentDetector, _ sample: Sample, _ second: Int) -> [Incident]
{
  detector.update(
    sample, groups: ActivityGroups(sample, names: [25: "Editor"]),
    at: Date(timeIntervalSince1970: Double(second)))
}

@Test func incidentThresholdsAndRecovery() {
  var detector = IncidentDetector()
  var s = frame()
  s.cpu = 95
  s.gpu = 91
  s.pressure = .critical
  let events = (0...60).flatMap { tick(&detector, s, $0) }
  #expect(events.map(\.kind) == [.pressure, .cpu, .gpu])
  #expect(events[1].contributors.first?.contains("Editor") == true)
  #expect(tick(&detector, frame(), 61).isEmpty)
  #expect((62...77).flatMap { tick(&detector, s, $0) }.count == 3)
}
@Test func growthNeedsConsistentEvidence() {
  var d = IncidentDetector()
  let trend = (0...360).flatMap { tick(&d, frame(512 + Double($0)), $0) }
  #expect(trend.map(\.kind) == [.growth])
  d = IncidentDetector()
  #expect((0...300).flatMap { tick(&d, frame($0 < 120 ? 512 : 1200), $0) }.isEmpty)
  d = IncidentDetector()
  #expect(
    (0...300).flatMap { tick(&d, frame(512 + Double($0), start: $0 < 150 ? 1 : 2), $0) }.isEmpty)
}
@Test func singleAppLoadRequiresContinuity() {
  var d = IncidentDetector()
  var s = frame()
  s.cpu = 70
  s.rows[25]?.cpu = 60
  s.rows[25]?.resident = ram * 0.27
  #expect((0...25).flatMap { tick(&d, s, $0) }.isEmpty)
  #expect((45...74).flatMap { tick(&d, s, $0) }.isEmpty)
  #expect(tick(&d, s, 75).map(\.kind) == [.ram, .cpu])
}
@MainActor @Test func incidentStorageIsOptionalAndBounded() {
  let suite = "Incidents-\(UUID())"
  let preferences = UserDefaults(suiteName: suite)!
  defer { preferences.removePersistentDomain(forName: suite) }
  let log = IncidentLog(defaults: preferences)
  var s = frame()
  s.pressure = .critical
  for i in 0...105 {
    log.interrupt()
    for offset in [0, 5] {
      log.update(
        s, groups: ActivityGroups(s, names: [:]),
        at: Date(timeIntervalSince1970: Double(i * 10 + offset)))
    }
  }
  #expect(log.entries.count == 100)
  #expect(IncidentLog(defaults: preferences).entries.isEmpty)
  log.remember = true
  #expect(IncidentLog(defaults: preferences).entries == log.entries)
  log.remember = false
  #expect(IncidentLog(defaults: preferences).entries.isEmpty)
  log.remember = true
  log.clear()
  #expect(IncidentLog(defaults: preferences).entries.isEmpty)
}
@MainActor @Test func inspectionDoesNotFollowRecycledPID() {
  let monitor = Monitor()
  monitor.sample = frame()
  let request = Inspection(monitor.sample.rows[25]!, grouped: false)
  #expect(request.row(in: monitor)?.name == "Editor")
  monitor.sample = frame(start: 2)
  #expect(request.row(in: monitor) == nil)
  #expect(ProcessDetails.read(request.id) == nil)
}

@Test func responseChecksRequireRepeatedTimeouts() {
  var check = ResponseCheck()
  let id = Identity(pid: 101, start: 1)
  let outcomes = [true, true, false, true, true, true, true].enumerated().map {
    check.record(id, timedOut: $0.element, at: Date(timeIntervalSince1970: Double($0.offset) * 5))
  }
  #expect(outcomes == [false, false, false, false, false, true, false])
  let recycled = check.record(
    Identity(pid: 101, start: 2), timedOut: true, at: Date(timeIntervalSince1970: 35))
  let resumed = check.record(id, timedOut: true, at: Date(timeIntervalSince1970: 65))
  #expect(!recycled && !resumed)
}

@Test func inspectOwnProcess() async throws {
  let sample = await Sampler().sample()
  let id = try #require(sample.rows[getpid()]?.id)
  let details = try #require(ProcessDetails.read(id))
  #expect(details.threads > 0)
  #expect(!details.path.isEmpty)
  #expect(details.started <= Date())
}
