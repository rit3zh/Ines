//
//  SettingsWindowController.swift
//  Inès
//
//  Inès's bloom in the menu bar. Clicking it opens (or brings back) the
//  settings window; right-clicking offers Settings… and Quit. While the
//  window is open Inès shows in the Dock and the app switcher like any app,
//  and goes back to living in the menu bar when it closes.
//

import AppKit
import SwiftUI

final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let service: NowPlayingService
    private let lyrics: LyricsController
    private let discord: DiscordController
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private let model = SettingsModel()

    init(service: NowPlayingService, lyrics: LyricsController, discord: DiscordController) {
        self.service = service
        self.lyrics = lyrics
        self.discord = discord
    }

    func start() {
        guard statusItem == nil else { return }
        // Made before the now playing item, so the song sits to its left.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "InesSettings"
        if let button = item.button {
            let image = NSImage(named: "MenuBarIcon")
            image?.isTemplate = true
            button.image = image
            button.setAccessibilityLabel("Inès")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        #if DEBUG
        if UserDefaults.standard.bool(forKey: "InesOpenSettings") { show() }
        #endif
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if let window, window.isVisible, window.isKeyWindow {
            window.performClose(nil)
        } else {
            show()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Settings…", action: #selector(openFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Inès", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        // Back to opening the window on a plain click.
        statusItem?.menu = nil
    }

    @objc private func openFromMenu() { show() }

    // MARK: - Window

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// A sidebar and a detail side by side, as Finder's: the sidebar runs the
    /// window's full height under the window buttons, and the toolbar's
    /// title item (the pane's tile and name) starts where the detail does.
    private func makeWindow() -> NSWindow {
        let split = NSSplitViewController()
        split.splitView.isVertical = true

        let sidebar = NSHostingController(rootView: SettingsSidebar(model: model))
        sidebar.sizingOptions = []
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = SettingsLayout.sidebarWidth
        sidebarItem.maximumThickness = SettingsLayout.sidebarWidth
        split.addSplitViewItem(sidebarItem)

        let detail = NSHostingController(rootView: SettingsDetail(service: service, lyrics: lyrics, discord: discord, model: model))
        detail.sizingOptions = []
        split.addSplitViewItem(NSSplitViewItem(viewController: detail))

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsLayout.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = split
        window.title = "Inès"
        window.titleVisibility = .hidden
        let toolbar = NSToolbar(identifier: "InesSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.minSize = SettingsLayout.minSize
        window.setContentSize(SettingsLayout.size)
        window.isReleasedWhenClosed = false
        // Where it was last left; centred the first time.
        if !window.setFrameUsingName("InesSettings") { window.center() }
        window.setFrameAutosaveName("InesSettings")
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        // Back to the menu bar only.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: - Toolbar

    private static let titleItem = NSToolbarItem.Identifier("InesPaneTitle")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator, Self.titleItem, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == Self.titleItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        let host = NSHostingView(rootView: PaneHeader(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        item.view = host
        item.isBordered = false
        item.label = "Section"
        return item
    }
}
