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
    static func before(_ a: Self, _ b: Self) -> Bool {
      let comparison = a.name.localizedCaseInsensitiveCompare(b.name)
      if comparison == .orderedSame { return a.pid < b.pid }
      return comparison == .orderedAscending
    }
  }

  private var entries = [Entry]()
  private var known = Set<Int32>()
  private var query = ""
  private var descendingIndices: [Int]?
  private var locale = Locale.current

  private func update(_ rows: [Int32: Row], query: String) {
    let current = Locale.current
    let reorder = locale != current
    let refilter = self.query != query || locale != current
    locale = current
    self.query = query
    let oldCount = entries.count
    entries.removeAll { entry in
      guard rows[entry.pid]?.name != entry.name else { return false }
      known.remove(entry.pid)
      return true
    }
    if reorder || oldCount != entries.count || entries.count != rows.count {
      descendingIndices = nil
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
        if Entry.before(entries[mid], entry) {
          low = mid + 1
        } else {
          high = mid
        }
      }
      entries.insert(entry, at: low)
    }
    if rebuild { entries.sort(by: Entry.before) }
  }

  func items(
    _ rows: [Int32: Row], query: String, column: ProcessColumn?, descending: Bool,
    groups: CoreGroups, depth: Int = 0
  ) -> [ActivityItem] {
    update(rows, query: query)
    guard let column else {
      var result = [ActivityItem]()
      result.reserveCapacity(entries.count)
      if descending {
        // Reverse name groups, keeping PIDs ascending within each localized tie.
        if descendingIndices == nil {
          var order = [Int]()
          order.reserveCapacity(entries.count)
          var end = entries.count
          while end > 0 {
            var start = end - 1
            while start > 0
              && entries[start - 1].name.localizedCaseInsensitiveCompare(entries[end - 1].name)
                == .orderedSame
            {
              start -= 1
            }
            order.append(contentsOf: start..<end)
            end = start
          }
          descendingIndices = order
        }
        for i in descendingIndices ?? [] where entries[i].matches {
          if let row = rows[entries[i].pid] { result.append(.process(row, depth)) }
        }
      } else {
        for entry in entries where entry.matches {
          if let row = rows[entry.pid] { result.append(.process(row, depth)) }
        }
      }
      return result
    }
    // Stable numeric sort preserves name and PID order on ties. Sort small keys,
    // avoiding full Row copies and repeated metric extraction in the comparator.
    var keys = [(pid: Int32, value: Double)]()
    // CPU values are nonnegative and most processes are idle. Keep the
    // already-ordered idle PIDs out of the numeric sort entirely.
    var idle = [Int32]()
    if column == .cpu {
      idle.reserveCapacity(entries.count)
      for entry in entries where entry.matches {
        guard let value = rows[entry.pid]?.cpu else { continue }
        if value == 0 { idle.append(entry.pid) } else { keys.append((entry.pid, value)) }
      }
    } else {
      keys.reserveCapacity(entries.count)
      let missing = descending ? -Double.infinity : Double.infinity
      for entry in entries where entry.matches {
        guard let row = rows[entry.pid] else { continue }
        keys.append((entry.pid, column.value(row, groups: groups) ?? missing))
      }
    }
    keys.sort { descending ? $0.value > $1.value : $0.value < $1.value }
    var result = [ActivityItem]()
    result.reserveCapacity(keys.count + idle.count)
    func addIdle() {
      for pid in idle {
        if let row = rows[pid] { result.append(.process(row, depth)) }
      }
    }
    if !descending { addIdle() }
    for key in keys {
      if let row = rows[key.pid] { result.append(.process(row, depth)) }
    }
    if descending { addIdle() }
    return result
  }
}

/// A separate name cache for each outline section keeps collapsed sections cheap
/// and avoids mixing an app's display name with its executable name.
final class OutlineIndex {
  private var indices = [ActivityItem.Key: ProcessIndex]()
  func retainDevices(_ devices: [DeviceActivity]) {
    guard !indices.isEmpty else { return }
    let active = Set(devices.map(\.id))
    for key in indices.keys {
      if case .device(let id) = key, !active.contains(id) { indices[key] = nil }
    }
  }
  func items(_ rows: [Row], in key: ActivityItem.Key, query: String, depth: Int, order: TableOrder)
    -> [ActivityItem]
  {
    let index = indices[key] ?? ProcessIndex()
    if indices[key] == nil { indices[key] = index }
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
/// its rows. Keep at most two sort directions for the same visible snapshot.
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
  private var current: (Key, [ActivityItem])?
  private var opposite: (Key, [ActivityItem])?
  func rows(for next: Key, build: () -> [ActivityItem]) -> [ActivityItem] {
    if let current, current.0 == next { return current.1 }
    if let opposite, opposite.0 == next { return opposite.1 }
    if let current, current.0.updated == next.updated, current.0.page == next.page,
      current.0.column == next.column, current.0.descending != next.descending,
      current.0.query == next.query, current.0.open == next.open,
      current.0.overrides == next.overrides, current.0.locale == next.locale
    {
      opposite = current
    } else {
      opposite = nil
    }
    let items = build()
    current = (next, items)
    return items
  }
}
