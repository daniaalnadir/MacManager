import Stats
import SwiftUI

enum CoreKind: String, CaseIterable {
  case performance = "Performance"
  case efficiency = "Efficiency"
  case other = "Logical"
  var accent: Color { self == .efficiency ? .teal : .blue }
}

func coreKinds(count: Int) -> [CoreKind] {
  var types = [UInt8](repeating: 0, count: count)
  readCoreTypes(&types, Int32(count))
  return types.map { $0 == 80 ? .performance : $0 == 69 ? .efficiency : .other }
}

func loads(_ current: [CoreTicks], previous: [CoreTicks]) -> [Double?] {
  guard current.count == previous.count else { return Array(repeating: nil, count: current.count) }
  return zip(current, previous).map { now, old in
    let busy = Double(now.busy &- old.busy)
    let total = busy + Double(now.idle &- old.idle)
    return total > 0 ? 100 * busy / total : nil
  }
}

struct CoreHistory {
  var kinds: [CoreKind] = []
  var samples: [[Double?]] = []
  mutating func append(_ values: [Double?]) {
    if kinds.count != values.count {
      kinds = coreKinds(count: values.count)
      samples = []
    }
    samples.append(values)
    if samples.count > 60 { samples.removeFirst() }
  }
  func average(_ kind: CoreKind) -> [Double?] {
    let indices = kinds.indices.filter { kinds[$0] == kind }
    return samples.map { sample in
      var sum = 0.0
      var count = 0
      for index in indices {
        if let value = sample[index] {
          sum += value
          count += 1
        }
      }
      return count == 0 ? nil : sum / Double(count)
    }
  }
}

func trendSummary(_ samples: [Double?]) -> String {
  let values = samples.compactMap { $0 }
  guard let current = samples.last ?? nil, let first = values.first, let peak = values.max() else {
    return "Unavailable"
  }
  return
    "Current \(percent(current)), started at \(percent(first)), peak \(percent(peak)) over \(values.count) readings"
}

struct Performance: View {
  let history: CoreHistory
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if history.kinds.isEmpty {
          Text("Core counters unavailable").foregroundStyle(Color.supportingText)
        }
        ForEach(CoreKind.allCases, id: \.self) { kind in
          let ids = history.kinds.indices.filter { history.kinds[$0] == kind }
          if !ids.isEmpty {
            let points = history.average(kind)
            HStack(spacing: 24) {
              VStack(alignment: .leading, spacing: 7) {
                Label(
                  "\(kind.rawValue) cores", systemImage: kind == .efficiency ? "leaf.fill" : "cpu"
                )
                .font(.headline).foregroundStyle(.primary)
                Text((points.last ?? nil).map(percent) ?? "—").font(
                  .system(size: 28, weight: .semibold, design: .rounded)
                ).monospacedDigit()
                Text("Average of \(ids.count) cores").foregroundStyle(Color.supportingText)
                Trend(points: points, color: kind.accent).frame(height: 48)
              }.frame(width: 204, alignment: .leading)
              Divider()
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 118, maximum: 180), spacing: 16)], spacing: 14
              ) {
                ForEach(ids, id: \.self) { i in
                  let value = history.samples.last?[i] ?? nil
                  VStack(spacing: 5) {
                    HStack {
                      Text("Core \(i)").foregroundStyle(Color.supportingText)
                      Spacer()
                      Text(value.map(percent) ?? "—").monospacedDigit()
                    }.font(.callout)
                    Trend(points: history.samples.map { $0[i] }, color: kind.accent).frame(
                      height: 34)
                  }.accessibilityElement(children: .ignore)
                    .accessibilityLabel("Core \(i), \(kind.rawValue)")
                    .accessibilityValue(trendSummary(history.samples.map { $0[i] }))
                }
              }
            }.padding(18).background(.background, in: RoundedRectangle(cornerRadius: 16))
          }
        }
        Text(
          "Each graph spans 0–100% over the last 60 samples. The whole Mac average counts each logical core equally."
        ).font(.caption).foregroundStyle(Color.supportingText)
      }
    }
  }
}

struct CPUBreakdown: View {
  let sample: Sample
  let gap: Double
  var body: some View {
    let measured = sample.rows.values.reduce(0) { $0 + $1.cpu }
    if sample.cpu != nil {
      HStack(spacing: 16) {
        Text("CPU").bold()
        Text("Measured  " + percent(measured))
        Text((gap >= 0 ? "Unattributed  " : "Sampling overlap  ") + percent(abs(gap)))
      }.font(.callout).monospacedDigit()
        .help(
          "Totals include all rows regardless of search. System activity, inaccessible processes and sampling timing can make process totals differ from the whole Mac."
        )
    }
  }
}
