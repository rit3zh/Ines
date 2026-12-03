//
//  SettingsPanes.swift
//  Inès
//
//  What each place in the settings sidebar holds.
//

import ServiceManagement
import SwiftUI

// MARK: - General

struct GeneralPane: View {
    let service: NowPlayingService

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            if !service.deniedSources.isEmpty {
                Section { permissionNotice }
            }

            Section {
                SettingToggle(
                    title: "Artwork mode",
                    detail: "The album fills the lock screen and desktop while music plays. Clicking the cover on the lock screen does the same.",
                    isOn: Binding(get: { service.showsMotionArtwork }, set: { service.setShowsMotionArtwork($0) })
                )
            }

            Section {
                SettingToggle(
                    title: "Clean up song titles",
                    detail: "Hides “Remastered”, “Radio Edit”, “feat.” and the like. Live, acoustic and remix versions keep their names.",
                    isOn: $cleanTitles
                )
                if let track = service.track, track.displayTitle(clean: true) != track.title {
                    LabeledContent("Now playing") {
                        Text(track.displayTitle(clean: cleanTitles))
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                    .animation(.smooth, value: cleanTitles)
                }
            }

            Section {
                SettingToggle(title: "Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
            }
        }
        .formStyle(.grouped)
    }

    private var permissionNotice: some View {
        let names = service.deniedSources.map(\.displayName).sorted().joined(separator: " and ")
        return LabeledContent {
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        } label: {
            Label {
                Text("Inès can’t read \(names)")
                Text("Allow it under Privacy & Security › Automation.")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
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

// MARK: - Lock Screen

struct LockScreenPane: View {
    let service: NowPlayingService
    let lyrics: LyricsController

    @AppStorage(SettingsKey.cardStyle) private var style: CardStyle = .default
    @AppStorage(SettingsKey.showOnLockScreen) private var showsCard = true

    var body: some View {
        Form {
            Section {
                SettingToggle(
                    title: "Player card",
                    detail: "The song, its controls and level bars over the lock screen.",
                    isOn: $showsCard
                )
                LabeledContent("Glass") {
                    HStack(spacing: 10) {
                        ForEach(CardStyle.allCases) { option in
                            StyleSwatch(style: option, isSelected: style == option) {
                                withAnimation(.smooth) { style = option }
                            }
                        }
                    }
                    .frame(maxWidth: 300)
                }
                .disabled(!showsCard)
            } header: {
                PanePreview(height: 230) { LockScreenPreview(service: service, style: style) }
            }

            Section {
                SettingToggle(
                    title: "Lyrics",
                    detail: "Synced lyrics beside the cover, in artwork mode. Turning them on turns artwork mode on.",
                    isOn: Binding(get: { lyrics.isEnabled }, set: { lyrics.setEnabled($0) })
                )
            }

            Section {
                LabeledContent {
                    Button("Lock Now") { ScreenLock.lockNow() }
                } label: {
                    Text("Try it")
                    Text("Locks your Mac, as ⌃⌘Q does.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Desktop

struct DesktopPane: View {
    let service: NowPlayingService

    @AppStorage(SettingsKey.showOnDesktop) private var showsDesktop = true
    @AppStorage(SettingsKey.desktopCoverScale) private var coverScale = 1.0
    @AppStorage(SettingsKey.desktopAlwaysShowsTitle) private var alwaysShowsTitle = false
    @AppStorage(SettingsKey.desktopPlayer) private var showsPlayer = true
    @AppStorage(SettingsKey.desktopPlayerFloats) private var playerFloats = false
    @AppStorage(SettingsKey.desktopWidgetGlass) private var showsGlass = true

    private var artworkMode: Bool { service.showsMotionArtwork }
    private var active: Bool { artworkMode && showsDesktop }

    var body: some View {
        Form {
            Section {
                SettingToggle(
                    title: "Artwork on desktop",
                    detail: artworkMode
                        ? "The album over your wallpaper, with the cover and a player you can drag anywhere."
                        : "Needs artwork mode, which is off.",
                    isOn: $showsDesktop
                )
                .disabled(!artworkMode)
                if !artworkMode {
                    LabeledContent("Artwork mode") {
                        Button("Turn On") { service.setShowsMotionArtwork(true) }
                    }
                }
            } header: {
                PanePreview(height: 220) {
                    DesktopPreview(
                        service: service,
                        coverScale: coverScale,
                        showsPlayer: showsPlayer,
                        showsGlass: showsGlass,
                        showsTitle: alwaysShowsTitle,
                        active: active
                    )
                }
            }

            Section("Cover") {
                LabeledContent("Size") {
                    HStack(spacing: 10) {
                        // Continuous (no tick marks), kept to 5% steps.
                        Slider(value: Binding(get: { coverScale }, set: { coverScale = ($0 * 20).rounded() / 20 }),
                               in: HomeWidget.coverScaleRange)
                            .frame(maxWidth: 220)
                        Text(coverScale, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }
                }
                SettingToggle(
                    title: "Always show song title",
                    detail: "Otherwise it shows for a few seconds when the song changes, and while you hover.",
                    isOn: $alwaysShowsTitle
                )
            }
            .disabled(!active)

            Section("Player") {
                SettingToggle(title: "Sticky player", detail: "A card with the cover, a scrub bar and controls.", isOn: $showsPlayer)
                SettingToggle(title: "Keep above windows", isOn: $playerFloats)
                    .disabled(!showsPlayer)
            }
            .disabled(!active)

            Section {
                SettingToggle(title: "Edge highlight", detail: "A thin line of light around the cover and the player.", isOn: $showsGlass)
                LabeledContent {
                    Button("Reset") { NotificationCenter.default.post(name: .inesResetWidgetSpots, object: nil) }
                } label: {
                    Text("Positions")
                    Text("Cover in the middle, player at the right.")
                }
            }
            .disabled(!active)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Menu Bar

struct MenuBarPane: View {
    let service: NowPlayingService

    @AppStorage(SettingsKey.menuBarPlayer) private var showsSong = true
    @AppStorage(SettingsKey.menuBarShowsArtist) private var showsArtist = true
    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false

    var body: some View {
        Form {
            Section {
                SettingToggle(
                    title: "Show song",
                    detail: "Beside Inès’s icon while something plays; long titles glide along.",
                    isOn: $showsSong
                )
                SettingToggle(title: "Include artist", isOn: $showsArtist)
                    .disabled(!showsSong)
            } header: {
                PanePreview(height: 120) {
                    MenuBarPreview(service: service, showsSong: showsSong, showsArtist: showsArtist, cleanTitles: cleanTitles)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - About

struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("Inès")
                .font(.system(size: 22, weight: .semibold))
            Text(version)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("What you’re playing, on your lock screen,\nyour desktop and your menu bar.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Glass swatch

/// A live sample of the style's material over the silk backdrop, so the
/// picker shows the actual glass rather than a flat colour guess.
struct StyleSwatch: View {
    let style: CardStyle
    let isSelected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    SilkBackdrop(cardWidth: 80)
                    GlassSurface(cornerRadius: 6, style: style, castsShadow: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
                .frame(height: 40)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
                .padding(2.5)
                .overlay {
                    RoundedRectangle(cornerRadius: 11.5, style: .continuous)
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
