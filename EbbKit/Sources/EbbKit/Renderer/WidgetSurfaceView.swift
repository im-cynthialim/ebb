//
//  WidgetSurfaceView.swift
//  EbbKit
//
//  A surface as one widget draws it: the whole thing when it's the only ebb
//  widget, or its part of a medium-over-large stack. In a stack the top is
//  blank when nothing's due, and the lock note sits under the top's content
//  instead of above the apps below, so the pair reads as one widget.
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
    let part = surface.slot(slot)
    let noteSlot = surface.lockNoteSlot()
    if slot == .top && part.isEmpty {
      // The top of the stack with nothing due is just a blank widget.
      Color.clear
    } else {
      VStack(spacing: 4) {
        SurfaceView(part, myApps: myApps, checkControl: checkControl)
          .environment(\.ebbLockNoteWithApps, !(slot == .bottom && noteSlot == .top))
        if slot == .top, noteSlot == .top, let note = surface.lock?.note {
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
