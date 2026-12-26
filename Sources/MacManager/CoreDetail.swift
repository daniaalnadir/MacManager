import SwiftUI

// Store core-seconds per second so helpers can be summed before computing percentages.
struct CoreWork: Equatable {
  let performance: Double
  let efficiency: Double

  init?(total: UInt64, performance: UInt64, previous: UInt64, elapsed: UInt64) {
    guard elapsed > 0, performance != .max, performance >= previous,
      performance - previous <= total
    else { return nil }
    let p = performance - previous
    self.performance = Double(p) / Double(elapsed)
    efficiency = Double(total - p) / Double(elapsed)
  }
  private init(p: Double, e: Double) {
    performance = p
    efficiency = e
  }
  static func + (lhs: Self, rhs: Self) -> Self {
    Self(p: lhs.performance + rhs.performance, e: lhs.efficiency + rhs.efficiency)
  }
  func capacity(_ type: CoreKind, count: Int) -> Double {
    guard count > 0 else { return 0 }
    return min(100, 100 * (type == .performance ? performance : efficiency) / Double(count))
  }
  var performanceFraction: Double? {
    performance + efficiency > 0 ? 100 * performance / (performance + efficiency) : nil
  }
}

struct CoreDetail: View {
  let row: Row
  let groups: CoreGroups
  let close: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(row.name).font(.headline).lineLimit(1).truncationMode(.middle).help(row.name)
        Text("PID \(String(row.id.pid))").foregroundStyle(Color.supportingText)
        Spacer()
        Text(percent(row.cpu) + " of whole Mac CPU").monospacedDigit()
        Button(action: close) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
          .foregroundStyle(Color.supportingText).accessibilityLabel("Close core usage")
      }
      if groups.available, let work = row.coreWork {
        HStack(spacing: 12) {
          capacity(.performance, count: groups.performance, work: work)
          capacity(.efficiency, count: groups.efficiency, work: work)
          VStack(alignment: .leading, spacing: 6) {
            Text("Share of this task’s CPU time").font(.subheadline).foregroundStyle(
              Color.supportingText)
            if let fraction = work.performanceFraction {
              HStack(spacing: 10) {
                Text(percent(fraction) + " performance").foregroundStyle(.primary)
                Text(percent(100 - fraction) + " efficiency").foregroundStyle(.primary)
              }.monospacedDigit()
            } else {
              Text("Idle this interval")
            }
          }.frame(width: 247, alignment: .leading)
        }
      } else {
        Text("Core breakdown unavailable for this sample.").foregroundStyle(Color.supportingText)
      }
    }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 16))
  }

  func capacity(_ kind: CoreKind, count: Int, work: CoreWork) -> some View {
    let value = work.capacity(kind, count: count)
    return VStack(spacing: 6) {
      HStack {
        Text("\(count) \(kind.rawValue.lowercased()) cores")
        Spacer()
        Text(percent(value)).monospacedDigit().bold()
      }
      ProgressView(value: value, total: 100).tint(kind.accent)
        .accessibilityLabel(kind.rawValue + " core capacity used")
    }.help(
      "Percentage of the combined capacity of all \(count) \(kind.rawValue.lowercased()) cores used by this task."
    )
  }
}
