//
//  Timeline.swift
//  EbbKit
//
//  When the widget has to redraw without anything happening: at every time a
//  `between` window opens or closes, and at midnight (new day, new dots).
//  Ticks don't need to be scheduled; they reload the widget themselves.
//

import Foundation

extension EbbDocument {
  /// Every time of day where some condition in the document could flip.
  public var timeEdges: Set<TimeOfDay> {
    var edges: Set<TimeOfDay> = []
    for (_, root) in surfaces.all {
      collectEdges(root, into: &edges)
    }
    return edges
  }

  private func collectEdges(_ node: Node, into edges: inout Set<TimeOfDay>) {
    if let visible = node.visible { edges.formUnion(visible.timeEdges) }
    for child in node.component.children { collectEdges(child, into: &edges) }
  }

  /// The moments after `start` and up to `horizon` when the widget should redraw,
  /// in order. Always includes each midnight in that range.
  public func redrawDates(after start: Date, until horizon: Date, calendar: Calendar = .current) -> [Date] {
    var dates: Set<Date> = []
    var dayStart = calendar.startOfDay(for: start)
    let edges = timeEdges
    while dayStart <= horizon {
      dates.insert(dayStart)
      for edge in edges {
        // "24:00" is the next midnight, which the loop already adds.
        guard edge != .endOfDay,
              let date = calendar.date(bySettingHour: edge.hour, minute: edge.minute, second: 0, of: dayStart)
        else { continue }
        dates.insert(date)
      }
      dayStart = calendar.date(byAdding: .day, value: 1, to: dayStart)!
    }
    return dates.filter { $0 > start && $0 <= horizon }.sorted()
  }
}
