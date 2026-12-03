//
//  MenuBarController.swift
//  Inès
//
//  The now playing status item (after inspo-videos/status-bar.mov): the
//  song, "Title • Artist", in the menu bar beside the settings icon, gliding
//  along when it's too long for the item. Display only: clicking it does
//  nothing.
//
//  Only there while something plays, and only while "Now playing in menu
//  bar" is on (on unless switched off).
//

import AppKit
import SwiftUI

final class MenuBarController: NSObject {
    private let service: NowPlayingService
    private var statusItem: NSStatusItem?
    private var observers: [NSObjectProtocol] = []
    /// The switch as last seen: any defaults write posts the notification
    /// (the status item's own visibility among them), so only a change of
    /// the switch itself is acted on.
    private var lastEnabled: Bool?

    /// The widest the item gets; a longer song glides along inside it.
    static let maxWidth: CGFloat = 170

    init(service: NowPlayingService) {
        self.service = service
    }

    func start() {
        guard observers.isEmpty else { return }
        // The menu's switch.
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isEnabled != self.lastEnabled else { return }
                self.update()
            }
        })
        trackService()
        update()
    }

    private var isEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.menuBarPlayer) as? Bool ?? true
    }

    private func trackService() {
        withObservationTracking {
            // The song's words (not its position, which changes all the time).
            _ = service.track?.title
            _ = service.track?.artist
        } onChange: { [weak self] in
            guard let self else { return }
            // Fires before the change lands; read the new value a beat later.
            Task { @MainActor in
                self.trackService()
                self.update()
            }
        }
    }

    private func update() {
        lastEnabled = isEnabled
        guard isEnabled, let track = service.track else {
            setVisible(false)
            return
        }
        installIfNeeded()
        setVisible(true)

        // As wide as the song, up to the cap.
        let text = MenuBarLabel.text(for: track) as NSString
        let width = ceil(text.size(withAttributes: [.font: MenuBarLabel.font]).width) + MenuBarLabel.inset * 2
        let length = min(width, Self.maxWidth)
        if statusItem?.length != length { statusItem?.length = length }
    }

    /// Only on a change: setting it writes the item's visibility to the
    /// defaults (it has an autosave name), which posts
    /// `UserDefaults.didChangeNotification` straight back to us, on the same
    /// stack. Setting it every time recursed until the stack ran out.
    private func setVisible(_ visible: Bool) {
        guard let statusItem, statusItem.isVisible != visible else { return }
        statusItem.isVisible = visible
    }

    private func installIfNeeded() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: Self.maxWidth)
        item.autosaveName = "InesNowPlaying"
        statusItem = item

        guard let button = item.button else { return }
        button.title = ""
        button.image = nil
        // Display only: no action, and no highlight on a click.
        (button.cell as? NSButtonCell)?.highlightsBy = []
        button.setAccessibilityLabel("Now Playing")

        let host = MenuBarLabelHost(rootView: MenuBarLabel(service: service))
        host.sizingOptions = []
        host.frame = button.bounds
        host.autoresizingMask = [.width, .height]
        button.addSubview(host)
    }
}

/// The status item's label: clicks fall through to the (inert) button.
private final class MenuBarLabelHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
