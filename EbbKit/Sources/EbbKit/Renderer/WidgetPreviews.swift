//
//  WidgetPreviews.swift
//  EbbKit
//
//  Every widget layout at a glance, for checking by eye in Xcode: the single
//  large widget, then the medium-over-large stack at moments through a Monday.
//  Uses the app's starter plan. Open EbbKit/Package.swift to see the canvas
//  (widget extensions only preview one widget at a time).
//

#if DEBUG
import SwiftUI

private enum PreviewPlan {
  static let apps = ["bible", "spotify", "messages", "mail", "photos", "maps"]
    .map { AppList.App(name: $0, url: "\($0)://") }

  static let plan = try! EbbDocument.decodeValidated(from: Data(json.utf8))

  static func surface(_ time: String, _ signals: Set<String> = []) -> ResolvedSurface {
    let monday = LocalDate("2026-11-30")!
    let log = SignalLog([monday: signals, monday.adding(days: -1): ["gym", "devo"]])
    return plan.resolve(\.widget, in: DayContext(date: monday, time: TimeOfDay(time)!, weekday: .mon, log: log))
      .hidingDoneGates()
  }

  static let json = #"""
{
  "version": 1,
  "habits": {
    "devo": {
      "countsWhen": "devo"
    },
    "gym": {
      "name": "gym",
      "countsWhen": {
        "any": [
          "gym",
          "rest"
        ]
      }
    },
    "read": {
      "countsWhen": {
        "signal": "read"
      }
    }
  },
  "surfaces": {
    "widget": {
      "type": "Column",
      "children": [
        {
          "type": "Gate",
          "id": "morning",
          "visible": {
            "all": [
              {
                "between": [
                  "05:00",
                  "24:00"
                ]
              },
              {
                "not": "devo"
              }
            ]
          },
          "locks": {
            "except": [
              "bible"
            ]
          },
          "children": [
            {
              "type": "Check",
              "title": "devo",
              "signal": "devo",
              "link": {
                "label": "open bible",
                "url": "youversion://"
              }
            }
          ]
        },
        {
          "type": "Gate",
          "id": "workout",
          "visible": {
            "all": [
              {
                "between": [
                  "17:00",
                  "21:00"
                ]
              },
              {
                "days": [
                  "mon",
                  "tue",
                  "wed",
                  "thu",
                  "fri"
                ]
              }
            ]
          },
          "eyebrow": "Workout",
          "locks": {
            "except": [
              "spotify"
            ]
          },
          "children": [
            {
              "type": "Check",
              "title": "gym",
              "signal": "gym",
              "detail": "push day",
              "link": {
                "label": "open hevy",
                "url": "hevy://"
              }
            },
            {
              "type": "DotTracker",
              "habit": "gym",
              "showStreak": true
            }
          ]
        },
        {
          "type": "AppList",
          "apps": "mine"
        },
        {
          "type": "Text",
          "style": "caption",
          "text": "Do the boring work.",
          "visible": {
            "not": {
              "between": [
                "17:00",
                "21:00"
              ]
            }
          }
        }
      ]
    },
    "home": {
      "type": "Column",
      "spacing": "large",
      "children": [
        {
          "type": "Text",
          "style": "eyebrow",
          "text": "THIS MONTH"
        },
        {
          "type": "DotTracker",
          "habit": "devo"
        },
        {
          "type": "DotTracker",
          "habit": "gym"
        },
        {
          "type": "DotTracker",
          "habit": "read"
        },
        {
          "type": "Divider"
        },
        {
          "type": "AppList",
          "apps": [
            {
              "name": "bible",
              "url": "youversion://"
            },
            {
              "name": "hevy",
              "url": "hevy://"
            }
          ]
        }
      ]
    }
  }
}
"""#
}

private struct PreviewWidget: View {
  @Environment(\.ebbPalette) private var palette
  let surface: ResolvedSurface
  let slot: WidgetSlot
  let height: CGFloat

  var body: some View {
    WidgetSurfaceView(surface, slot: slot, myApps: PreviewPlan.apps)
      .padding(16)
      .frame(width: 338, height: height)
      .background(palette.ground.color, in: RoundedRectangle(cornerRadius: EbbRadius.surface, style: .continuous))
      .clipped()
  }
}

private struct PreviewColumn<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      EbbText(title, style: .caption, tone: .secondary)
      content
    }
  }
}

private struct WidgetLayouts: View {
  @Environment(\.ebbPalette) private var palette
  let moments: [(String, Set<String>)] = [("07:00", []), ("17:30", []), ("12:00", ["devo"]), ("17:30", ["devo", "gym"])]

  var body: some View {
    ScrollView([.horizontal, .vertical]) {
      HStack(alignment: .top, spacing: 28) {
        PreviewColumn(title: "alone · 07:00") {
          PreviewWidget(surface: PreviewPlan.surface("07:00"), slot: .alone, height: 354)
        }
        ForEach(Array(moments.enumerated()), id: \.offset) { _, moment in
          let surface = PreviewPlan.surface(moment.0, moment.1)
          PreviewColumn(title: "stack · \(moment.0)\(moment.1.isEmpty ? "" : " · " + moment.1.sorted().joined(separator: ", "))") {
            PreviewWidget(surface: surface, slot: .top, height: 158)
            PreviewWidget(surface: surface, slot: .bottom, height: 354)
          }
        }
      }
      .padding(24)
    }
    .background(palette.canvas.color)
  }
}

#Preview("stack · layouts", traits: .fixedLayout(width: 1900, height: 680)) {
  WidgetLayouts().ebbTheme().environment(\.ebbLinksEnabled, false)
}

#Preview("stack · layouts dark", traits: .fixedLayout(width: 1900, height: 680)) {
  WidgetLayouts().ebbTheme().environment(\.ebbLinksEnabled, false).environment(\.colorScheme, .dark)
}
#endif
