import Foundation

/// Preserve localized order between samples. Only new and renamed processes
/// need collation. Values and identities always come from the current sample.
final class ProcessIndex {
  private struct Entry {
    let pid: Int32
    let name: String
    var matches: Bool
    func matchesQuery(_ query: String) -> Bool {
      query.isEmpty || name.localizedCaseInsensitiveContains(query) || String(pid).contains(query)
    }
    static func before(_ a: Self, _ b: Self, descending: Bool) -> Bool {
      let comparison = a.name.localizedCaseInsensitiveCompare(b.name)
      if comparison == .orderedSame { return a.pid < b.pid }
      return comparison == (descending ? .orderedDescending : .orderedAscending)
    }
  }

  private var entries = [Entry]()
  private var names = [Int32: String]()
  private var query = ""
  private var reverseNames = false
  private var locale = Locale.current

  private func update(_ rows: [Int32: Row], query: String, reverse: Bool) {
    let current = Locale.current
    let reorder = reverseNames != reverse || locale != current
    let refilter = self.query != query || locale != current
    reverseNames = reverse
    locale = current
    self.query = query
    entries.removeAll { entry in
      guard rows[entry.pid]?.name != entry.name else { return false }
      names.removeValue(forKey: entry.pid)
      return true
    }
    if refilter {
      for i in entries.indices { entries[i].matches = entries[i].matchesQuery(query) }
    }
    if !reorder && entries.count == rows.count { return }
    let rebuild = reorder || rows.count - entries.count > 16
    for (pid, row) in rows where names[pid] == nil {
      names[pid] = row.name
      var entry = Entry(pid: pid, name: row.name, matches: true)
      entry.matches = entry.matchesQuery(query)
      if rebuild {
        entries.append(entry)
        continue
      }
      var low = 0
      var high = entries.count
      while low < high {
        let mid = (low + high) / 2
        if Entry.before(entries[mid], entry, descending: reverse) {
          low = mid + 1
        } else {
          high = mid
        }
      }
      entries.insert(entry, at: low)
    }
    if rebuild { entries.sort { Entry.before($0, $1, descending: reverse) } }
  }

  func items(
    _ rows: [Int32: Row], query: String, column: ProcessColumn?, descending: Bool,
    groups: CoreGroups
  ) -> [ActivityItem] {
    update(rows, query: query, reverse: column == nil && descending)
    // Stable numeric sort preserves name and PID order on ties. Sort small keys,
    // avoiding full Row copies and repeated metric extraction in the comparator.
    var keys = [(pid: Int32, value: Double)]()
    keys.reserveCapacity(entries.count)
    let missing = descending ? -Double.infinity : Double.infinity
    for entry in entries where entry.matches {
      guard let row = rows[entry.pid] else { continue }
      keys.append((entry.pid, column?.value(row, groups: groups) ?? missing))
    }
    if column != nil {
      keys.sort { descending ? $0.value > $1.value : $0.value < $1.value }
    }
    return keys.compactMap { key in
      guard let row = rows[key.pid] else { return nil }
      return .process(row, 0)
    }
  }
}
