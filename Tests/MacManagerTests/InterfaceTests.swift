import Foundation
import Testing

@testable import MacManager

@Test func compactColumnsStayUsable() {
  for width in [720, 800, 885, 1024, 1040, 1059, 1060, 1085, 1280] {
    for extra in ProcessColumn.allCases {
      let columns = ProcessColumn.visible(width: CGFloat(width), extra: extra)
      #expect(columns.contains(.cpu))
      #expect(columns.contains(.resident))
      #expect(columns.contains(extra))
      #expect(columns.contains(.performance) == columns.contains(.efficiency))
      #expect(columns.count == Set(columns).count)
      #expect(columns.reduce(0) { $0 + $1.columnWidth + 8 } <= CGFloat(width) - 315)
    }
  }
}

@Test func feedbackExplainsInvalidInput() {
  var draft = FeedbackDraft(title: "   ", details: "\n  ")
  #expect(draft.titleError != nil && draft.detailsError != nil)
  draft.title = "  " + String(repeating: "a", count: 200) + "  "
  #expect(draft.titleCount == 200 && draft.titleError == nil)
  draft.title += "b"
  #expect(draft.titleError != nil && !draft.valid)
}

@Test func historicalAverageMatchesPlottedDuration() {
  let points = [(0, 10, 1), (10, 30, 1), (100, 0, 2), (101, 60, 2)].map {
    HistoryPoint(
      date: Date(timeIntervalSince1970: Double($0.0)), value: Double($0.1), segment: $0.2)
  }
  #expect(points.timeAverage == 230.0 / 11)
  #expect(Array(points.prefix(1)).timeAverage == nil)
  #expect(points.adjacent(to: nil, direction: -1)?.value == 0)
  #expect(points.adjacent(to: points[2].date, direction: -1)?.value == 30)
  #expect(points.adjacent(to: points[2].date, direction: 1)?.value == 60)
  #expect(points.adjacent(to: points[0].date, direction: -1)?.value == 10)
}
@Test @MainActor func startupAndWarningSemantics() {
  let m = Monitor()
  #expect(m.statusText != "Live")
  #expect(Metric.memory.value(m.sample) == nil)
  m.sample = Sample(pressure: .critical, cpu: 95, memory: 1024, gpu: 20)
  for i in 0...12 { m.check.update(m.sample, at: Date(timeIntervalSince1970: Double(i))) }
  #expect(m.warningReasons.count == 2)
  #expect(DiagnosticKind.prioritized(check: m.check, pressure: .normal).first == .cpu)
  #expect(DiagnosticKind.prioritized(check: m.check, pressure: .critical).first == .memory)
  m.paused = true
  #expect(m.statusText == "Paused")
  #expect(trendSummary([nil, nil]) == "Unavailable")
  #expect(trendSummary([10, 50, 20]).contains("50%"))
}

@Test func arrowSelectionSkipsNotesAndClamps() {
  let row = Row(
    id: Identity(pid: 63, start: 1), parent: 1, name: "Test", cpu: 2, memory: 32, disk: Traffic(),
    network: Traffic())
  let items: [ActivityItem] = [
    .group(.apps, row, true), .note(.apps, "No results"), .process(row, 1),
  ]
  #expect(items.nextSelectable(after: nil, step: 1) == .group(.apps))
  #expect(items.nextSelectable(after: .group(.apps), step: 1) == .process(row.id))
  #expect(items.nextSelectable(after: .process(row.id), step: 1) == .process(row.id))
  #expect(items.nextSelectable(after: .process(row.id), step: -1) == .group(.apps))
  #expect(items.nextSelectable(after: .group(.system), step: 1) == .group(.apps))
  #expect([ActivityItem]().nextSelectable(after: nil, step: 1) == nil)
}
