//
//  SettingsView.swift
//  Inès
//
//  The settings window's views: a sidebar of places Inès shows up (the lock
//  screen, the desktop, the menu bar), the chosen one's title for the
//  toolbar, and its settings, each led by a live preview. Coloured tiles as
//  System Settings draws them (after BadgeIcon's "prominent" style: a
//  white glyph on a softly lit colour), native grouped rows, nothing more.
//

import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, lockScreen, desktop, menuBar, discord, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .lockScreen: "Lock Screen"
        case .desktop: "Desktop"
        case .menuBar: "Menu Bar"
        case .discord: "Discord"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .lockScreen: "lock.fill"
        case .desktop: "menubar.dock.rectangle"
        case .menuBar: "menubar.rectangle"
        case .discord: "DiscordMark"
        case .about: "info.circle.fill"
        }
    }

    /// The tile's icon: an SF Symbol, or Discord's mark from the asset catalog.
    var icon: Image {
        self == .discord ? Image(symbol) : Image(systemName: symbol)
    }

    /// The tile's colour (lit from the top by `Color.gradient`): System
    /// Settings' own hues, and Discord's blurple for Discord.
    var color: Color {
        switch self {
        case .general: Color(red: 0.56, green: 0.56, blue: 0.58)
        case .lockScreen: Color(red: 0.0, green: 0.48, blue: 1.0)
        case .desktop: Color(red: 0.69, green: 0.32, blue: 0.87)
        case .menuBar: Color(red: 1.0, green: 0.58, blue: 0.0)
        case .discord: DiscordStyle.blurple
        case .about: Color(red: 0.56, green: 0.56, blue: 0.58)
        }
    }

    /// The glyph's share of the tile: SF Symbols' boxes differ in shape, so
    /// each is set to look the same weight.
    var glyphScale: CGFloat {
        switch self {
        case .general, .about: 0.66
        case .lockScreen: 0.56
        case .desktop, .menuBar: 0.64
        case .discord: 0.64
        }
    }

    /// The sidebar's groups, each under its heading (none for the first).
    static let groups: [(heading: String?, panes: [SettingsPane])] = [
        (nil, [.general]),
        ("Interfaces", [.lockScreen, .desktop, .menuBar]),
        ("Integrations", [.discord]),
        ("Inès", [.about]),
    ]
}

/// Which pane is up, shared by the sidebar, the title in the toolbar and the
/// detail (each is its own view, see `SettingsWindowController`).
@Observable
final class SettingsModel {
    /// The last one open (set as a default value, not in an initialiser:
    /// `@Observable` and `didSet` don't mix there).
    var pane: SettingsPane = SettingsModel.savedPane {
        didSet { UserDefaults.standard.set(pane.rawValue, forKey: Self.paneKey) }
    }

    private static let paneKey = "settingsPane"

    private static var savedPane: SettingsPane {
        UserDefaults.standard.string(forKey: paneKey).flatMap(SettingsPane.init) ?? .general
    }
}

enum SettingsLayout {
    static let size = CGSize(width: 720, height: 580)
    static let minSize = CGSize(width: 640, height: 460)
    static let sidebarWidth: CGFloat = 214
}

struct SettingsSidebar: View {
    let model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(SettingsPane.groups.indices, id: \.self) { index in
                    let group = SettingsPane.groups[index]
                    VStack(alignment: .leading, spacing: 2) {
                        if let heading = group.heading {
                            Text(heading)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 4)
                        }
                        ForEach(group.panes) { item in
                            SidebarRow(pane: item, isSelected: model.pane == item) { model.pane = item }
                        }
                    }
                }
            }
            .padding(.top, 8)

            Spacer(minLength: 0)

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit Inès", systemImage: "power")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SettingsDetail: View {
    let service: NowPlayingService
    let lyrics: LyricsController
    let discord: DiscordController
    let model: SettingsModel

    /// The pane's form has scrolled up under the toolbar.
    @State private var isScrolled = false

    var body: some View {
        Group {
            switch model.pane {
            case .general: GeneralPane(service: service)
            case .lockScreen: LockScreenPane(service: service, lyrics: lyrics)
            case .desktop: DesktopPane(service: service)
            case .menuBar: MenuBarPane(service: service)
            case .discord: DiscordPane(service: service, discord: discord)
            case .about: AboutPane()
            }
        }
        .id(model.pane)
        .transition(.opacity)
        .animation(.smooth(duration: 0.2), value: model.pane)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 1
        } action: { _, scrolled in
            isScrolled = scrolled
        }
        .onChange(of: model.pane) { isScrolled = false }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { ToolbarBlur(isVisible: isScrolled) }
        .onAppear { service.refreshAll() }
    }
}

/// A clear blur under the toolbar, there once the form scrolls beneath it:
/// full strength behind the toolbar, easing out just below it, so rows go
/// soft as they slide under the pane's title. No tint, no material: the
/// window stays as it is, only out of focus.
private struct ToolbarBlur: View {
    let isVisible: Bool

    private let fade: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top
            let height = top + fade
            VariableBlur(radius: 7, edge: .top, hold: top / height * 0.85)
                .frame(width: geo.size.width, height: height)
                .offset(y: -top)
        }
        .opacity(isVisible ? 1 : 0)
        .animation(.smooth(duration: 0.3), value: isVisible)
        .allowsHitTesting(false)
    }
}

// MARK: - Pieces

/// A badge as System Settings draws one: the pane's colour, lit from the
/// top, and its glyph in white, fitted to the tile.
struct PaneTile: View {
    let pane: SettingsPane
    var size: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        shape
            .fill(pane.color.gradient)
            .overlay { shape.strokeBorder(.black.opacity(0.08), lineWidth: 0.5) }
            .overlay {
                pane.icon
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
                    .frame(width: size * pane.glyphScale, height: size * pane.glyphScale)
            }
            .frame(width: size, height: size)
    }
}

private struct SidebarRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                PaneTile(pane: pane)
                Text(pane.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.primary.opacity(isSelected ? 0.08 : isHovered ? 0.035 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.smooth(duration: 0.15), value: isHovered)
    }
}

/// The pane's title, in the toolbar over the detail. Drawn in a frame of
/// fixed width, pinned to its leading edge: the toolbar item then never
/// resizes as the title's length changes, so the tile stays put instead of
/// sliding left and right while the new title fades in.
struct PaneHeader: View {
    let model: SettingsModel

    var body: some View {
        HStack(spacing: 9) {
            PaneTile(pane: model.pane, size: 24)
            Text(model.pane.title)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.numericText())
        }
        .animation(.smooth(duration: 0.2), value: model.pane)
        .frame(width: 240, alignment: .leading)
        .fixedSize()
        .padding(.leading, 6)
    }
}

/// A pane's live preview, at the top of its form.
struct PanePreview<Content: View>: View {
    var height: CGFloat = 200
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
            }
            .padding(.bottom, 6)
            .textCase(nil)
    }
}

/// A switch with a line of explanation under its name.
struct SettingToggle: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
            if let detail {
                Text(detail)
                    .contentTransition(.numericText())
            }
        }
        .toggleStyle(.switch)
    }
}
