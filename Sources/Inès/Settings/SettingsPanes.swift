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
                    detail: "The album fills the lock screen and desktop while music plays.",
                    isOn: Binding(get: { service.showsMotionArtwork }, set: { service.setShowsMotionArtwork($0) })
                )
            }

            Section {
                SettingToggle(
                    title: "Clean up song titles",
                    detail: "Hides “Remastered”, “feat.” and the like.",
                    isOn: $cleanTitles
                )
                if let track = service.track, track.displayTitle(clean: true) != track.title {
                    LabeledContent("Now playing") {
                        Text(track.displayTitle(clean: cleanTitles))
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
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
                    detail: "Controls for what's playing, under the clock.",
                    isOn: $showsCard
                )
                SettingToggle(
                    title: "Lyrics",
                    detail: "Beside the cover, in artwork mode.",
                    isOn: Binding(get: { lyrics.isEnabled }, set: { lyrics.setEnabled($0) })
                )
            } header: {
                PanePreview(height: 230) { LockScreenPreview(service: service, lyrics: lyrics, style: style) }
            }

            Section {
                LabeledContent {
                    Button("Lock Now") { ScreenLock.lockNow() }
                } label: {
                    Text("Try it")
                    Text("Locks your Mac, as ⌃⌘Q does.")
                }
            } header: {
                // In the header, straight on the window rather than in a grey
                // row box: the tiles are pictures and carry their own edges.
                VStack(alignment: .leading, spacing: 12) {
                    Text("Glass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    GlassStylePicker(selection: $style, accent: service.accent, artwork: service.cardArtwork)
                        .disabled(!showsCard)
                        .opacity(showsCard ? 1 : 0.45)
                }
                .textCase(nil)
                .padding(.bottom, 14)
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
    /// The slider's own value while it's dragged: continuous, so the preview
    /// follows the pointer smoothly; what's saved stays in 5% steps.
    @State private var dragScale: Double?

    private var shownScale: Double { dragScale ?? coverScale }

    private var artworkMode: Bool { service.showsMotionArtwork }
    private var active: Bool { artworkMode && showsDesktop }

    var body: some View {
        Form {
            Section {
                SettingToggle(title: "Show on desktop", isOn: $showsDesktop)
                    .disabled(!artworkMode)
            } header: {
                PanePreview(height: 230) {
                    DesktopPreview(
                        service: service,
                        coverScale: shownScale,
                        showsPlayer: showsPlayer,
                        showsGlass: showsGlass,
                        showsTitle: alwaysShowsTitle,
                        active: active
                    )
                }
            } footer: {
                if !artworkMode {
                    HStack(spacing: 4) {
                        Text("Needs artwork mode.")
                        Button("Turn On") { service.setShowsMotionArtwork(true) }
                            .buttonStyle(.link)
                    }
                    .font(.footnote)
                }
            }

            Section("Cover") {
                LabeledContent("Size") {
                    // Continuous under the pointer (the desktop's cover
                    // glides along with it), settled on a 5% step when let go.
                    Slider(
                        value: Binding(
                            get: { shownScale },
                            set: { value in
                                dragScale = value
                                let fine = (value * 1000).rounded() / 1000
                                if fine != coverScale { coverScale = fine }
                            }
                        ),
                        in: HomeWidget.coverScaleRange
                    ) {
                        EmptyView()
                    } minimumValueLabel: {
                        Image(systemName: "square.fill").font(.system(size: 7))
                    } maximumValueLabel: {
                        Image(systemName: "square.fill").font(.system(size: 12))
                    } onEditingChanged: { editing in
                        guard !editing else { return }
                        coverScale = (coverScale * 20).rounded() / 20
                        withAnimation(.smooth(duration: 0.3)) { dragScale = nil }
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 240)

                    Text((shownScale * 100).rounded() / 100, format: .percent.precision(.fractionLength(0)))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                        .contentTransition(.numericText(value: shownScale))
                        .animation(.snappy(duration: 0.25), value: (shownScale * 100).rounded())
                }
                SettingToggle(title: "Always show title", isOn: $alwaysShowsTitle)
            }
            .disabled(!active)

            Section("Player") {
                SettingToggle(title: "Show player", isOn: $showsPlayer)
                SettingToggle(title: "Keep above windows", isOn: $playerFloats)
                    .disabled(!showsPlayer)
            }
            .disabled(!active)

            Section {
                SettingToggle(title: "Edge highlight", isOn: $showsGlass)
                LabeledContent("Positions") {
                    Button("Reset") { NotificationCenter.default.post(name: .inesResetWidgetSpots, object: nil) }
                }
            }
            .disabled(!active)
        }
        .formStyle(.grouped)
        .animation(.smooth(duration: 0.3), value: artworkMode)
        .animation(.smooth(duration: 0.3), value: showsDesktop)
        .animation(.smooth(duration: 0.3), value: showsPlayer)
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
                    detail: nil,
                    isOn: $showsSong
                )
                SettingToggle(title: "Include artist", isOn: $showsArtist)
                    .disabled(!showsSong)
            } header: {
                PanePreview(height: 112) {
                    MenuBarPreview(service: service, showsSong: showsSong, showsArtist: showsArtist, cleanTitles: cleanTitles)
                }
            }
        }
        .formStyle(.grouped)
        .animation(.smooth(duration: 0.3), value: showsSong)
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

// MARK: - Glass picker

/// The card styles as a grid of tiles, each a miniature of the real card
/// (live glass, the song's cover and colours) over the silk backdrop.
struct GlassStylePicker: View {
    @Binding var selection: CardStyle
    var accent: Color
    var artwork: NSImage?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(CardStyle.allCases) { option in
                GlassStyleTile(style: option, accent: accent, artwork: artwork, isSelected: selection == option) {
                    withAnimation(.smooth(duration: 0.35)) { selection = option }
                }
            }
        }
    }
}

private struct GlassStyleTile: View {
    let style: CardStyle
    let accent: Color
    let artwork: NSImage?
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    private static let radius: CGFloat = 12
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.radius, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                preview
                VStack(alignment: .leading, spacing: 1) {
                    Text(style.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(style.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.smooth(duration: 0.2), value: isHovered)
        .animation(.smooth(duration: 0.25), value: isSelected)
    }

    private var preview: some View {
        GeometryReader { geo in
            let cardWidth = geo.size.width - 18
            ZStack {
                SilkBackdrop(cardWidth: cardWidth * 1.1)
                MiniCard(style: style, accent: accent, artwork: artwork)
                    .frame(width: cardWidth, height: cardWidth * 0.48)
                    .scaleEffect(isHovered && !isSelected ? 1.03 : 1)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1.55, contentMode: .fit)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        // The selection ring sits just outside the tile, with a gap.
        .padding(3)
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius + 3, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2.5)
                .opacity(isSelected ? 1 : 0)
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color.accentColor)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                .padding(9)
                .opacity(isSelected ? 1 : 0)
                .scaleEffect(isSelected ? 1 : 0.6)
        }
    }
}

/// The player card in miniature: cover, title and artist lines, the
/// scrubber and the transport, on the style's own glass.
private struct MiniCard: View {
    let style: CardStyle
    let accent: Color
    let artwork: NSImage?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let u = w / 100
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5 * u) {
                    cover.frame(width: 15 * u, height: 15 * u)
                    VStack(alignment: .leading, spacing: 2.4 * u) {
                        Capsule().fill(.white.opacity(0.95)).frame(width: 34 * u, height: 3.4 * u)
                        Capsule().fill(.white.opacity(0.55)).frame(width: 24 * u, height: 3 * u)
                    }
                    Spacer(minLength: 0)
                    bars(unit: u)
                }
                Spacer(minLength: 0)
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(.white.opacity(0.85)).frame(width: bar.size.width * 0.45)
                    }
                }
                .frame(height: 1.8 * u)
                Spacer(minLength: 0)
                // The lock screen's own row: lyrics, the transport, the heart.
                HStack(spacing: 0) {
                    ForEach(Self.controls, id: \.symbol) { control in
                        Image(systemName: control.symbol)
                            .font(.system(size: control.size * u, weight: control.weight))
                            .opacity(control.isSide ? 0.75 : 1)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 1 * u)
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 6 * u)
            .padding(.top, 5.5 * u)
            .padding(.bottom, 4.5 * u)
            .background {
                GlassSurface(cornerRadius: 8 * u, style: style, accent: accent, castsShadow: false)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private struct Control {
        var symbol: String
        var size: CGFloat
        var weight: Font.Weight
        var isSide = false
    }

    private static let controls = [
        Control(symbol: "quote.bubble", size: 6, weight: .medium, isSide: true),
        Control(symbol: "backward.fill", size: 7, weight: .bold),
        Control(symbol: "pause.fill", size: 8.5, weight: .bold),
        Control(symbol: "forward.fill", size: 7, weight: .bold),
        Control(symbol: "heart", size: 6, weight: .medium, isSide: true),
    ]

    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return ZStack {
            shape.fill(accent.opacity(0.5))
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fill)
            }
        }
        .clipShape(shape)
    }

    private func bars(unit u: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 0.9 * u) {
            ForEach(Array([0.45, 0.8, 1, 0.65, 0.35].enumerated()), id: \.offset) { _, h in
                Capsule()
                    .fill(style.accentBars ? accent : .white.opacity(0.6))
                    .frame(width: 1.1 * u, height: 5 * u * h)
            }
        }
        .frame(height: 5 * u)
    }
}
