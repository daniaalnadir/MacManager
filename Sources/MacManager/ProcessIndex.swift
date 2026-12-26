import Foundation

/// Preserve localized order between samples. Only new and renamed processes
/// need collation. Values and identities always come from the current sample.
final class ProcessIndex {
  private struct Filter {
    let text: String
    let digits: Bool
    let ascii: String?
    init(_ query: String, locale: Locale) {
      text = query
      digits = query.utf8.allSatisfy { (48...57).contains($0) }
      // English ASCII has no locale-specific case mappings. Preserve Foundation
      // matching for other locales and Unicode names.
      ascii =
        locale.language.languageCode == "en" && query.utf8.allSatisfy { (32...126).contains($0) }
        ? query.lowercased() : nil
    }
  }

  private struct Entry {
    let pid: Int32
    let name: String
    let folded: String?
    var matches = true

    init(pid: Int32, name: String) {
      self.pid = pid
      self.name = name
      folded = name.utf8.allSatisfy { (32...126).contains($0) } ? name.lowercased() : nil
    }
    func matchesQuery(_ query: Filter) -> Bool {
      if query.text.isEmpty { return true }
      if let folded, let needle = query.ascii {
        if folded.withCString({ haystack in needle.withCString { strstr(haystack, $0) != nil } }) {
          return true
        }
      } else if name.localizedCaseInsensitiveContains(query.text) {
        return true
      }
      return query.digits && String(pid).contains(query.text)
    }
    static func before(_ a: Self, _ b: Self, descending: Bool) -> Bool {
      let comparison = a.name.localizedCaseInsensitiveCompare(b.name)
      if comparison == .orderedSame { return a.pid < b.pid }
      return comparison == (descending ? .orderedDescending : .orderedAscending)
    }
  }

  private var entries = [Entry]()
  private var known = Set<Int32>()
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
      known.remove(entry.pid)
      return true
    }
    if !refilter && !reorder && entries.count == rows.count { return }
    let filter = Filter(query, locale: current)
    if refilter {
      for i in entries.indices { entries[i].matches = entries[i].matchesQuery(filter) }
    }
    if !reorder && entries.count == rows.count { return }
    let rebuild = reorder || rows.count - entries.count > 16
    for (pid, row) in rows where known.insert(pid).inserted {
      var entry = Entry(pid: pid, name: row.name)
      entry.matches = entry.matchesQuery(filter)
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
    groups: CoreGroups, depth: Int = 0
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
    var result = [ActivityItem]()
    result.reserveCapacity(keys.count)
    for key in keys {
      if let row = rows[key.pid] { result.append(.process(row, depth)) }
    }
    return result
  }
}

/// A separate name cache for each outline section keeps collapsed sections cheap
/// and avoids mixing an app's display name with its executable name.
final class OutlineIndex {
  private var indices = [ActivityItem.Key: ProcessIndex]()
  func retainDevices(_ devices: [DeviceActivity]) {
    indices = indices.filter { key, _ in
      guard case .device(let id) = key else { return true }
      return devices.contains { $0.id == id }
    }
  }
  func items(_ rows: [Row], in key: ActivityItem.Key, query: String, depth: Int, order: TableOrder)
    -> [ActivityItem]
  {
    let index = indices[key] ?? ProcessIndex()
    indices[key] = index
    var byPID = [Int32: Row](minimumCapacity: rows.count)
    for row in rows { byPID[row.id.pid] = row }
    return index.items(
      byPID, query: query, column: order.column, descending: order.descending, groups: order.groups,
      depth: depth)
  }
}

struct TableOrder {
  let column: ProcessColumn?
  let descending: Bool
  let groups: CoreGroups
  func before(_ a: Row, _ b: Row) -> Bool {
    if let result = column?.precedes(a, b, groups: groups, descending: descending) { return result }
    let cmp = a.name.localizedCaseInsensitiveCompare(b.name)
    if cmp == .orderedSame { return a.id.pid < b.id.pid }
    return column == nil && descending ? cmp == .orderedDescending : cmp == .orderedAscending
  }
}

/// A click, alert or sidebar toggle can redraw the dashboard without changing
/// its rows. Hold only the current projection, never a second history of tasks.
final class VisibleListCache {
  struct Key: Equatable {
    let updated: Date?
    let page: SectionPage
    let query: String
    let column: ProcessColumn?
    let descending: Bool
    let open: Set<ActivityItem.Key>
    let overrides: Set<ActivityItem.Key>
    let locale: Locale
  }
  private var key: Key?
  private var items = [ActivityItem]()
  func rows(for next: Key, build: () -> [ActivityItem]) -> [ActivityItem] {
    if next != key {
      items = build()
      key = next
    }
    return items
  }
}
