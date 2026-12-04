//
//  DiscordSettings.swift
//  Inès
//
//  The Discord applications Inès speaks as, and the Discord pane's choices.
//
//  Discord heads the presence "Listening to <application name>", so each
//  player has an application of its own named after it, made at
//  discord.com/developers/applications (Rich Presence needs nothing else
//  set up; the app's icon becomes the badge). "Inès" is used to say hello
//  (and show the account) while nothing plays.
//

import SwiftUI

nonisolated enum DiscordApplication: String, CaseIterable, Sendable {
    case ines, spotify, music

    /// Paste each application's ID here (General Information › Application ID).
    var id: String? {
        let raw: String = switch self {
        case .ines: "1578062351272378419"
        case .spotify: "1578062117683339334"
        case .music: "1578062240437772288"
        }
        // Still the placeholder: not set up yet.
        return raw.allSatisfy(\.isNumber) ? raw : nil
    }

    static func forSource(_ source: PlayerSource?) -> DiscordApplication {
        switch source {
        case .spotify: .spotify
        case .music: .music
        case nil: .ines
        }
    }

    static var isConfigured: Bool { allCases.allSatisfy { $0.id != nil } }
}

extension SettingsKey {
    /// Inès sets the Discord presence (Connect / Disconnect in the Discord pane).
    static let discordEnabled = "discordEnabled"
    /// The account last seen, so the pane can show it while Discord is closed.
    static let discordUser = "discordUser"
    static let discordListeningTo = "discordListeningTo"
    /// The album's animated cover, as a GIF, for the presence's picture (on unless switched off).
    static let discordAnimatedArtwork = "discordAnimatedArtwork"
    static let discordArtworkBadge = "discordArtworkBadge"
    static let discordShowsAlbum = "discordShowsAlbum"
    static let discordHidesButton = "discordHidesButton"
}

/// What the member list and the status read: "Listening to Spotify",
/// "Listening to Daft Punk", or "Listening to Get Lucky".
nonisolated enum DiscordListeningTo: String, CaseIterable, Identifiable, Sendable {
    case service, artist, song
    var id: String { rawValue }

    /// Discord's `status_display_type`: 0 shows the application's name, 1
    /// the `state` line (the artist), 2 the `details` line (the song).
    var statusDisplayType: Int {
        switch self {
        case .service: 0
        case .artist: 1
        case .song: 2
        }
    }
}

/// The small circle at the corner of the cover: the player's logo, or Inès's.
nonisolated enum DiscordArtworkBadge: String, CaseIterable, Identifiable, Sendable {
    case none, service, ines
    var id: String { rawValue }
}
