import Foundation
import Testing

@testable import MacManager

private func task(_ pid: Int32, _ name: String, _ cpu: Double, start: UInt64 = 1) -> Row {
  Row(
    id: Identity(pid: pid, start: start), parent: 1, name: name, cpu: cpu, memory: cpu * 1024,
    disk: Traffic(), network: Traffic(), resident: cpu * 512)
}

@Test func processIndexTracksChurn() {
  let index = ProcessIndex()
  var rows: [Int32: Row] = [
    11: task(11, "First", 20), 12: task(12, "SECOND", 30), 13: task(13, "second", 30),
  ]
  func result(_ query: String) -> [Identity] {
    index.items(rows, query: query, column: .cpu, descending: true, groups: CoreGroups([]))
      .compactMap { $0.row?.id }
  }
  #expect(result("sec").map(\.pid) == [12, 13])
  rows[12] = task(12, "Else", 5)
  rows[13] = task(13, "second", 10, start: 2)
  rows[11] = task(11, "SECOND", 15)
  #expect(result("sec") == [Identity(pid: 11, start: 1), Identity(pid: 13, start: 2)])
  rows.removeValue(forKey: 11)
  rows[14] = task(14, "SECOND", 15)
  #expect(result("sec").map(\.pid) == [14, 13])
  #expect(result("12").map(\.pid) == [12])
  rows[13]?.cpu = 50
  #expect(result("").map(\.pid) == [13, 14, 12])
  rows.removeAll()
  #expect(result("").isEmpty)
}

@Test func processIndexMatchesDirectSort() {
  let index = ProcessIndex()
  let groups = CoreGroups([.performance, .efficiency], expected: 2)
  let names = ["example", "Example", "Café", "Öffnen", "Worker", "窗口"]
  var rows = [Int32: Row]()
  for i in 1...100 {
    let pid = Int32(i)
    var row = task(pid, names[i % names.count], Double(i % 7))
    row.gpu = i % 3 == 0 ? nil : Double(i % 5)
    row.limited = i % 4 == 0
    row.coreWork = CoreWork(total: 100, performance: UInt64(i), previous: 0, elapsed: 100)
    rows[pid] = row
  }
  for query in ["", "ex", "窗", "1", ""] {
    for column in [nil] + ProcessColumn.allCases.map(Optional.some) {
      for descending in [false, true] {
        let expected = rows.values.filter {
          query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            || String($0.id.pid).contains(query)
        }.sorted { a, b in
          if let result = column?.precedes(a, b, groups: groups, descending: descending) {
            return result
          }
          let comparison = a.name.localizedCaseInsensitiveCompare(b.name)
          if comparison == .orderedSame { return a.id.pid < b.id.pid }
          return column == nil && descending
            ? comparison == .orderedDescending : comparison == .orderedAscending
        }
        let actual = index.items(
          rows, query: query, column: column, descending: descending, groups: groups)
        #expect(actual.compactMap { $0.row?.id } == expected.map(\.id))
      }
    }
  }
}

@Test func limitedRankingsPreserveTies() {
  var rows = [task(1, "a", 0), task(2, "b", 2), task(3, "c", 2), task(4, "d", 4)]
  rows[1].resident = nil
  let groups = CoreGroups([])
  #expect(
    ProcessColumn.cpu.leaders(in: rows, groups: groups, limit: 2).map { $0.0.id.pid } == [4, 2])
  #expect(
    ProcessColumn.resident.leaders(in: rows, groups: groups, limit: 12).map { $0.0.id.pid } == [
      4, 3,
    ])
  #expect(ProcessColumn.cpu.leaders(in: rows, groups: groups, limit: 0).isEmpty)
}
