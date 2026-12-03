//
//  AppEditor.swift
//  dumbphone
//
//  The sheet that comes up under the lifted widget mirror: your apps in
//  widget order (tap to rename, press and drag to move, swipe to delete) and adding more
//  from the catalogue or as a custom link. Every change saves at once, so the
//  mirror above and the widget follow along.
//

import SwiftUI
import EbbKit

struct AppEditor: View {
  @Environment(\.ebbPalette) private var palette
  @Binding var apps: [AppInfo]
  /// How many apps fit on the widgets; ones past it are greyed.
  var limit: Int
  /// Called after every change, to save and refresh.
  var onChange: () -> Void
  var onDone: () -> Void

  @State private var adding = false
  /// The app being renamed, if any.
  @State private var renaming: UUID?
  @FocusState private var nameFocused: Bool
  @State private var originalName: String?
  @State private var search = ""
  @State private var customName = ""
  @State private var customLink = ""

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 20) {
        EbbText(adding ? "add an app" : "my apps", style: .heading)
        Spacer()
        if !adding {
          // Up here so it's one tap away however long the list gets.
          Button { adding = true } label: {
            Image(systemName: "plus")
              .font(.system(size: 17, weight: .semibold))
              .foregroundStyle(palette.ink.color)
              .frame(width: EbbSpacing.minTap, height: EbbSpacing.minTap)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Add an app")
        }
        Button {
          finishRenaming()
          if adding { adding = false } else { onDone() }
        } label: {
          EbbText(adding ? "back" : "done", style: .label)
            .frame(minHeight: EbbSpacing.minTap)
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, EbbSpacing.screenPadding)
      .padding(.top, 16)

      if adding { addList } else { appList }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    // Closing the sheet mid-rename keeps the new name.
    .onDisappear { finishRenaming() }
  }

  // MARK: - Your apps

  private var appList: some View {
    List {
      ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
        Group {
          if renaming == app.id {
            TextField("name", text: $apps[index].name)
              .font(EbbTextStyle.body.font)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .focused($nameFocused)
              .submitLabel(.done)
              .onSubmit { finishRenaming() }
          } else {
            EbbText(app.name, style: .body, tone: index < limit ? .primary : .muted)
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
              .onTapGesture { startRenaming(app.id) }
          }
        }
        .frame(minHeight: 36, alignment: .leading)
        .listRowBackground(palette.ground.color)
        .listRowSeparatorTint(palette.hairline.color)
      }
      .onMove { from, to in
        apps.move(fromOffsets: from, toOffset: to)
        onChange()
      }
      .onDelete { offsets in
        apps.remove(atOffsets: offsets)
        onChange()
      }

      if apps.count > limit {
        EbbText("Only the first \(limit) fit on your widgets. Drag the ones you want higher.",
                style: .caption, tone: .secondary)
          .listRowBackground(palette.ground.color)
          .listRowSeparator(.hidden)
      }
      if apps.count > 1 {
        EbbText("Tap to rename. Hold and drag to reorder. Swipe left to remove.", style: .caption, tone: .secondary)
          .listRowBackground(palette.ground.color)
          .listRowSeparator(.hidden)
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
  }

  // MARK: - Adding

  private var catalog: [AppInfo] {
    availableApps.filter { candidate in
      !apps.contains { $0.name.caseInsensitiveCompare(candidate.name) == .orderedSame }
        && (search.isEmpty || candidate.name.localizedCaseInsensitiveContains(search))
    }
  }

  private var addList: some View {
    List {
      field("search apps", text: $search)
        .listRowBackground(palette.ground.color)
        .listRowSeparator(.hidden)

      ForEach(catalog) { app in
        Button { add(AppInfo(name: app.name.lowercased(), urlScheme: app.urlScheme)) } label: {
          EbbText(app.name.lowercased(), style: .body)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(palette.ground.color)
        .listRowSeparatorTint(palette.hairline.color)
      }

      VStack(alignment: .leading, spacing: 8) {
        EbbText("Or any app, by its link", style: .caption, tone: .secondary)
        field("name, e.g. hevy", text: $customName)
        field("link, e.g. hevy://", text: $customLink)
        Button {
          add(AppInfo(name: customName.trimmingCharacters(in: .whitespaces),
                      urlScheme: customLink.trimmingCharacters(in: .whitespaces)))
          customName = ""
          customLink = ""
        } label: {
          EbbText("add", style: .label)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.ink.color.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .disabled(customName.isEmpty || customLink.isEmpty)
        .opacity(customName.isEmpty || customLink.isEmpty ? 0.4 : 1)
      }
      .padding(.top, 12)
      .listRowBackground(palette.ground.color)
      .listRowSeparator(.hidden)
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
  }

  private func field(_ prompt: String, text: Binding<String>) -> some View {
    TextField(prompt, text: text)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .font(EbbTextStyle.body.font)
      .padding(10)
      .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.hairline.color))
  }

  private func startRenaming(_ id: UUID) {
    finishRenaming()
    originalName = apps.first { $0.id == id }?.name
    renaming = id
    nameFocused = true
  }

  /// Saves the new name; an emptied name goes back to what it was.
  private func finishRenaming() {
    guard let id = renaming, let index = apps.firstIndex(where: { $0.id == id }) else { return }
    let trimmed = apps[index].name.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty, let original = originalName { apps[index].name = original } else { apps[index].name = trimmed }
    renaming = nil
    nameFocused = false
    onChange()
  }

  private func add(_ app: AppInfo) {
    apps.append(app)
    onChange()
    adding = false
    search = ""
  }
}
