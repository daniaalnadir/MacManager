import SwiftUI

// A row depends on totals only when it has a transfer bar to scale. Keep
// unrelated task dictionaries and the rest of the sample out of SwiftUI diffs.
struct RowScale: Equatable {
  let ready: Bool
  let disk: Double
  let network: Double?
  init(_ sample: Sample, row: Row) {
    ready = sample.cpu != nil
    disk = row.disk.total > 0 ? sample.disk.total : 0
    network = sample.network.map { row.network.total > 0 ? $0.total : 0 }
  }
}

struct ProcessLine: View, Equatable {
  let row: Row
  let icon: NSImage?
  let selected: Bool
  let columns: [ProcessColumn]
  let scale: RowScale
  let groups: CoreGroups
  var depth = 0
  var body: some View {
    HStack(spacing: 8) {
      HStack(spacing: 10) {
        if let icon {
          Image(nsImage: icon).resizable().frame(width: 30, height: 30)
        } else {
          Image(systemName: "gearshape.2").foregroundStyle(Color.supportingText).frame(width: 30)
        }
        Text(row.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        Text(row.count > 1 ? "(\(row.count))" : "").foregroundStyle(Color.supportingText)
        Spacer()

      }.padding(.leading, CGFloat(depth) * 14).frame(maxWidth: .infinity)
      Text(String(row.id.pid)).font(.caption.monospacedDigit()).frame(
        width: 54, alignment: .trailing
      ).help("Process ID")
      UsageCells(columns: columns, row: row, scale: scale, groups: groups)
    }.padding(.horizontal, 16).frame(height: 46)
      .accessibilityElement(children: .ignore)
      .help("\(row.name) · PID \(String(row.id.pid))")
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityLabel("\(row.name), PID \(String(row.id.pid))")
      .accessibilityValue(row.spokenReadings(columns, scale: scale, groups: groups))
      .overlay(alignment: .bottom) { Divider().padding(.leading, 56) }
      .contentShape(Rectangle())
  }
}

struct UsageCells: View {
  let columns: [ProcessColumn]
  let row: Row
  let scale: RowScale
  let groups: CoreGroups
  var body: some View {
    ForEach(columns) { m in
      let reading = m.value(row, groups: groups)
      let available =
        reading != nil && (m.isMemory || m == .gpu || scale.ready)
        && (m != .network || scale.network != nil)
      let total = m == .network ? scale.network ?? 0 : scale.disk
      UsageCell(
        m: m, reading: available ? reading : nil,
        maxValue: m.rate && (reading ?? 0) > 0 ? max(1, total) : 100
      ).equatable()
    }
  }
}

private struct UsageCell: View, Equatable {
  let m: ProcessColumn
  let reading: Double?
  let maxValue: Double
  var body: some View {
    let n = reading ?? 0
    let available = reading != nil
    let percentage = !m.rate && !m.isMemory
    let value =
      !available
      ? "—"
      : percentage
        ? (n < 0 ? "−" + percent(-n) : percent(n))
        : bytes(n, memory: m.isMemory) + (m.rate ? "/s" : "")
    Text(value).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit().padding(
      .trailing, 6
    )
    .frame(width: m.columnWidth, height: 30, alignment: .trailing)
    .background(alignment: .trailing) {
      if available && n > 0 && !m.isMemory {
        RoundedRectangle(cornerRadius: 6).fill(m.color.opacity(0.17)).frame(
          width: max(3, m.columnWidth * min(1, n / maxValue)))
      }
    }.help(
      !available
        ? "No comparable sample"
        : m == .memory
          ? m.help : m.help + " · " + value)
  }
}

struct GroupLine: View {
  let group: ActivityGroup
  let total: Row
  let expanded: Bool
  let columns: [ProcessColumn]
  let scale: RowScale
  let groups: CoreGroups
  var device = false
  var memberCount: Int?
  let toggle: () -> Void
  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 8) {
        HStack(spacing: 8) {
          Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.bold())
            .frame(width: 12)
          Image(systemName: device ? "iphone" : group.symbol).foregroundStyle(.blue).frame(
            width: 18)
          Text(total.name).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 0)
          if group != .remainder {
            Text(String(memberCount ?? total.count))
              .font(.caption.monospacedDigit()).foregroundStyle(Color.supportingText)
          }
        }.padding(.leading, device ? 14 : 0).frame(maxWidth: .infinity)
        Color.clear.frame(width: 54, height: 1).accessibilityHidden(true)
        UsageCells(columns: columns, row: total, scale: scale, groups: groups)
      }.fontWeight(device ? .medium : .semibold)
        .padding(.horizontal, 16).frame(height: device ? 38 : 40)
        .background(device ? Color.clear : Color.primary.opacity(0.045))
        .overlay(alignment: .bottom) { Divider() }.contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(total.name)
      .accessibilityValue(
        (expanded ? "Expanded. " : "Collapsed. ")
          + total.spokenReadings(columns, scale: scale, groups: groups)
      )
      .help((expanded ? "Collapse " : "Expand ") + total.name)
  }
}

extension Row {
  func spokenReadings(_ columns: [ProcessColumn], scale: RowScale, groups: CoreGroups) -> String {
    columns.map { column in
      guard let n = column.value(self, groups: groups),
        column.isMemory || column == .gpu || scale.ready, column != .network || scale.network != nil
      else { return column.rawValue + " unavailable" }
      let text =
        column.isMemory
        ? bytes(n, memory: true) : column.rate ? bytes(n) + " per second" : percent(n)
      return column.rawValue + " " + text
    }.joined(separator: ", ")
  }
}
