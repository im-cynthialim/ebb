//
//  HabitsView.swift
//  dumbphone
//
//  The full grid: every habit's month as a calendar, with past months a swipe
//  of the arrows away. Tap a day to fix it (marks it done or not done).
//

import SwiftUI
import EbbKit

struct HabitsView: View {
  @Environment(\.ebbPalette) private var palette
  @Environment(\.dismiss) private var dismiss
  let model: HomeModel
  @State private var year: Int
  @State private var month: Int

  init(model: HomeModel) {
    self.model = model
    _year = State(initialValue: model.today.year)
    _month = State(initialValue: model.today.month)
  }

  private var isCurrentMonth: Bool { year == model.today.year && month == model.today.month }

  private var months: [HomeModel.HabitMonth] {
    guard let plan = EbbAppGroup.plan() else { return [] }
    return HomeModel.months(of: plan, year: year, month: month, today: model.today, log: model.log)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: EbbSpacing.large) {
        Button { dismiss() } label: {
          HStack(spacing: 4) {
            Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
            EbbText("home", style: .label, tone: .secondary)
          }
          .foregroundStyle(palette.secondary.color)
          .frame(minHeight: EbbSpacing.minTap)
        }
        HStack {
          EbbText("habits", style: .heading)
          Spacer()
          monthPicker
        }
        ForEach(months) { habit in
          HabitCalendar(habit: habit, year: year, month: month) { day, done in
            model.setHabit(habit.habit, on: day, done: done)
          }
          Hairline()
        }
        EbbText("Tap a day to fix it.", style: .caption, tone: .secondary)
      }
      .padding(EbbSpacing.screenPadding)
      .buttonStyle(.plain)
    }
    .background(palette.canvas.color)
    .toolbar(.hidden, for: .navigationBar)
  }

  private var monthPicker: some View {
    HStack(spacing: 4) {
      Button { step(-1) } label: {
        Image(systemName: "chevron.left").frame(width: 32, height: EbbSpacing.minTap)
      }
      .accessibilityLabel("Previous month")
      EbbText(LocalDate(year: year, month: month, day: 1)!.monthName(relativeTo: model.today),
              style: .label)
      Button { step(1) } label: {
        Image(systemName: "chevron.right").frame(width: 32, height: EbbSpacing.minTap)
      }
      .disabled(isCurrentMonth)
      .opacity(isCurrentMonth ? 0.3 : 1)
      .accessibilityLabel("Next month")
    }
    .foregroundStyle(palette.ink.color)
  }

  private func step(_ by: Int) {
    var m = month + by, y = year
    if m < 1 { m = 12; y -= 1 }
    if m > 12 { m = 1; y += 1 }
    year = y
    month = m
  }
}

/// One habit's month as a 7-column calendar, Monday first.
private struct HabitCalendar: View {
  @Environment(\.ebbPalette) private var palette
  let habit: HomeModel.HabitMonth
  let year: Int
  let month: Int
  let onSet: (LocalDate, Bool) -> Void

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

  private struct Cell {
    let id: String
    let day: Int
    let state: DotState?
  }

  /// Blanks before the 1st so it lands on its weekday, then every day.
  private var cells: [Cell] {
    (0..<leading).map { Cell(id: "blank-\($0)", day: 0, state: nil) }
      + habit.dots.enumerated().map { Cell(id: "day-\($0.offset + 1)", day: $0.offset + 1, state: $0.element) }
  }

  /// Blank cells before the 1st so it lands on its weekday.
  private var leading: Int {
    let first = LocalDate(year: year, month: month, day: 1)!
    return Weekday.allCases.firstIndex(of: first.weekday) ?? 0
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        EbbText(habit.name, style: .body)
        Spacer()
        EbbText("\(habit.doneCount)/\(habit.dots.count)", style: .caption, tone: .secondary)
      }
      LazyVGrid(columns: columns, spacing: 6) {
        // One list with distinct ids: blanks and days sharing plain numbers as
        // ids would collide and scramble the grid.
        ForEach(cells, id: \.id) { cell in
          if let state = cell.state {
            day(cell.day, state)
          } else {
            Color.clear.frame(height: 32)
          }
        }
      }
    }
  }

  @ViewBuilder private func day(_ number: Int, _ state: DotState) -> some View {
    let date = LocalDate(year: year, month: month, day: number)!
    let canFix = state != .upcoming
    Button {
      onSet(date, state != .done)
    } label: {
      ZStack {
        switch state {
        case .done: Circle().fill(palette.ink.color)
        case .missed: Circle().fill(palette.dotOff.color)
        case .today: Circle().strokeBorder(palette.ink.color, lineWidth: 1.5)
        case .upcoming: Circle().strokeBorder(palette.dotOff.color, lineWidth: 1)
        }
        Text("\(number)")
          .font(EbbTextStyle.caption.font)
          .foregroundStyle(state == .done ? palette.ground.color : palette.secondary.color)
      }
      .frame(width: 32, height: 32)
      .frame(maxWidth: .infinity)
    }
    .disabled(!canFix)
    .accessibilityLabel("\(habit.name), \(LocalDate(year: year, month: month, day: number)!.monthName(relativeTo: date)) \(number)")
    .accessibilityValue(state == .done ? "done" : state == .upcoming ? "upcoming" : "not done")
  }
}
