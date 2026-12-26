import Testing

@testable import MacManager

private func task(_ pid: Int32, parent: Int32 = 1, resident: Double?) -> Row {
  Row(
    id: Identity(pid: pid, start: 1), parent: parent, name: "Example", cpu: 0, memory: ram * 2,
    disk: Traffic(), network: Traffic(), resident: resident)
}

@Test func residentWarningUsesStrictUnroundedThreshold() {
  var row = task(10, resident: nil)
  #expect(!row.highRAM)
  row.resident = ram * 0.90
  #expect(!row.highRAM)
  row.resident = ram * 0.90 + 1
  #expect(row.highRAM)
  row.resident = ram * 0.90 - 1
  #expect(!row.highRAM)
}

@Test func appWarningIncludesHelpersButNotUnrelatedApps() {
  let a = task(10, resident: ram * 0.6)
  let b = task(11, resident: ram * 0.4)
  let names: [Int32: String] = [10: "One", 11: "Two"]
  var sample = Sample(rows: [10: a, 11: b], memory: ram * 0.99)
  let initial = ActivityGroups(sample, names: names)
  #expect(!initial.highRAMGroups.contains(.apps))
  sample.rows[12] = task(12, parent: 10, resident: ram * 0.31)
  let grouped = ActivityGroups(sample, names: names)
  #expect(grouped.highRAMGroups == [.apps])
  #expect(grouped.members[.apps]?.filter(\.highRAM).map(\.id.pid) == [10])
  #expect(sample.rows.values.allSatisfy { !$0.highRAM })
}

@Test func simulatorWarningsOnlyReflectIndividualTasks() {
  var sample = Sample(
    rows: [10: task(10, resident: ram * 0.5), 11: task(11, parent: 10, resident: ram * 0.6)],
    devices: [10: SimulatorDevice(name: "Test", udid: "ABCDEF")])
  #expect(ActivityGroups(sample, names: [:]).highRAMGroups.isEmpty)
  sample.rows[11]?.resident = ram
  let result = ActivityGroups(sample, names: [:])
  #expect(result.highRAMGroups == [.simulators])
  #expect(result.devices.first?.containsHighRAM == true)
}

@Test func ramWarningLabels() {
  #expect(task(1, resident: nil).highRAMShare == nil)
  #expect(task(1, resident: ram * 0.90).highRAMShare == nil)
  #expect(task(1, resident: ram * 0.90 + 1).highRAMShare == ">90%")
  #expect(task(1, resident: ram * 0.95).highRAMShare == "95%")
  #expect(task(1, resident: ram * 1.15).highRAMShare == "115%")
}
