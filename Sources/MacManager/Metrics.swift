import SwiftUI

extension Color {
  static let supportingText = Color.primary.opacity(0.76)
}

func bytes(_ value: Double, memory: Bool = false) -> String {
  if value == 0 { return "0 B" }
  let base = memory ? 1024.0 : 1000.0
  var amount = value
  for unit in ["B", "KB", "MB", "GB", "TB"] {
    if amount < base || unit == "TB" {
      return amount.formatted(
        .number.precision(
          .fractionLength(
            (amount < 10 || (memory && unit == "GB" && amount.rounded() != amount)) && amount > 0
              && unit != "B" ? 1 : 0))) + " "
        + unit
    }
    amount /= base
  }
  return "—"
}
func percent(_ value: Double) -> String {
  if value == 0 { return "0%" }
  if value > 0 && value < 0.05 { return "<0.1%" }
  return value.formatted(.number.precision(.fractionLength(0...1))) + "%"
}

enum Metric: String, CaseIterable, Identifiable {
  case cpu = "CPU"
  case memory = "Memory"
  case disk = "Disk"
  case network = "Network"
  case gpu = "GPU"
  var id: Self { self }
  var color: Color {
    switch self {
    case .cpu: .blue
    case .memory: .purple
    case .disk: .orange
    case .network: .teal
    case .gpu: .pink
    }
  }
  var symbol: String {
    switch self {
    case .cpu: "cpu"
    case .memory: "memorychip"
    case .disk: "internaldrive"
    case .network: "arrow.up.arrow.down"
    case .gpu: "square.3.layers.3d"
    }
  }
  var rate: Bool { self == .disk || self == .network }
  func value(_ s: Sample) -> Double? {
    switch self {
    case .cpu: s.cpu
    case .memory: s.memory > 0 ? min(100, s.memory * 100 / ram) : nil
    case .disk: s.cpu == nil ? nil : s.disk.total
    case .network: s.network?.total
    case .gpu: s.gpu
    }
  }
  func subtitle(_ s: Sample) -> String {
    switch self {
    case .cpu: "Across \(cores) logical cores"
    case .memory:
      s.memory == 0
        ? "Reading RAM…" : "\(bytes(s.memory, memory: true)) of \(bytes(ram, memory: true)) RAM"
    case .disk: "Read + write"
    case .network: "Download + upload"
    case .gpu: "Whole Mac"
    }
  }
  func detail(_ s: Sample) -> String {
    switch self {
    case .cpu:
      "100% means every core is busy. One fully busy core uses \(percent(100/Double(cores))) of your Mac."
    case .memory:
      s.memory == 0
        ? "Waiting for memory readings…"
        : "Compressed in RAM  \(bytes(s.compressed,memory:true))    •    Swap on disk  \(s.swap.map{bytes($0,memory:true)} ?? "—")\nRAM (RSS) counts shared pages in each process. Footprint can include compressed pages at their original size."
    case .disk:
      s.cpu == nil
        ? "Waiting for disk readings…"
        : "Read  \(bytes(s.disk.incoming))/s     Write  \(bytes(s.disk.outgoing))/s     •     I/O attributed to visible processes"
    case .network:
      s.network.map {
        "Download  \(bytes($0.incoming))/s     Upload  \(bytes($0.outgoing))/s     •     Traffic attributed to visible processes"
      } ?? "Network counters unavailable"
    case .gpu:
      "Rows estimate GPU use from Metal queue time. Overlapping work and system activity can cause totals to differ."
    }
  }
}

struct Trend: View {
  let points: [Double?]
  let color: Color
  let rate: Bool
  init(points: [Double?], metric: Metric) {
    self.points = points
    color = metric.color
    rate = metric.rate
  }
  init(points: [Double?], color: Color) {
    self.points = points
    self.color = color
    rate = false
  }
  var body: some View {
    Canvas { context, size in
      let top = rate ? max(1, (points.compactMap { $0 }.max() ?? 0) * 1.15) : 100
      let step = size.width / 59
      for segment in points.enumerated().split(whereSeparator: { $0.element == nil }) {
        var path = Path()
        for (index, value) in segment {
          let p = CGPoint(
            x: size.width - Double(points.count - 1 - index) * step,
            y: 2 + (size.height - 4) * (1 - (value ?? 0) / top))
          if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
        }
        guard let end = path.currentPoint, let first = segment.first else { continue }
        var fill = path
        fill.addLine(to: CGPoint(x: end.x, y: size.height))
        fill.addLine(
          to: CGPoint(
            x: size.width - Double(points.count - 1 - first.offset) * step, y: size.height))
        context.fill(
          fill,
          with: .linearGradient(
            Gradient(colors: [color.opacity(0.35), color.opacity(0.04)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        context.stroke(path, with: .color(color), lineWidth: 1.8)
        context.fill(
          Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)),
          with: .color(color))
      }
    }.accessibilityHidden(true)
  }
}

struct Tile: View {
  let metric: Metric
  let sample: Sample
  let history: [Double?]
  let expanded: Bool
  var compact = false
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Image(systemName: metric.symbol).foregroundStyle(metric.color).accessibilityHidden(true)
        Text(metric.rawValue).foregroundStyle(.primary)
      }.font(.headline)
      Text(metric.value(sample).map { metric.rate ? bytes($0) + "/s" : percent($0) } ?? "—")
        .font(.system(size: compact ? 19 : 24, weight: .semibold, design: .rounded))
        .monospacedDigit()
      if !compact {
        Text(metric.subtitle(sample)).font(.caption).foregroundStyle(Color.supportingText)
      }
      Trend(points: history, metric: metric).frame(height: compact ? 23 : 38).padding(.top, 4)
    }.lineLimit(1).minimumScaleFactor(0.85).padding(compact ? 9 : 14)
      .background(.background, in: RoundedRectangle(cornerRadius: 16))
      .overlay(
        RoundedRectangle(cornerRadius: 16).stroke(
          expanded ? metric.color : Color.primary.opacity(0.09), lineWidth: expanded ? 2 : 1)
      )
      .contentShape(Rectangle())
  }
}

struct RAMSummary: View {
  let sample: Sample

  var body: some View {
    let segments: [(String, Double, Color)] = [
      ("App memory", max(0, sample.memory - sample.wired - sample.compressed), .purple),
      ("Wired", sample.wired, .orange),
      ("Compressed", sample.compressed, .teal),
      ("Available", max(0, ram - sample.memory), .secondary),
    ]
    VStack(spacing: 6) {
      GeometryReader { proxy in
        HStack(spacing: 0) {
          ForEach(segments.indices, id: \.self) { i in
            segments[i].2.frame(width: proxy.size.width * segments[i].1 / ram)
          }
        }.clipShape(Capsule())
      }.frame(height: 9)
      HStack(spacing: 12) {
        ForEach(segments.indices, id: \.self) { i in
          let segment = segments[i]
          HStack(spacing: 5) {
            Circle().fill(segment.2).frame(width: 8, height: 8)
            Text(segment.0)
            Text(bytes(segment.1, memory: true)).bold().monospacedDigit()
          }
        }
      }
    }.help(
      "Estimated physical memory breakdown. Available includes reclaimable caches. Swap is on disk and is excluded from the bar."
    )
  }
}
