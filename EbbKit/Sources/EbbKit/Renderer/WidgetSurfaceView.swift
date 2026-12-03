//
//  WidgetSurfaceView.swift
//  EbbKit
//
//  A surface as one widget draws it: everything that fits when it's the only
//  ebb widget, or its part of a medium-over-large stack (see WidgetSlot.swift).
//  The lock note is drawn in one place only: under the top's gates, or above
//  the first locked app.
//

import SwiftUI

public struct WidgetSurfaceView<CheckControl: View>: View {
  let surface: ResolvedSurface
  let slot: WidgetSlot
  let myApps: [AppList.App]
  let checkControl: (Check, Bool) -> CheckControl

  /// - Parameter surface: the whole resolved surface; this view takes `slot`'s part.
  public init(_ surface: ResolvedSurface, slot: WidgetSlot = .alone, myApps: [AppList.App] = [],
              @ViewBuilder checkControl: @escaping (Check, Bool) -> CheckControl) {
    self.surface = surface
    self.slot = slot
    self.myApps = myApps
    self.checkControl = checkControl
  }

  public var body: some View {
    let layout = surface.layout(myApps: myApps)
    let part = layout.surface(for: slot)
    let noteHere = slot == .alone ? surface.lock != nil : layout.lockNote == slot
    let noteUnderContent = slot == .top && noteHere && !part.root.map(\.containsApps).orFalse
    if part.isEmpty {
      // Nothing for this widget right now: just a blank widget.
      Color.clear
    } else {
      VStack(spacing: 4) {
        SurfaceView(part, myApps: myApps, checkControl: checkControl)
          .environment(\.ebbLockNoteWithApps, noteHere && !noteUnderContent)
        if noteUnderContent, let note = surface.lock?.note {
          LockNote(note)
        }
      }
    }
  }
}

extension WidgetSurfaceView where CheckControl == CheckMark {
  /// Read-only: marks show state but can't be tapped.
  public init(_ surface: ResolvedSurface, slot: WidgetSlot = .alone, myApps: [AppList.App] = []) {
    self.init(surface, slot: slot, myApps: myApps) { _, isDone in CheckMark(isDone: isDone) }
  }
}

private extension ResolvedNode {
  var containsApps: Bool {
    if case .column(let children, _) = content { return children.contains(where: \.isApps) }
    return isApps
  }
}

private extension Optional where Wrapped == Bool {
  var orFalse: Bool { self ?? false }
}
