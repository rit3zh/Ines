//
//  DiscordAuth.swift
//  Inès
//
//  Signing in to Discord, so the animated cover can go up on Discord's own
//  CDN (an ephemeral attachment of the Inès application) rather than a
//  third-party host: nothing in the middle, nothing blocked, and Discord
//  has the GIF the moment it's sent. Canapé does the same.
//
//  OAuth2 with PKCE in the browser, as a public client: no client secret
//  ships in the app. Discord sends the browser back to `ines://…`, which
//  `AppDelegate` hands to `handle(_:)`. The token is kept in the Keychain.
//
//  The Inès application (DiscordSettings.swift) needs, in the developer
//  portal: OAuth2 › Redirects `ines://auth/discord/callback` and OAuth2 ›
//  Public Client on.
//

import AppKit
import CryptoKit
import Foundation
import Observation
import Security

@Observable
final class DiscordAuth {
    enum State: Equatable {
        case signedOut
        /// The browser is open on Discord's consent page.
        case waiting
        case signedIn
        case failed(String)
    }

    private(set) var state: State
    /// Told when a token arrives or goes, so uploads can be tried again.
    @ObservationIgnored var onChange: (() -> Void)?

    static let redirectURI = "ines://auth/discord/callback"
    private static let scopes = "identify"
    private static let api = "https://discord.com/api/v10"

    @ObservationIgnored private var token: DiscordToken?
    @ObservationIgnored private var pending: (verifier: String, state: String)?
    @ObservationIgnored private var refreshTask: Task<DiscordToken?, Never>?

    init() {
        token = DiscordTokenStore.load()
        state = token == nil ? .signedOut : .signedIn
    }

    var isSignedIn: Bool { state == .signedIn }

    // MARK: - Signing in

    func signIn() {
        guard let clientID = DiscordApplication.ines.id else { return }
        let verifier = Self.randomString(bytes: 48)
        let nonce = Self.randomString(bytes: 16)
        pending = (verifier, nonce)

        var components = URLComponents(string: "https://discord.com/oauth2/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: nonce),
        ]
        guard let url = components.url else { return }
        state = .waiting
        NSWorkspace.shared.open(url)
    }

    func cancel() {
        pending = nil
        if state == .waiting { state = token == nil ? .signedOut : .signedIn }
    }

    func signOut() {
        if let token, let clientID = DiscordApplication.ines.id {
            // Best effort: the token stops working on Discord's side too.
            Task.detached {
                _ = try? await Self.post("/oauth2/token/revoke", form: [
                    "client_id": clientID, "token": token.access, "token_type_hint": "access_token",
                ])
            }
        }
        token = nil
        pending = nil
        DiscordTokenStore.delete()
        state = .signedOut
        onChange?()
    }

    /// The browser coming back with `ines://auth/discord/callback?code=…`.
    /// Returns false for any other URL.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard url.scheme == "ines", url.host == "auth", url.path == "/discord/callback" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        // A stale or foreign callback: ignore it.
        guard let pending, value("state") == pending.state else { return true }
        self.pending = nil
        if let error = value("error") {
            state = error == "access_denied" ? (token == nil ? .signedOut : .signedIn) : .failed(value("error_description") ?? error)
            return true
        }
        guard let code = value("code"), let clientID = DiscordApplication.ines.id else {
            state = .failed("Discord didn’t send a sign-in code.")
            return true
        }

        Task {
            do {
                let token = try await Self.requestToken([
                    "client_id": clientID,
                    "grant_type": "authorization_code",
                    "code": code,
                    "code_verifier": pending.verifier,
                    "redirect_uri": Self.redirectURI,
                ])
                store(token)
            } catch {
                NSLog("Inès: Discord sign-in failed: \(error)")
                state = .failed("Couldn’t sign in to Discord.")
            }
        }
        return true
    }

    // MARK: - Token

    /// A token good for a while yet, refreshing it if it's about to run out;
    /// nil when not signed in (or the refresh was refused).
    func accessToken() async -> String? {
        guard let token else { return nil }
        if token.expires.timeIntervalSinceNow > 300 { return token.access }
        return await refreshed()?.access
    }

    /// Discord turned the token down (401): one refresh, else signed out.
    func tokenRejected() async -> String? {
        await refreshed()?.access
    }

    private func refreshed() async -> DiscordToken? {
        if let refreshTask { return await refreshTask.value }
        guard let refresh = token?.refresh, let clientID = DiscordApplication.ines.id else {
            dropToken()
            return nil
        }
        let task = Task<DiscordToken?, Never> {
            do {
                let fresh = try await Self.requestToken([
                    "client_id": clientID, "grant_type": "refresh_token", "refresh_token": refresh,
                ])
                store(fresh)
                return fresh
            } catch DiscordAuthError.refused {
                dropToken()
                return nil
            } catch {
                // Offline, say: keep the token, try again next time.
                return nil
            }
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func store(_ fresh: DiscordToken) {
        token = fresh
        DiscordTokenStore.save(fresh)
        state = .signedIn
        onChange?()
    }

    private func dropToken() {
        token = nil
        DiscordTokenStore.delete()
        state = .failed("Discord signed Inès out. Sign in again.")
        onChange?()
    }

    // MARK: - HTTP

    private nonisolated static func requestToken(_ form: [String: String]) async throws -> DiscordToken {
        let (data, status) = try await post("/oauth2/token", form: form)
        guard status == 200 else {
            NSLog("Inès: Discord token request \(status): \(String(decoding: data.prefix(300), as: UTF8.self))")
            throw (400..<500).contains(status) ? DiscordAuthError.refused : DiscordAuthError.status(status)
        }
        struct Reply: Decodable {
            var access_token: String
            var refresh_token: String?
            var expires_in: Double?
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return DiscordToken(
            access: reply.access_token,
            refresh: reply.refresh_token,
            expires: .now.addingTimeInterval(reply.expires_in ?? 604_800)
        )
    }

    /// The token endpoints only take form bodies.
    private nonisolated static func post(_ path: String, form: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: URL(string: api + path)!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(form
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: - PKCE

    private static func randomString(bytes count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes).base64URL
    }

    private static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }
}

nonisolated enum DiscordAuthError: Error {
    /// Discord said no (a used code, a revoked refresh token).
    case refused
    case status(Int)
}

nonisolated struct DiscordToken: Codable, Sendable {
    var access: String
    var refresh: String?
    var expires: Date
}

private extension Data {
    nonisolated var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Keychain

private nonisolated enum DiscordTokenStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Inès Discord",
        kSecAttrAccount as String: "oauth",
    ]

    static func load() -> DiscordToken? {
        var item: CFTypeRef?
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(DiscordToken.self, from: data)
    }

    static func save(_ token: DiscordToken) {
        guard let data = try? JSONEncoder().encode(token) else { return }
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
