//
//  DiscordIPC.swift
//  Inès
//
//  The Discord app's local socket, as its own Rich Presence SDK uses it: a
//  Unix socket at $TMPDIR/discord-ipc-N, speaking frames of an opcode and a
//  length (both little-endian UInt32) followed by that much JSON. A
//  handshake with an application's ID answers with READY, which carries the
//  signed-in user, so Inès can show the account without any sign-in of its
//  own. After that SET_ACTIVITY sets (or, with no activity, clears) what the
//  profile shows. No token is involved: Discord trusts what runs on the Mac.
//

import Foundation
import Network

/// The signed-in Discord account, as READY reports it.
nonisolated struct DiscordUser: Codable, Equatable, Sendable {
    var id: String
    var username: String
    var globalName: String?
    var avatar: String?

    enum CodingKeys: String, CodingKey {
        case id, username, avatar
        case globalName = "global_name"
    }

    /// The name people see: the display name, else the username.
    var displayName: String { globalName?.isEmpty == false ? globalName! : username }

    /// Their avatar (the still frame of an animated one), or Discord's
    /// default for accounts without one.
    var avatarURL: URL? {
        if let avatar {
            return URL(string: "https://cdn.discordapp.com/avatars/\(id)/\(avatar).png?size=160")
        }
        let index = ((UInt64(id) ?? 0) >> 22) % 6
        return URL(string: "https://cdn.discordapp.com/embed/avatars/\(index).png")
    }
}

nonisolated enum DiscordIPCError: Error, Equatable {
    /// No Discord app is listening (it isn't open).
    case notRunning
    /// Discord closed the connection, with its reason (a wrong app ID, say).
    case closed(code: Int, message: String)
    case malformed
}

/// One connection to the Discord app, for one application ID.
final class DiscordIPC {
    let clientID: String
    /// Discord went away (quit, or closed the socket on us).
    var onClose: (() -> Void)?

    private var connection: NWConnection?
    private var isClosed = false

    private enum Opcode: UInt32 {
        case handshake = 0, frame = 1, close = 2, ping = 3, pong = 4
    }

    private static let handshakeTimeout: Duration = .seconds(20)

    init(clientID: String) {
        self.clientID = clientID
    }

    /// Connects and shakes hands; returns the signed-in user.
    func connect() async throws -> DiscordUser {
        var lastError: Error = DiscordIPCError.notRunning
        for path in Self.socketPaths() {
            do {
                let connection = try await open(path)
                self.connection = connection
                try await send(.handshake, ["v": 1, "client_id": clientID])
                // Starting up offline, Discord can sit on the handshake for
                // a minute or more: give up and let the caller try again.
                let timeout = Task { [weak connection] in
                    try? await Task.sleep(for: Self.handshakeTimeout)
                    guard !Task.isCancelled else { return }
                    connection?.cancel()
                }
                defer { timeout.cancel() }
                let user = try await awaitReady()
                listen()
                return user
            } catch {
                connection?.cancel()
                connection = nil
                lastError = error
                // A wrong app ID won't be right on the next socket either.
                if case DiscordIPCError.closed = error { throw error }
            }
        }
        throw lastError
    }

    /// Sets what the profile shows; nil clears it.
    func setActivity(_ activity: [String: Any]?) async throws {
        var args: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier)]
        args["activity"] = activity ?? NSNull()
        try await send(.frame, ["cmd": "SET_ACTIVITY", "args": args, "nonce": UUID().uuidString])
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        if let connection {
            // Say goodbye so Discord drops the presence at once.
            let goodbye = Self.frame(.close, (try? JSONSerialization.data(withJSONObject: [:])) ?? Data())
            connection.send(content: goodbye, completion: .contentProcessed { _ in connection.cancel() })
        }
        connection = nil
    }

    // MARK: - Socket

    /// Resumes a continuation only the first time.
    private final class Once {
        private var done = false
        func run(_ work: () -> Void) {
            guard !done else { return }
            done = true
            work()
        }
    }

    /// Where Discord (and its Canary and PTB builds) listen: the first free
    /// slot of ten, in the user's temporary folder.
    private static func socketPaths() -> [String] {
        let base = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let folder = URL(fileURLWithPath: base)
        return (0..<10)
            .map { folder.appending(path: "discord-ipc-\($0)").path }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    private func open(_ path: String) async throws -> NWConnection {
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                // (Called on the main queue, as started below.)
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        once.run { continuation.resume() }
                    case .waiting, .failed:
                        // A socket file with no one behind it: Discord isn't open.
                        once.run {
                            connection.cancel()
                            continuation.resume(throwing: DiscordIPCError.notRunning)
                        }
                    case .cancelled:
                        once.run { continuation.resume(throwing: DiscordIPCError.notRunning) }
                    default:
                        break
                    }
                }
            }
            connection.start(queue: .main)
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                MainActor.assumeIsolated { self?.didClose() }
            default:
                break
            }
        }
        return connection
    }

    private func didClose() {
        guard !isClosed else { return }
        isClosed = true
        connection?.cancel()
        connection = nil
        onClose?()
    }

    // MARK: - Frames

    private static func frame(_ opcode: Opcode, _ body: Data) -> Data {
        var data = Data(capacity: 8 + body.count)
        withUnsafeBytes(of: opcode.rawValue.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(body.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(body)
        return data
    }

    private func send(_ opcode: Opcode, _ payload: [String: Any]) async throws {
        guard let connection else { throw DiscordIPCError.notRunning }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = Self.frame(opcode, body)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private func receive(_ count: Int) async throws -> Data {
        guard let connection else { throw DiscordIPCError.notRunning }
        if count == 0 { return Data() }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: isComplete ? DiscordIPCError.notRunning : DiscordIPCError.malformed)
                }
            }
        }
    }

    private func readFrame() async throws -> (opcode: UInt32, json: [String: Any]) {
        let header = try await receive(8)
        let opcode = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self).littleEndian }
        let length = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian }
        guard length < 1 << 20 else { throw DiscordIPCError.malformed }
        let body = try await receive(Int(length))
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        return (opcode, json)
    }

    private func awaitReady() async throws -> DiscordUser {
        while true {
            let (opcode, json) = try await readFrame()
            switch Opcode(rawValue: opcode) {
            case .close:
                throw DiscordIPCError.closed(code: json["code"] as? Int ?? 0, message: json["message"] as? String ?? "")
            case .frame where json["evt"] as? String == "READY":
                guard let data = json["data"] as? [String: Any],
                      let user = data["user"],
                      let encoded = try? JSONSerialization.data(withJSONObject: user),
                      let decoded = try? JSONDecoder().decode(DiscordUser.self, from: encoded)
                else { throw DiscordIPCError.malformed }
                return decoded
            case .frame where json["evt"] as? String == "ERROR":
                let data = json["data"] as? [String: Any]
                throw DiscordIPCError.closed(code: data?["code"] as? Int ?? 0, message: data?["message"] as? String ?? "")
            default:
                continue
            }
        }
    }

    /// Answers pings and notices errors and goodbyes, for as long as the
    /// connection lasts.
    private func listen() {
        Task { [weak self] in
            while let self, !self.isClosed {
                do {
                    let (opcode, json) = try await self.readFrame()
                    switch Opcode(rawValue: opcode) {
                    case .ping:
                        try? await self.send(.pong, json)
                    case .close:
                        self.didClose()
                    case .frame where json["evt"] as? String == "ERROR":
                        NSLog("Inès: Discord refused the presence: \(json["data"] ?? "")")
                    default:
                        break
                    }
                } catch {
                    self.didClose()
                }
            }
        }
    }
}
