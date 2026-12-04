//
//  DiscordPane.swift
//  Inès
//
//  The Discord pane: connect (or the account, once connected), then a live
//  picture of the presence as friends see it on your profile, following
//  each setting beneath it as it changes. The animated cover plays in it
//  just as it will in Discord: it's the very GIF Inès sends.
//

import SwiftUI

enum DiscordStyle {
    static let blurple = Color(red: 0.345, green: 0.396, blue: 0.949)
    /// Discord's dark theme: the profile card and the button on it.
    static let card = Color(red: 0.137, green: 0.141, blue: 0.157)
    static let button = Color(red: 0.235, green: 0.247, blue: 0.271)
    static let online = Color(red: 0.137, green: 0.647, blue: 0.353)
}

struct DiscordPane: View {
    let service: NowPlayingService
    let discord: DiscordController

    @AppStorage(SettingsKey.discordListeningTo) private var listeningTo: DiscordListeningTo = .service
    @AppStorage(SettingsKey.discordAnimatedArtwork) private var animated = true
    @AppStorage(SettingsKey.discordArtworkBadge) private var badge: DiscordArtworkBadge = .none
    @AppStorage(SettingsKey.discordShowsAlbum) private var showsAlbum = false
    @AppStorage(SettingsKey.discordHidesButton) private var hidesButton = false

    private var isLinked: Bool { discord.isEnabled && discord.user != nil }
    /// The player the presence speaks as: the one playing, else Spotify.
    private var source: PlayerSource { service.track?.source ?? .spotify }

    var body: some View {
        Form {
            Section {
                if isLinked, let user = discord.user {
                    DiscordAccountRow(user: user, discord: discord)
                        .transition(.blurReplace)
                } else {
                    DiscordConnectHero(discord: discord)
                        .transition(.blurReplace)
                }
            }

            Section {
                Picker(selection: $listeningTo) {
                    Label { Text(source.displayName) } icon: { PlayerIcon(source: source, size: 16) }
                        .tag(DiscordListeningTo.service)
                    Label("Artist", systemImage: "music.mic")
                        .tag(DiscordListeningTo.artist)
                    Label("Song", systemImage: "music.note")
                        .tag(DiscordListeningTo.song)
                } label: {
                    Text("Listening to")
                    Text("Your status reads “Listening to \(statusName)”.")
                        .contentTransition(.numericText())
                }

                SettingToggle(
                    title: "Animated artwork",
                    detail: animatedDetail,
                    isOn: $animated
                )
                if animated {
                    DiscordSignInRow(auth: discord.auth)
                        .transition(.opacity)
                }

                Picker(selection: $badge) {
                    Text("None").tag(DiscordArtworkBadge.none)
                    Label { Text(source.displayName) } icon: { PlayerIcon(source: source, size: 16) }
                        .tag(DiscordArtworkBadge.service)
                    Label { Text("Inès") } icon: { InesIcon(size: 16) }
                        .tag(DiscordArtworkBadge.ines)
                } label: {
                    Text("Artwork badge")
                    Text("A small logo at the corner of the cover.")
                }

                SettingToggle(title: "Show album name", isOn: $showsAlbum)
                SettingToggle(
                    title: "Hide action button",
                    detail: "Others see “\(source == .spotify ? "Open in Spotify" : "Open in Apple Music")” under the song.",
                    isOn: $hidesButton
                )
            } header: {
                VStack(alignment: .leading, spacing: 10) {
                    PanePreview(height: 252) {
                        DiscordProfilePreview(
                            service: service,
                            discord: discord,
                            listeningTo: listeningTo,
                            animated: animated,
                            badge: badge,
                            showsAlbum: showsAlbum,
                            hidesButton: hidesButton
                        )
                    }
                    Text("Appearance")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { discord.setPreviewing(true) }
        .onDisappear { discord.setPreviewing(false) }
        .animation(.smooth(duration: 0.35), value: isLinked)
        .animation(.smooth(duration: 0.25), value: discord.artworkPhase)
        .animation(.smooth(duration: 0.25), value: animated)
        .animation(.smooth(duration: 0.25), value: discord.auth.state)
        .animation(.smooth(duration: 0.3), value: listeningTo)
        .animation(.smooth(duration: 0.3), value: service.track?.id)
    }

    /// What follows "Listening to" for the song playing (or a stand-in).
    private var statusName: String {
        switch listeningTo {
        case .service: source.displayName
        case .artist: service.track?.artist ?? "the artist"
        case .song: service.track.map { $0.displayTitle(clean: UserDefaults.standard.bool(forKey: SettingsKey.cleanTitles)) } ?? "the song"
        }
    }

    private var animatedDetail: String {
        guard animated else { return "Plays the album’s motion cover, when it has one." }
        return switch discord.artworkPhase {
        case .preparing: "Preparing this album’s motion cover…"
        case .ready: "Ready. It plays once you connect."
        case .animated: "Playing on your profile."
        case .noMotion: "This album has no motion cover."
        case .failed: discord.auth.isSignedIn
            ? "Couldn’t upload it, so the still cover shows. Inès will try again."
            : "Couldn’t upload it. Sign in below to upload through Discord."
        case .still: "Plays the album’s motion cover, when it has one."
        }
    }
}

// MARK: - Connect

private struct DiscordConnectHero: View {
    let discord: DiscordController

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(DiscordStyle.blurple.gradient)
                .overlay {
                    Image("DiscordMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30)
                        .foregroundStyle(.white)
                }
                .frame(width: 48, height: 48)
                .shadow(color: DiscordStyle.blurple.opacity(0.45), radius: isHovered ? 12 : 6, y: 3)

            VStack(alignment: .leading, spacing: 3) {
                Text("Connect to your Discord")
                    .font(.system(size: 14, weight: .semibold))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 8)

            action
        }
        .padding(.vertical, 6)
        .onHover { isHovered = $0 }
        .animation(.smooth(duration: 0.25), value: isHovered)
        .animation(.smooth(duration: 0.25), value: discord.status)
    }

    private var message: String {
        switch discord.status {
        case .discordClosed: "Open the Discord app on this Mac to connect."
        case .notSetUp: "This build has no Discord app IDs yet (see DiscordSettings.swift)."
        case .failed(let reason): reason
        default: "Show what you’re listening to on your profile."
        }
    }

    @ViewBuilder private var action: some View {
        switch discord.status {
        case .connecting:
            ProgressView().controlSize(.small).padding(.horizontal, 22)
        case .discordClosed:
            Button("Open Discord") { discord.openDiscord() }
                .controlSize(.large)
        default:
            Button {
                discord.connect()
            } label: {
                Text("Connect").padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(DiscordStyle.blurple)
            .controlSize(.large)
            .disabled(discord.status == .notSetUp)
        }
    }
}

// MARK: - Sign in

/// Signing in to Discord, so the motion cover goes up on Discord's own CDN
/// and shows on the profile as soon as it's set.
private struct DiscordSignInRow: View {
    let auth: DiscordAuth

    var body: some View {
        LabeledContent {
            switch auth.state {
            case .signedIn:
                Button("Sign Out") { auth.signOut() }
            case .waiting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { auth.cancel() }
                }
            case .signedOut, .failed:
                Button("Sign In…") { auth.signIn() }
                    .buttonStyle(.borderedProminent)
                    .tint(DiscordStyle.blurple)
            }
        } label: {
            Text("Discord login")
            Text(detail)
                .contentTransition(.numericText())
        }
    }

    private var detail: String {
        switch auth.state {
        case .signedIn: "Signed in. Covers upload to Discord."
        case .waiting: "Finish in your browser."
        case .failed(let reason): reason
        case .signedOut: "So the motion cover shows instantly."
        }
    }
}

// MARK: - Account

private struct DiscordAccountRow: View {
    let user: DiscordUser
    let discord: DiscordController

    var body: some View {
        HStack(spacing: 12) {
            DiscordAvatar(user: user, size: 44, dot: dot)

            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 8)

            if discord.status == .discordClosed {
                Button("Open Discord") { discord.openDiscord() }
            }
            Button("Disconnect") {
                withAnimation(.smooth(duration: 0.35)) { discord.disconnect() }
            }
        }
        .padding(.vertical, 4)
        .animation(.smooth(duration: 0.25), value: discord.status)
        .animation(.smooth(duration: 0.25), value: discord.shown == nil)
    }

    private var dot: Color {
        switch discord.status {
        case .connected: discord.shown != nil ? DiscordStyle.online : .gray
        case .connecting: .yellow
        default: .gray
        }
    }

    private var subtitle: String {
        switch discord.status {
        case .connected: discord.shown != nil ? "\(user.username) · Showing on your profile" : "\(user.username) · Waiting for music"
        case .connecting: "\(user.username) · Connecting…"
        case .discordClosed: "\(user.username) · Discord is closed"
        case .failed(let reason): reason
        default: user.username
        }
    }
}

private struct DiscordAvatar: View {
    let user: DiscordUser
    var size: CGFloat
    var dot: Color? = nil

    var body: some View {
        AsyncImage(url: user.avatarURL, transaction: Transaction(animation: .smooth)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill().transition(.opacity)
            } else {
                Circle().fill(DiscordStyle.blurple)
                    .overlay {
                        Image("DiscordMark").resizable().scaledToFit()
                            .frame(width: size * 0.5).foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if let dot {
                Circle()
                    .fill(dot)
                    .frame(width: size * 0.3, height: size * 0.3)
                    .padding(size * 0.05)
                    .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                    .offset(x: size * 0.04, y: size * 0.04)
                    .animation(.smooth, value: dot)
            }
        }
    }
}

// MARK: - Preview

/// The presence as friends see it on your profile: the member list's
/// status line, then the activity card, with the cover playing.
private struct DiscordProfilePreview: View {
    let service: NowPlayingService
    let discord: DiscordController
    let listeningTo: DiscordListeningTo
    let animated: Bool
    let badge: DiscordArtworkBadge
    let showsAlbum: Bool
    let hidesButton: Bool

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false

    var body: some View {
        ZStack {
            if let track = service.track {
                VStack(spacing: 10) {
                    statusLine(track)
                    card(track)
                }
                .padding(.horizontal, 22)
                .transition(.blurReplace)
            } else {
                VStack(spacing: 6) {
                    Image("DiscordMark").resizable().scaledToFit().frame(width: 30)
                    Text("Nothing playing").font(.system(size: 14, weight: .semibold))
                    Text("Play something to see your status.").font(.system(size: 12)).opacity(0.7)
                }
                .foregroundStyle(.white)
                .transition(.blurReplace)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { backdrop }
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.35), value: service.track?.id)
        .animation(.smooth(duration: 0.3), value: listeningTo)
        .animation(.smooth(duration: 0.3), value: badge)
        .animation(.smooth(duration: 0.3), value: showsAlbum)
        .animation(.smooth(duration: 0.3), value: hidesButton)
        .animation(.smooth(duration: 0.3), value: animated)
        .animation(.smooth(duration: 0.3), value: cleanTitles)
        .animation(.smooth(duration: 0.3), value: discord.user?.displayName)
    }

    /// The album's colours, blurred, as a profile theme would carry them.
    private var backdrop: some View {
        ZStack {
            Color(red: 0.08, green: 0.08, blue: 0.1)
            if let art = service.cardArtwork {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 50)
                    .saturation(1.3)
                    .opacity(0.75)
                    .transition(.opacity)
                    .id(service.track?.artworkKey)
            }
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .animation(.smooth(duration: 0.6), value: service.track?.artworkKey)
    }

    private func statusName(_ track: NowPlaying) -> String {
        switch listeningTo {
        case .service: track.source.displayName
        case .artist: track.artist
        case .song: track.displayTitle(clean: cleanTitles)
        }
    }

    // The member list's line: avatar, name, "Listening to …".
    private func statusLine(_ track: NowPlaying) -> some View {
        HStack(spacing: 8) {
            if let user = discord.user {
                DiscordAvatar(user: user, size: 24, dot: DiscordStyle.online)
            } else {
                Circle().fill(DiscordStyle.blurple).frame(width: 24, height: 24)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(discord.user?.displayName ?? "You")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text("Listening to \(Text(statusName(track)).bold())")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private func card(_ track: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Listening to \(track.source.displayName)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .contentTransition(.numericText())

            HStack(spacing: 12) {
                artwork(track)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.displayTitle(clean: cleanTitles))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(track.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                    if showsAlbum, !track.album.isEmpty {
                        Text(track.album)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                            .transition(.blurReplace.combined(with: .move(edge: .top)))
                    }
                    if track.duration > 0 {
                        DiscordProgress(track: track).padding(.top, 5)
                    }
                }
                .lineLimit(1)
                .contentTransition(.numericText())
                Spacer(minLength: 0)
            }

            if !hidesButton {
                Text(track.source == .spotify ? "Open in Spotify" : "Open in Apple Music")
                    .font(.system(size: 12, weight: .medium))
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(DiscordStyle.button, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .transition(.blurReplace.combined(with: .opacity))
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DiscordStyle.card.opacity(0.88))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.07), lineWidth: 0.5)
        }
    }

    private var showsGIF: Bool {
        animated && discord.previewGIF != nil && discord.artworkPhase != .noMotion
    }

    private func artwork(_ track: NowPlaying) -> some View {
        let side: CGFloat = 76
        return ZStack {
            if showsGIF, let gif = discord.previewGIF {
                AnimatedGIF(url: gif)
                    .id(gif)
                    .transition(.opacity)
            } else if let art = service.cardArtwork {
                Image(nsImage: art).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .topLeading) {
            if animated, discord.artworkPhase == .preparing {
                ProgressView()
                    .controlSize(.mini)
                    .padding(4)
                    .background(.black.opacity(0.4), in: Circle())
                    .padding(4)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if badge != .none {
                Group {
                    if badge == .ines { InesIcon(size: 22) } else { PlayerIcon(source: track.source, size: 22) }
                }
                .padding(2)
                .background(Circle().fill(DiscordStyle.card))
                .offset(x: 6, y: 6)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.4), value: showsGIF)
        .animation(.smooth(duration: 0.25), value: discord.artworkPhase)
    }
}

/// Discord's progress bar: elapsed, a thin bar, the length.
private struct DiscordProgress: View {
    let track: NowPlaying

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = track.elapsed(at: context.date)
            let fraction = track.duration > 0 ? elapsed / track.duration : 0
            HStack(spacing: 8) {
                Text(Self.time(elapsed))
                    .contentTransition(.numericText(value: elapsed.rounded(.down)))
                    .animation(.snappy(duration: 0.3), value: Int(elapsed))
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.2))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white)
                                .frame(width: geo.size.width * min(max(fraction, 0), 1))
                        }
                }
                .frame(height: 4)
                .animation(.linear(duration: 1), value: Int(elapsed))
                Text(Self.time(track.duration))
                    .contentTransition(.numericText(value: track.duration))
                    .animation(.snappy(duration: 0.3), value: track.duration)
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: 220)
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The player's own app icon (Spotify's, Music's).
struct PlayerIcon: View {
    let source: PlayerSource
    var size: CGFloat

    var body: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
            } else {
                Image(systemName: "music.note")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.2)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Inès's own icon, as the badge shows it.
private struct InesIcon: View {
    var size: CGFloat

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
    }
}

/// A GIF, playing (an image view animates it on its own).
private struct AnimatedGIF: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = NSImage(contentsOf: url)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {}
}
