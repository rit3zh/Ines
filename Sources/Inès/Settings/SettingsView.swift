//
//  SettingsView.swift
//  Inès
//
//  The settings window's views: a sidebar of places Inès shows up (the lock
//  screen, the desktop, the menu bar), the chosen one's title for the
//  toolbar, and its settings, each led by a live preview. Monochrome tiles
//  after the app's icon, native grouped rows, nothing more.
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
        case .about: "info"
        }
    }

    /// The tile's icon: an SF Symbol, or Discord's mark from the asset catalog.
    var icon: Image {
        self == .discord ? Image(symbol) : Image(systemName: symbol)
    }

    /// The tile's fill, top to bottom: the app icon's graphite, or the
    /// brand colour of a service Inès talks to.
    var tileColors: [Color] {
        switch self {
        case .discord: [Color(red: 0.45, green: 0.52, blue: 1), DiscordStyle.blurple]
        default: [Color(white: 0.27), Color(white: 0.09)]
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { service.refreshAll() }
    }
}

// MARK: - Pieces

/// The app icon's look, small: a dark rounded tile with a white symbol.
struct PaneTile: View {
    let pane: SettingsPane
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: pane.tileColors, startPoint: .top, endPoint: .bottom))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
            }
            .overlay {
                if pane.symbol == "DiscordMark" {
                    pane.icon
                        .resizable()
                        .scaledToFit()
                        .frame(width: size * 0.62)
                        .foregroundStyle(.white)
                } else {
                    pane.icon
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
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
                    .fill(.primary.opacity(isSelected ? 0.09 : isHovered ? 0.04 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.smooth(duration: 0.15), value: isHovered)
    }
}

/// The pane's title, in the toolbar over the detail.
struct PaneHeader: View {
    let model: SettingsModel

    var body: some View {
        HStack(spacing: 9) {
            PaneTile(pane: model.pane, size: 24)
            Text(model.pane.title)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.opacity)
        }
        .animation(.smooth(duration: 0.2), value: model.pane)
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
            }
        }
        .toggleStyle(.switch)
    }
}
