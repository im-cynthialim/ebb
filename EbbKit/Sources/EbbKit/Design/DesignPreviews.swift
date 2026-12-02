//
//  DesignPreviews.swift
//  EbbKit
//
//  Every piece on one screen, light and dark, for checking by eye in Xcode.
//  Hand-written values only; the real widget comes from the renderer.
//

#if DEBUG
import SwiftUI

private struct DesignGallery: View {
  @Environment(\.ebbPalette) private var palette

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: EbbSpacing.large) {
        EbbText("ebb", style: .display)

        SurfaceCard {
          VStack(spacing: EbbSpacing.small) {
            GateCard(eyebrow: "Morning routine · first") {
              CheckRow(title: "devo", detail: "open bible", detailURL: URL(string: "youversion://")!,
                       isDone: false)
            }
            VStack(spacing: 8) {
              LockNote("Unlocks after routine")
              AppName("spotify", isLocked: true)
              AppName("messages", isLocked: true)
            }
            .frame(maxWidth: .infinity, minHeight: 140)
          }
        }

        SurfaceCard {
          GateCard(eyebrow: "Workout · first · 1 of 2") {
            CheckRow(title: "Push", detail: "push day in hevy", detailURL: URL(string: "hevy://")!,
                     isDone: true)
            Hairline().padding(.trailing, 10)
            CheckRow(title: "Run", detail: "half plan",
                     detailURL: URL(string: "https://www.nike.com/pdf/Nike-Run-Club-Half-Marathon-Training-Plan-Audio-Guided-Runs.pdf")!,
                     isDone: false)
            DotStrip(Self.marks(done: [1, 2, 4, 5, 8, 9], today: 10, days: 31))
          }
        }

        SurfaceCard {
          VStack(spacing: 10) {
            AppName("calendar")
            AppName("spotify")
            AppName("messages")
            EbbText("[today's line]", style: .caption, tone: .secondary)
          }
        }

        VStack(alignment: .leading, spacing: 2) {
          HStack {
            EbbText("habits", style: .heading)
            Spacer()
            EbbText("november · full grid", style: .label, tone: .secondary, trailingSymbol: "arrow.right")
          }
          HabitRow(name: "devo", marks: Self.marks(done: [1, 2, 3, 5, 6, 9, 12, 13, 20, 21, 22], today: 30, days: 30),
                   count: "11/30")
          HabitRow(name: "gym", marks: Self.marks(done: [2, 4, 7, 9, 11, 14], today: 30, days: 30),
                   count: "6/30")
          Hairline()
          IndexRow("my apps", detail: "6 on the widget")
          Hairline()
          IndexRow("settings", detail: "synced 2 min ago")
        }

        VStack(alignment: .leading, spacing: 4) {
          ForEach(EbbTextStyle.allCases, id: \.self) { style in
            EbbText("\(style)", style: style)
          }
          CheckRow(title: "read", size: .compact, isDone: false)
          CheckRow(title: "devo", size: .compact, isDone: true)
        }
      }
      .padding(EbbSpacing.screenPadding)
    }
    .background(palette.canvas.color)
  }

  static func marks(done: Set<Int>, today: Int, days: Int) -> [DotMark] {
    (1...days).map { day in
      if done.contains(day) { return .filled }
      if day == today { return .current }
      return day < today ? .empty : .upcoming
    }
  }
}

#Preview("Light") {
  DesignGallery().ebbTheme().environment(\.colorScheme, .light)
}

#Preview("Dark") {
  DesignGallery().ebbTheme().environment(\.colorScheme, .dark)
}
#endif
