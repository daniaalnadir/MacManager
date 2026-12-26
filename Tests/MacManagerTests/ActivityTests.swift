import Foundation
import Testing

@testable import MacManager

private func process(
  _ pid: Int32, _ parent: Int32, _ name: String, _ cpu: Double, system: Bool = false
) -> Row {
  Row(
    id: Identity(pid: pid, start: 1), parent: parent, name: name, cpu: cpu, memory: 1,
    disk: Traffic(), network: Traffic(), system: system)
}

private func fixture() -> ActivityGroups {
  let rows = [
    process(2, 1, "Host", 2), process(3, 2, "Helper", 4), process(4, 1, "launchd_sim", 1),
    process(5, 4, "Mobile", 10), process(6, 5, "Renderer", 5), process(7, 1, "launchd_sim", 2),
    process(8, 7, "Other", 7), process(9, 1, "SimMetalHost (iPhone: render)", 3),
    process(10, 2, "Service", 9, system: true), process(11, 12, "Cycle", 1),
    process(12, 11, "Other cycle", 2),
  ]
  let s = Sample(
    rows: Dictionary(uniqueKeysWithValues: rows.map { ($0.id.pid, $0) }),
    devices: [
      4: SimulatorDevice(name: "iPhone", udid: "ABCDEF"),
      7: SimulatorDevice(name: "iPhone", udid: "123456"),
    ], cpu: 60)
  return ActivityGroups(s, names: [2: "Host", 5: "Mobile"])
}

@Test func groupPartition() {
  let a = fixture()
  #expect(a.devices.count == 2)
  #expect(a.devices.first { $0.id.pid == 4 }?.total.cpu == 16)
  #expect(a.devices.first { $0.id.pid == 7 }?.total.cpu == 9)
  #expect(a.totals[.simulators]?.cpu == 25)
  #expect(a.totals[.apps]?.cpu == 6)
  #expect(a.totals[.system]?.cpu == 9)
  #expect(a.totals[.background]?.cpu == 6)
  #expect(a.gap == 14)
  #expect(a.totals.values.reduce(0) { $0 + $1.count } == 11)
}

@Test func disclosureAndSearch() {
  let a = fixture()
  let index = OutlineIndex()
  let order = TableOrder(column: .cpu, descending: true, groups: CoreGroups([]))
  #expect(a.items(open: [], query: "", index: index, order: order).count == 3)
  let open: Set<ActivityItem.Key> = [.group(.apps), .device(Identity(pid: 4, start: 1))]
  let items = a.items(open: open, query: "", index: index, order: order)
  #expect(items.compactMap { $0.row?.id.pid } == [5, 6, 4, 2])
  #expect(Set(items.map(\.id)).count == items.count)
  let search = a.items(open: [], query: "renderer", index: index, order: order)
  #expect(search.compactMap { $0.row?.id.pid } == [6])
  #expect(search.count == 3)
  #expect(a.items(open: [], query: "ABCDEF", index: index, order: order).count == 2)
}

@Test func systemTimesAndPaths() {
  #expect(SystemCounters.duration("123:23.45") == 7403.45)
  #expect(SystemCounters.duration("unknown") == nil)
  let id = "11111111-1234-4567-8123-123456789012"
  #expect(
    SimulatorCatalog.folder(
      "launchd_sim /path with spaces/\(id)/data/var/run/launchd_bootstrap.plist")?.lastPathComponent
      == id)
  #expect(SimulatorCatalog.folder("launchd_sim /other/data/var/run/launchd_bootstrap.plist") == nil)
}

@Test func liveGroups() async throws {
  let sampler = Sampler()
  _ = await sampler.sample()
  try await Task.sleep(for: .seconds(1))
  let s = await sampler.sample()
  let a = ActivityGroups(s, names: [:])
  let simulatorRows = a.devices.flatMap(\.rows)
  let unique = Set(simulatorRows.map(\.id))
  #expect(unique.count == simulatorRows.count)
  #expect(
    a.totals[.simulators]?.memory == unique.reduce(0.0) { $0 + (s.rows[$1.pid]?.memory ?? 0) })
  #expect(a.totals.values.reduce(0) { $0 + $1.count } == s.rows.count)
  #expect(
    abs(a.totals.values.reduce(0) { $0 + $1.cpu } - s.rows.values.reduce(0) { $0 + $1.cpu })
      < 0.0001)
}

@Test func residentTotalsAndSorting() {
  var app = process(2, 1, "App", 0)
  app.resident = 200
  var helper = process(3, 2, "Helper", 0)
  helper.resident = 400
  var root = process(4, 1, "launchd_sim", 0)
  root.resident = 500
  var mobile = process(5, 4, "Mobile", 0)
  mobile.resident = 300
  var service = process(6, 1, "Protected", 0, system: true)
  service.limited = true
  service.resident = 1024
  let sample = Sample(
    rows: [2: app, 3: helper, 4: root, 5: mobile, 6: service],
    devices: [4: SimulatorDevice(name: "iPhone", udid: "test")])
  let activity = ActivityGroups(sample, names: [2: "App"])
  #expect(activity.totals[.apps]?.resident == 600)
  #expect(activity.totals[.apps]?.memory == 2)
  #expect(activity.devices.first?.total.resident == 800)
  #expect(activity.totals[.simulators]?.resident == 800)
  #expect(activity.totals[.system]?.resident == 1024)
  let groups = CoreGroups([])
  #expect(ProcessColumn.resident.value(service, groups: groups) == 1024)
  #expect(ProcessColumn.resident.precedes(app, helper, groups: groups, descending: false) == true)
  #expect(ProcessColumn.resident.precedes(app, helper, groups: groups, descending: true) == false)
  helper.resident = nil
  #expect(Row.total([app, helper], name: "App").resident == nil)
  #expect(ProcessColumn.resident.precedes(helper, app, groups: groups, descending: false) == false)
}

@Test func sortingKeepsSectionsFixedAndOrdersChildren() {
  let activity = fixture()
  let index = OutlineIndex()
  for descending in [true, false, true] {
    let order = TableOrder(column: .cpu, descending: descending, groups: CoreGroups([]))
    let rows = activity.items(
      open: ActivityGroups.initiallyOpen, query: "", index: index, order: order)
    let sections = rows.compactMap { item -> Row? in
      guard case .group(_, let total, true) = item else { return nil }
      return total
    }
    #expect(sections.map(\.name) == ["Apps", "Background processes", "macOS processes"])
    #expect(sections.map(\.cpu) == [31, 6, 9])
    #expect(sections.reduce(0) { $0 + $1.cpu } + activity.gap == 60)
    #expect(activity.sectionCount(.apps) == 3)
    let appRows = rows.dropFirst().prefix(3).map(\.id)
    let expected: [ActivityItem.Key] = [
      .device(Identity(pid: 4, start: 1)), .device(Identity(pid: 7, start: 1)),
      .process(Identity(pid: 2, start: 1)),
    ]
    #expect(appRows == (descending ? expected : Array(expected.reversed())))
    #expect(rows.compactMap(\.row).map(\.id.pid).count == 5)
  }
}

@Test func manualCollapseAndSearchAreIndependent() {
  let a = fixture()
  let index = OutlineIndex()
  let order = TableOrder(column: .cpu, descending: true, groups: CoreGroups([]))
  let open = ActivityGroups.initiallyOpen.subtracting([.group(.apps)])
  let before = a.items(open: open, query: "", index: index, order: order)
  #expect(!before.contains { $0.id == .device(Identity(pid: 4, start: 1)) })
  let results = a.items(open: open, query: "renderer", index: index, order: order)
  #expect(results.compactMap(\.row).map(\.id.pid) == [6])
  #expect(a.items(open: open, query: "", index: index, order: order).map(\.id) == before.map(\.id))
  #expect(a.items(open: open, query: "iOS Simulators", index: index, order: order).count == 3)
}
