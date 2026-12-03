//
//  GateEditor.swift
//  dumbphone
//
//  The sheet under a lifted gate page: the gate's fields. Its heading, each
//  check's name and link, the days and hours it shows, and which apps stay
//  allowed while it locks. The lifted preview above follows every change; the
//  edit is saved when the sheet closes and synced to the relay for Instinct.
//
//  A `visible` rule that isn't just days and hours (say "until devo is done")
//  is shown as a sentence and kept as it is.
//

import SwiftUI
import EbbKit

struct GateEditor: View {
  @Environment(\.ebbPalette) private var palette
  /// The gate being edited, unsaved.
  @Binding var draft: Node
  /// Names of your apps, to allow or lock.
  var apps: [String]
  /// Why the last save failed, if it did.
  var error: String?
  var onDone: () -> Void

  @State private var schedule: GateSchedule?

  init(draft: Binding<Node>, apps: [String], error: String?, onDone: @escaping () -> Void) {
    _draft = draft
    self.apps = apps
    self.error = error
    self.onDone = onDone
    _schedule = State(initialValue: GateSchedule(draft.wrappedValue.visible))
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        EbbText(draft.checks.first?.title ?? "gate", style: .heading)
        Spacer()
        Button(action: onDone) {
          EbbText("done", style: .label)
            .frame(minHeight: EbbSpacing.minTap)
        }
        .buttonStyle(.plain)
        .disabled(!canSave)
        .opacity(canSave ? 1 : 0.4)
      }
      .padding(.horizontal, EbbSpacing.screenPadding)
      .padding(.top, 16)

      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          if let error {
            EbbText(error, style: .caption, tone: .secondary)
          }
          field("heading", text: gateBinding(\.eyebrowText))
          ForEach(checkIndexes, id: \.self) { index in
            checkFields(at: index)
          }
          scheduleSection
          if gate.locks != nil { allowedApps }
        }
        .padding(.horizontal, EbbSpacing.screenPadding)
        .padding(.vertical, 16)
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  // MARK: - The gate

  private var gate: Gate {
    guard case .gate(let gate) = draft.component else { preconditionFailure("Not a gate") }
    return gate
  }

  private func gateBinding<Value>(_ keyPath: WritableKeyPath<Gate, Value>) -> Binding<Value> {
    Binding {
      gate[keyPath: keyPath]
    } set: { value in
      var gate = gate
      gate[keyPath: keyPath] = value
      draft.component = .gate(gate)
    }
  }

  /// Positions of the gate's checks among its children.
  private var checkIndexes: [Int] {
    gate.children.indices.filter { if case .check = gate.children[$0].component { true } else { false } }
  }

  private func checkBinding<Value>(_ index: Int, _ keyPath: WritableKeyPath<Check, Value>) -> Binding<Value> {
    Binding {
      guard case .check(let check) = gate.children[index].component else { preconditionFailure() }
      return check[keyPath: keyPath]
    } set: { value in
      var gate = gate
      guard case .check(var check) = gate.children[index].component else { return }
      check[keyPath: keyPath] = value
      gate.children[index].component = .check(check)
      draft.component = .gate(gate)
    }
  }

  private func checkFields(at index: Int) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      field("check", text: checkBinding(index, \.title))
      HStack(alignment: .top, spacing: 10) {
        field("link text", text: checkBinding(index, \.linkLabel))
        field("opens", text: checkBinding(index, \.linkURL), prompt: "strava://")
      }
    }
  }

  private var canSave: Bool {
    let checksNamed = gate.children.allSatisfy { node in
      guard case .check(let check) = node.component else { return true }
      return !check.title.trimmingCharacters(in: .whitespaces).isEmpty
    }
    return checksNamed && (schedule?.isValid ?? true)
  }

  // MARK: - When it shows

  @ViewBuilder
  private var scheduleSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      EbbText("shows on", style: .caption, tone: .secondary)
      if let schedule {
        HStack(spacing: 6) {
          ForEach(Array(Weekday.allCases.enumerated()), id: \.element) { position, day in
            dayButton(day, letter: Array("MTWTFSS")[position], on: schedule.days.contains(day))
          }
        }
        timeWindow(schedule)
      } else if let visible = draft.visible {
        // Not just days and hours: shown, not edited.
        EbbText(visible.summary, style: .body)
      }
    }
  }

  private func setSchedule(_ new: GateSchedule) {
    schedule = new
    draft.visible = new.condition
  }

  private func dayButton(_ day: Weekday, letter: Character, on: Bool) -> some View {
    Button {
      guard var new = schedule else { return }
      if on { new.days.remove(day) } else { new.days.insert(day) }
      setSchedule(new)
    } label: {
      Text(String(letter))
        .font(EbbTextStyle.label.font)
        .foregroundStyle(on ? palette.ground.color : palette.ink.color.opacity(0.55))
        .frame(width: 38, height: 38)
        .background(Circle().fill(on ? palette.ink.color : .clear))
        .overlay(Circle().strokeBorder(on ? .clear : palette.hairline.color))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(day.rawValue)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  @ViewBuilder
  private func timeWindow(_ schedule: GateSchedule) -> some View {
    if let window = schedule.window {
      HStack(spacing: 8) {
        timePicker(window.from, isEnd: false) { setSchedule(GateSchedule(days: schedule.days, window: ($0, window.to))) }
        EbbText("to", style: .body, tone: .secondary)
        timePicker(window.to, isEnd: true) { setSchedule(GateSchedule(days: schedule.days, window: (window.from, $0))) }
        Spacer()
        Button { setSchedule(GateSchedule(days: schedule.days)) } label: {
          EbbText("all day", style: .caption, tone: .secondary)
            .frame(minHeight: EbbSpacing.minTap)
        }
        .buttonStyle(.plain)
      }
      if !schedule.isValid, !schedule.days.isEmpty {
        EbbText("The end has to be after the start.", style: .caption, tone: .secondary)
      }
    } else {
      Button {
        setSchedule(GateSchedule(days: schedule.days, window: (TimeOfDay(hour: 6, minute: 0)!, TimeOfDay(hour: 11, minute: 0)!)))
      } label: {
        EbbText("all day · set hours", style: .caption, tone: .secondary)
          .frame(minHeight: EbbSpacing.minTap)
      }
      .buttonStyle(.plain)
    }
  }

  /// A picker for a time of day. An end at 0:00 means midnight, the end of the day.
  private func timePicker(_ time: TimeOfDay, isEnd: Bool, set: @escaping (TimeOfDay) -> Void) -> some View {
    let calendar = Calendar.current
    let date = calendar.date(bySettingHour: time.hour % 24, minute: time.minute, second: 0, of: Date()) ?? Date()
    return DatePicker("", selection: Binding {
      date
    } set: { picked in
      let parts = calendar.dateComponents([.hour, .minute], from: picked)
      let new = TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0) ?? .startOfDay
      set(isEnd && new == .startOfDay ? .endOfDay : new)
    }, displayedComponents: .hourAndMinute)
    .labelsHidden()
    .datePickerStyle(.compact)
  }

  // MARK: - Allowed apps

  private var allowedApps: some View {
    let except = gate.locks?.except ?? []
    let names = apps + except.filter { name in !apps.contains { Self.same($0, name) } }
    return VStack(alignment: .leading, spacing: 10) {
      EbbText("allowed apps", style: .caption, tone: .secondary)
      FlowLayout(spacing: 6) {
        ForEach(names, id: \.self) { name in
          appChip(name, allowed: except.contains { Self.same($0, name) })
        }
      }
    }
  }

  private func appChip(_ name: String, allowed: Bool) -> some View {
    Button {
      var gate = gate
      var except = gate.locks?.except ?? []
      if allowed { except.removeAll { Self.same($0, name) } } else { except.append(name) }
      gate.locks = Gate.Lock(except: except)
      draft.component = .gate(gate)
    } label: {
      HStack(spacing: 6) {
        Image(systemName: allowed ? "lock.open" : "lock")
          .font(.system(size: 12, weight: .semibold))
        Text(name).font(EbbTextStyle.label.font)
      }
      .foregroundStyle(allowed ? palette.ink.color : palette.ink.color.opacity(0.4))
      .padding(.leading, 12)
      .padding(.trailing, 14)
      .frame(minHeight: 36)
      .background(Capsule().fill(allowed ? .clear : palette.hairline.color.opacity(0.5)))
      .overlay(Capsule().strokeBorder(allowed ? palette.ink.color : palette.hairline.color,
                                      lineWidth: allowed ? 1.5 : 1))
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(name), \(allowed ? "allowed" : "locked")")
  }

  private static func same(_ a: String, _ b: String) -> Bool {
    a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
  }

  // MARK: - Fields

  private func field(_ label: String, text: Binding<String>, prompt: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      EbbText(label, style: .caption, tone: .secondary)
      TextField(prompt ?? label, text: text)
        .font(EbbTextStyle.body.font)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.hairline.color))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - Field helpers

private extension Gate {
  var eyebrowText: String {
    get { eyebrow ?? "" }
    set { eyebrow = newValue.isEmpty ? nil : newValue }
  }
}

private extension Check {
  /// The link's text; clearing both text and address removes the link.
  var linkLabel: String {
    get { link?.label ?? "" }
    set { setLink(label: newValue, url: link?.url ?? "") }
  }

  var linkURL: String {
    get { link?.url ?? "" }
    set { setLink(label: link?.label ?? "", url: newValue) }
  }

  mutating func setLink(label: String, url: String) {
    link = label.isEmpty && url.isEmpty ? nil : LinkItem(label: label, url: url)
  }
}

/// Lays chips out in rows, wrapping when a row is full.
private struct FlowLayout: Layout {
  var spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = arrange(subviews, width: proposal.width ?? .infinity)
    let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
    return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in arrange(subviews, width: bounds.width) {
      var x = bounds.minX
      for index in row.items {
        let size = subviews[index].sizeThatFits(.unspecified)
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
        x += size.width + spacing
      }
      y += row.height + spacing
    }
  }

  private func arrange(_ subviews: Subviews, width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
    var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
    var current: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
    for index in subviews.indices {
      let size = subviews[index].sizeThatFits(.unspecified)
      let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
      if needed > width, !current.items.isEmpty {
        rows.append(current)
        current = ([index], size.width, size.height)
      } else {
        current = (current.items + [index], needed, max(current.height, size.height))
      }
    }
    if !current.items.isEmpty { rows.append(current) }
    return rows
  }
}
