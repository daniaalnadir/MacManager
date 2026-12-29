import SwiftUI

struct CoreGroups: Equatable {
  let performance: Int
  let efficiency: Int
  let available: Bool

  init(_ kinds: [CoreKind], expected: Int = cores) {
    performance = kinds.filter { $0 == .performance }.count
    efficiency = kinds.filter { $0 == .efficiency }.count
    available =
      performance > 0 && efficiency > 0 && performance + efficiency == expected
      && kinds.count == expected
  }
}

enum ProcessColumn: String, CaseIterable, Identifiable {
  case cpu = "CPU"
  case performance = "P-Cores"
  case efficiency = "E-Cores"
  case resident = "RAM"
  case memory = "Footprint"
  case disk = "Disk"
  case network = "Network"
  case gpu = "GPU"
  var id: Self { self }
  var columnWidth: CGFloat {
    switch self {
    case .cpu, .gpu: 64
    case .performance, .efficiency: 82
    case .resident: 74
    case .memory: 88
    case .disk, .network: 88
    }
  }
  var color: Color {
    switch self {
    case .cpu: Metric.cpu.color
    case .performance: CoreKind.performance.accent
    case .efficiency: CoreKind.efficiency.accent
    case .resident, .memory: Metric.memory.color
    case .disk: Metric.disk.color
    case .network: Metric.network.color
    case .gpu: Metric.gpu.color
    }
  }
  var help: String {
    switch self {
    case .performance: "Percentage of all performance cores’ combined capacity"
    case .efficiency: "Percentage of all efficiency cores’ combined capacity"
    case .cpu: "Percentage of total CPU capacity"
    case .gpu: "Estimated GPU usage from Metal queue time"
    case .resident:
      "Resident memory in physical RAM. Shared pages count for each process, so totals can exceed installed RAM."
    case .memory:
      "Memory footprint includes compressed pages. Group totals can exceed installed RAM."
    case .disk: "Disk reads and writes per second"
    case .network: "Data received and sent per second"
    }
  }
  var isMemory: Bool { self == .resident || self == .memory }
  var rate: Bool { self == .disk || self == .network }
  func value(_ row: Row, groups: CoreGroups) -> Double? {
    switch self {
    case .cpu: row.cpu
    case .performance:
      groups.available ? row.coreWork?.capacity(.performance, count: groups.performance) : nil
    case .efficiency:
      groups.available ? row.coreWork?.capacity(.efficiency, count: groups.efficiency) : nil
    case .resident: row.resident
    case .memory: row.limited ? nil : row.memory
    case .disk: row.limited ? nil : row.disk.total
    case .network: row.limited ? nil : row.network.total
    case .gpu: row.gpu
    }
  }

  // Overview and diagnostics only display a handful of rows. Keep ties in input
  // order and avoid sorting or copying the entire workload list on every refresh.
  func leaders(in rows: [Row], groups: CoreGroups, limit: Int) -> [(Row, Double)] {
    leaders(inSections: [rows], groups: groups, limit: limit)
  }

  func leaders(inSections sections: [[Row]], groups: CoreGroups, limit: Int) -> [(Row, Double)] {
    guard limit > 0 else { return [] }
    var top = [(Row, Double)]()
    top.reserveCapacity(limit)
    for rows in sections {
      for row in rows {
        guard let value = value(row, groups: groups), value > 0 else { continue }
        if top.count == limit {
          guard value > top[limit - 1].1 else { continue }
          top.removeLast()
        }
        let index = top.firstIndex { $0.1 < value } ?? top.count
        top.insert((row, value), at: index)
      }
    }
    return top
  }

  // Always put missing samples last. Equal values fall back to name and PID.
  func precedes(_ a: Row, _ b: Row, groups: CoreGroups, descending: Bool) -> Bool? {
    let x = value(a, groups: groups)
    let y = value(b, groups: groups)
    guard x != y else { return nil }
    guard let x, let y else { return x != nil }
    return descending ? x > y : x < y
  }
}

struct ColumnPreferences: OptionSet {
  let rawValue: Int
  static let performance = Self(rawValue: 1)
  static let efficiency = Self(rawValue: 2)
  static let footprint = Self(rawValue: 4)

  var columns: [ProcessColumn] {
    ProcessColumn.allCases.filter { column in
      switch column {
      case .performance: contains(.performance)
      case .efficiency: contains(.efficiency)
      case .memory: contains(.footprint)
      default: true
      }
    }
  }

  // Keep the name, PID and all column headers aligned when the pane is narrow.
  var minimumTableWidth: CGFloat {
    columns.reduce(CGFloat(260)) { $0 + $1.columnWidth + 8 }
  }
}
