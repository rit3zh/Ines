//
//  ContentView.swift
//  Inès
//
//  The menu bar popover: live preview of the card plus settings.
//

import SwiftUI
import ServiceManagement

struct ContentView: View {
    let service: NowPlayingService

    @AppStorage(SettingsKey.cardStyle) private var style: CardStyle = .default
    @AppStorage(SettingsKey.showOnLockScreen) private var showOnLockScreen = true
    @AppStorage(SettingsKey.showOnDesktop) private var showOnDesktop = true
    @AppStorage(SettingsKey.desktopPlayer) private var showsDesktopPlayer = true
    @AppStorage(SettingsKey.desktopPlayerFloats) private var playerFloats = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// The menu bar window stays alive while closed; animated covers only play while it's open.
    @State private var isVisible = false

    var body: some View {
        VStack(spacing: 0) {
            hero

            VStack(alignment: .leading, spacing: 18) {
                if !service.deniedSources.isEmpty {
                    permissionNotice
                }
                stylePicker
                toggles
                footer
            }
            .padding(18)
        }
        .frame(width: 420)
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .onAppear { service.refreshAll() }
    }

    // MARK: Hero

    /// The card over folded silk, as in the reference design: clear glass
    /// needs sharp edges behind it to show its lens.
    private var hero: some View {
        ZStack {
            SilkBackdrop()

            if let track = service.track {
                NowPlayingCard(
                    track: track,
                    artwork: service.cardArtwork,
                    accent: service.accent,
                    isExplicit: service.isExplicit,
                    style: style,
                    motion: service.motion(isLive: isVisible),
                    onArtworkTap: { service.toggleMotionArtwork() },
                    wavesLive: isVisible
                ) { service.send($0) }
                .transition(.siriBlur)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 26, weight: .medium))
                    Text("Nothing playing")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Play something in Spotify or Apple Music.")
                        .font(.system(size: 12))
                        .opacity(0.7)
                }
                .foregroundStyle(.white)
                .transition(.opacity)
            }
        }
        .frame(height: 250)
        .clipped()
        .animation(.siri, value: service.track == nil)
    }

    // MARK: Settings

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Style")
            HStack(spacing: 12) {
                ForEach(CardStyle.allCases) { option in
                    StyleSwatch(style: option, isSelected: style == option) {
                        withAnimation(.smooth) { style = option }
                    }
                }
            }
        }
    }

    private var toggles: some View {
        VStack(spacing: 0) {
            SettingRow(icon: "lock.fill", title: "Show on lock screen", isOn: $showOnLockScreen)
            Divider().padding(.leading, 40)
            // Same switch as clicking the cover.
            SettingRow(
                icon: "photo.on.rectangle.angled",
                title: "Artwork on lock screen",
                isOn: Binding(get: { service.showsMotionArtwork }, set: { service.setShowsMotionArtwork($0) })
            )
            Divider().padding(.leading, 40)
            // Artwork mode on the desktop too (see `HomeScreenController`).
            SettingRow(icon: "menubar.dock.rectangle", title: "Artwork on desktop", isOn: $showOnDesktop)
                .disabled(!service.showsMotionArtwork)
            Divider().padding(.leading, 40)
            // The sticky player, beside the cover (see `HomeWidget`).
            SettingRow(icon: "rectangle.portrait.bottomhalf.inset.filled", title: "Sticky player on desktop", isOn: $showsDesktopPlayer)
                .disabled(!service.showsMotionArtwork || !showOnDesktop)
            if showsDesktopPlayer {
                Divider().padding(.leading, 40)
                SettingRow(icon: "pin.fill", title: "Keep player above windows", isOn: $playerFloats)
                    .disabled(!service.showsMotionArtwork || !showOnDesktop)
            }
            Divider().padding(.leading, 40)
            SettingRow(icon: "power", title: "Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
        }
        .padding(.horizontal, 12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var footer: some View {
        HStack {
            Button {
                ScreenLock.lockNow()
            } label: {
                Label("Lock Screen", systemImage: "lock.display")
            }
            .help("Lock the Mac to preview the overlay (⌃⌘Q)")

            Spacer()

            if let source = service.track?.source {
                Text("via \(source.displayName)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
            }

            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private var permissionNotice: some View {
        let names = service.deniedSources.map(\.displayName).sorted().joined(separator: " and ")
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 4) {
                Text("Inès can't read \(names).")
                    .font(.callout.weight(.medium))
                Button("Open Automation Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Inès: launch at login failed: \(error)")
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Pieces

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

/// A live sample of the style's material over the silk backdrop, so the
/// picker shows the actual glass rather than a flat colour guess.
private struct StyleSwatch: View {
    let style: CardStyle
    let isSelected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    SilkBackdrop(cardWidth: 96)
                    GlassSurface(cornerRadius: 9, style: style, castsShadow: false)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .frame(height: 52)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: isSelected ? 2 : 0)
                }
                Text(style.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

private struct SettingRow: View {
    let icon: String
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 13))
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.vertical, 9)
    }
}
