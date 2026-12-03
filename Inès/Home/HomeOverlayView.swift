//
//  HomeOverlayView.swift
//  Inès
//
//  The desktop in artwork mode: the cover's gradient across the screen and
//  the cover in the middle, animated when the album has an animated cover.
//  At every song change the title and artist rise out of the bottom of the
//  cover — a blur fade over a soft scrim — stay a few seconds, and sink back
//  into it.
//
//  Hovering the cover (it has a window of its own above the desktop icons,
//  see `HomeScreenController`) dims it a touch and brings up three glass
//  bubbles — like, play/pause, next — with the title, which stays up for as
//  long as the pointer does. That's Canapé's desktop cover.
//
//  Every change is smooth: the whole thing blur-fades in and out, covers
//  dissolve into each other without dipping (see `DissolvingImage`), a new
//  animated cover's first frame dissolves in over the last one's, and a new
//  title replaces the old one with the same blur.
//

import AppKit
import SwiftUI

/// The gradient's window: the cover's colours across the screen, and the
/// shadows of the cover and the sticky player (each is in its own window,
/// above the icons).
struct HomeOverlayView: View {
    let service: NowPlayingService
    let wallpaper: WallpaperController
    let model: HomeOverlayModel

    static let showDuration: TimeInterval = 0.7
    /// Within `WallpaperController.fade`: the artwork is let go after that.
    static let hideDuration: TimeInterval = 0.45

    static func showAnimation(_ shown: Bool) -> Animation {
        shown ? .easeOut(duration: showDuration) : .easeInOut(duration: hideDuration)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                CoverGradient(backdrop: wallpaper.backdrop)
                    .frame(width: w, height: h)

                shadow(for: .cover, center: model.coverCenter, screen: geo.size, shown: model.isShown)
                // Floating over the windows, the player's window casts its
                // own shadow instead.
                shadow(for: .player, center: model.playerCenter, screen: geo.size,
                       shown: model.isShown && model.showsPlayer && !model.playerFloats)
            }
            .frame(width: w, height: h)
        }
        .opacity(model.isShown ? 1 : 0)
        .blur(radius: model.isShown ? 0 : 18)
        .animation(Self.showAnimation(model.isShown), value: model.isShown)
        .animation(Self.showAnimation(model.showsPlayer), value: model.showsPlayer)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// A widget's shadow, cast from a plate just inside it so none of the
    /// plate shows at its rounded corners. Here, not in the widget's window,
    /// so that window is exactly the widget and never takes a click meant
    /// for the desktop around it.
    private func shadow(for widget: HomeWidget, center: CGPoint?, screen: CGSize, shown: Bool) -> some View {
        let home = widget.centeredRect(on: screen)
        // Wherever it has been dragged to.
        let c = center ?? CGPoint(x: home.midX, y: home.midY)
        let rect = CGRect(x: c.x - home.width / 2, y: c.y - home.height / 2, width: home.width, height: home.height)
        let isPlayer = widget == .player
        return RoundedRectangle(cornerRadius: widget.cornerRadius(for: rect.size), style: .continuous)
            .fill(.black)
            .frame(width: rect.width - 4, height: rect.height - 4)
            .shadow(color: .black.opacity(isPlayer ? 0.36 : 0.3), radius: isPlayer ? 36 : 30, y: isPlayer ? 18 : 14)
            .position(x: rect.midX, y: rect.midY)
            .scaleEffect(shown ? 1 : 0.96, anchor: UnitPoint(x: rect.midX / max(screen.width, 1), y: rect.midY / max(screen.height, 1)))
            .opacity(shown ? 1 : 0)
    }
}

/// The cover's window: the cover, filling it.
struct HomeCoverView: View {
    let service: NowPlayingService
    let wallpaper: WallpaperController
    let model: HomeOverlayModel

    #if DEBUG
    /// `-InesHomeForceHover YES` holds the hover state, to look at it
    /// without a pointer.
    private static let forcesHover = UserDefaults.standard.bool(forKey: "InesHomeForceHover")
    #else
    private static let forcesHover = false
    #endif

    var body: some View {
        GeometryReader { geo in
            HomeCoverTile(
                service: service,
                wallpaper: wallpaper,
                side: geo.size.width,
                isLive: model.isShown,
                isOnScreen: model.isOnScreen,
                isHovered: model.isShown && (model.isHovered || Self.forcesHover)
            )
            .modifier(HomeWidgetChrome(shown: model.isShown, mover: model.mover))
        }
        .modifier(HomeWidgetFade(shown: model.isShown))
    }
}

/// The sticky player's window: the card, filling it.
struct HomePlayerView: View {
    let service: NowPlayingService
    let wallpaper: WallpaperController
    let model: HomeOverlayModel

    private var shown: Bool { model.isShown && model.showsPlayer }

    var body: some View {
        GeometryReader { geo in
            StickyPlayerView(service: service, wallpaper: wallpaper, model: model)
                .frame(width: geo.size.width, height: geo.size.height)
                .modifier(HomeWidgetChrome(shown: shown, mover: model.playerMover))
        }
        .modifier(HomeWidgetFade(shown: shown))
    }
}

/// A desktop widget settles into place as it comes into focus, and drags
/// anywhere, springing to the nearest spot. Clicks on its controls stay theirs.
private struct HomeWidgetChrome: ViewModifier {
    let shown: Bool
    let mover: HomeCoverMover?

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.96)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .onChanged { _ in if shown { mover?.dragChanged() } }
                    .onEnded { _ in mover?.dragEnded() }
            )
    }
}

/// The widgets' blur fade in and out.
private struct HomeWidgetFade: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .blur(radius: shown ? 0 : 18)
            .animation(HomeOverlayView.showAnimation(shown), value: shown)
            .ignoresSafeArea()
    }
}

// MARK: - Cover

/// The cover in the middle of the desktop, with the song's title coming and
/// going over its bottom edge.
struct HomeCoverTile: View {
    let service: NowPlayingService
    let wallpaper: WallpaperController
    let side: CGFloat
    /// The desktop shows artwork mode; nothing is taken from the decoder otherwise.
    var isLive: Bool
    /// Some of the desktop is on screen: the title only plays to someone.
    var isOnScreen: Bool
    /// The pointer is over the cover: controls and title up.
    var isHovered: Bool

    /// The title is up after a song change (it's also up while hovered).
    @State private var showsTitle = false
    @State private var titleTask: Task<Void, Never>?
    /// When the desktop was last covered up (distant past: it hasn't been
    /// seen since artwork mode came up, so the title is owed).
    @State private var coveredSince: Date = .distantPast

    private enum Timing {
        /// After the song changes: the cover's dissolve gets a head start.
        static let titleDelay: Duration = .milliseconds(350)
        static let titleHold: Duration = .milliseconds(4500)
        static let titleIn = Animation.smooth(duration: 0.65)
        static let titleOut = Animation.easeInOut(duration: 0.6)
        /// One title giving way to the next while it's up.
        static let titleSwap = Animation.smooth(duration: 0.5)
        /// Uncovering the desktop shows the title again only if it was
        /// covered at least this long: not every time a window moves.
        static let uncoverAfter: TimeInterval = 2.5
        /// The pointer arriving and leaving: leaving lets the title blur
        /// out at the pace a song-change title does.
        static let hoverIn = Animation.smooth(duration: 0.35)
        static let hoverOut = Animation.easeInOut(duration: 0.55)
    }

    /// Canapé's hover controls, as fractions of the cover's side: two small
    /// bubbles either side of a bigger play/pause, across the middle.
    private enum Controls {
        static let small: CGFloat = 0.195
        static let large: CGFloat = 0.26
        /// From the middle of play/pause to the middle of either neighbour.
        static let pitch: CGFloat = 0.29
        static let dim: Double = 0.16
    }

    static func radius(for side: CGFloat) -> CGFloat { (side * 0.075).rounded() }
    private var radius: CGFloat { Self.radius(for: side) }
    private var inset: CGFloat { (side * 0.06).rounded() }
    private var titleIsUp: Bool { showsTitle || isHovered }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // The still cover first: the animated one fades in over it once
            // it has a frame, and it's what's left if there is none.
            DissolvingImage(image: wallpaper.still, duration: 0.55) { still in
                Image(nsImage: still)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: side, height: side)
            }
            .frame(width: side, height: side)

            HomeVideoView(player: wallpaper.player, video: isLive ? wallpaper.video : nil)
                .frame(width: side, height: side)

            // Sits the cover back a touch under the controls.
            Color.black
                .opacity(isHovered ? Controls.dim : 0)
                .allowsHitTesting(false)

            // Darkens the bottom of the cover just enough to read white type.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.42),
                    .init(color: .black.opacity(0.22), location: 0.7),
                    .init(color: .black.opacity(0.5), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .opacity(titleIsUp ? 1 : 0)
            .allowsHitTesting(false)

            title

            controls
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(Timing.titleSwap, value: service.track?.id)
        .animation(isHovered ? Timing.hoverIn : Timing.hoverOut, value: isHovered)
        .onAppear { if isLive { flashTitle() } }
        .onChange(of: service.track?.id) { _, _ in
            // Skipping from the hover controls: the title is up already and
            // leaves with them, not a few seconds later on its own.
            if isHovered { hideTitle() } else { flashTitle() }
        }
        .onChange(of: isHovered) { _, hovered in
            // The pointer takes over the title: any flash still running is
            // dropped, so when it leaves the title goes with the controls.
            if hovered { titleTask?.cancel(); titleTask = nil; showsTitle = false }
        }
        .onChange(of: isLive) { _, live in
            if live {
                flashTitle()
            } else {
                coveredSince = .distantPast
                hideTitle()
            }
        }
        .onChange(of: isOnScreen) { _, onScreen in
            // Coming back to the desktop shows what's playing, as a song
            // change does.
            if onScreen {
                if Date.now.timeIntervalSince(coveredSince) > Timing.uncoverAfter { flashTitle() }
            } else {
                coveredSince = .now
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        // Always there and only faded, never added and removed: removed views
        // drop behind the cover in this ZStack (so they'd vanish instead of
        // fading), and the glass is costly to build on every hover.
        if let track = service.track {
            let small = (side * Controls.small).rounded()
            let large = (side * Controls.large).rounded()
            HStack(spacing: side * Controls.pitch - (small + large) / 2) {
                Group {
                    if let isFavorite = track.isFavorite {
                        FavoriteButton(isOn: isFavorite, size: side * 0.085, diameter: small, glass: .regular) {
                            service.send(.toggleFavorite)
                        }
                    } else {
                        // Spotify can't like tracks over AppleScript; shuffle instead.
                        ToggleControlButton(symbol: "shuffle", isOn: track.shuffle, size: side * 0.075, diameter: small, glass: .regular) {
                            service.send(.toggleShuffle)
                        }
                    }
                }
                PlayPauseButton(isPlaying: track.isPlaying, size: side * 0.1, diameter: large, glass: .regular) {
                    service.send(.playPause)
                }
                SkipButton(direction: .forward, size: side * 0.1, diameter: small, glass: .regular) {
                    service.send(.next)
                }
            }
            .frame(width: side, height: side)
            .modifier(HomeControlsModifier(active: !isHovered))
            .allowsHitTesting(isHovered)
            .zIndex(3)
        }
    }

    @ViewBuilder
    private var title: some View {
        // Like the controls, always there and faded in and out; only a new
        // song swaps it for another (with the same blur).
        if let track = service.track {
            // The same inset on both sides: the type never runs to the edge.
            let width = max(side - inset * 2, 1)
            ViewThatFits(in: .horizontal) {
                titleLines(track)
                // Too long: it runs on and fades out before the right inset
                // instead of ending in an ellipsis.
                titleLines(track)
                    .fixedSize()
                    .frame(width: width, alignment: .leading)
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: max(0, 1 - 28 / width)),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
            }
            .frame(width: width, alignment: .leading)
            .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
            .padding(.leading, inset)
            .padding(.bottom, inset * 0.85)
            .allowsHitTesting(false)
            .modifier(HomeTitleModifier(active: !titleIsUp))
            .id(track.id)
            // One title at a time: the old one blurs away quickly, then the
            // new one comes in, so the two never smear over each other.
            .transition(.asymmetric(
                insertion: .homeTitle.animation(Timing.titleSwap.delay(0.18)),
                removal: .homeTitle.animation(.easeIn(duration: 0.22))
            ))
            .zIndex(2)
        }
    }

    private func titleLines(_ track: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: side * 0.008) {
            Text(track.title)
                .font(.system(size: side * 0.064, weight: .semibold))
                .foregroundStyle(.white)
            Text(track.artist)
                .font(.system(size: side * 0.05, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
        }
        .lineLimit(1)
    }

    /// Brings the title up for a few seconds (or keeps it up a few more).
    private func flashTitle() {
        guard isLive, service.track != nil else { return }
        guard isOnScreen else {
            // Nobody to show it to: owed for when the desktop is uncovered.
            coveredSince = .distantPast
            return
        }
        titleTask?.cancel()
        titleTask = Task { @MainActor in
            if !showsTitle {
                try? await Task.sleep(for: Timing.titleDelay)
                guard !Task.isCancelled else { return }
                withAnimation(Timing.titleIn) { showsTitle = true }
            }
            try? await Task.sleep(for: Timing.titleHold)
            guard !Task.isCancelled else { return }
            withAnimation(Timing.titleOut) { showsTitle = false }
        }
    }

    private func hideTitle() {
        titleTask?.cancel()
        titleTask = nil
        withAnimation(Timing.titleOut) { showsTitle = false }
    }
}

/// The title's blur fade: it comes into focus as it rises a few points, and
/// blurs out as it sinks back.
private struct HomeTitleModifier: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 10 : 0)
            .opacity(active ? 0 : 1)
            .offset(y: active ? 6 : 0)
    }
}

/// The hover controls come up out of a slight shrink and fade back into it.
/// (No blur: the glass is AppKit's, which a SwiftUI blur doesn't reach.)
private struct HomeControlsModifier: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .scaleEffect(active ? 0.86 : 1)
    }
}

private extension AnyTransition {
    static var homeTitle: AnyTransition {
        .modifier(active: HomeTitleModifier(active: true), identity: HomeTitleModifier(active: false))
    }

}

// MARK: - Animated cover

/// The wallpaper player's frames, filling the cover's square. Transparent
/// until the video has a frame, so the still cover shows meanwhile.
private struct HomeVideoView: NSViewRepresentable {
    let player: WallpaperPlayer
    /// The video to show; nil lets go of the decoder and fades away.
    var video: URL?

    func makeNSView(context: Context) -> HomeVideoLayerView {
        let view = HomeVideoLayerView(player: player)
        view.setVideo(video)
        return view
    }

    func updateNSView(_ view: HomeVideoLayerView, context: Context) {
        view.setVideo(video)
    }

    static func dismantleNSView(_ view: HomeVideoLayerView, coordinator: ()) {
        view.setVideo(nil)
    }
}

/// Shows each decoded frame as plain layer contents (the decoder's
/// IOSurface, no copy). A new video's first frame dissolves in over the last
/// video's final frame, or over the still cover if there was none.
private final class HomeVideoLayerView: NSView, VideoFrameSurface {
    private weak var player: WallpaperPlayer?
    private var video: URL?
    private var hasFrame = false
    private let videoLayer = CALayer()

    private static let fade: CFTimeInterval = 0.55

    init(player: WallpaperPlayer) {
        self.player = player
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        videoLayer.contentsGravity = .resizeAspectFill
        videoLayer.masksToBounds = true
        videoLayer.opacity = 0
        videoLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(videoLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        layer?.sublayers?.forEach { if $0 !== videoLayer { $0.frame = bounds } }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        videoLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    func setVideo(_ url: URL?) {
        guard url != video else { return }
        if video != nil { player?.detach(self) }
        video = url
        hasFrame = false
        if url != nil {
            player?.attach(self)
        } else {
            // No animated cover any more: fade to the still beneath.
            animateOpacity(of: videoLayer, to: 0)
        }
    }

    func show(_ buffer: CVReadOnlyPixelBuffer) {
        guard let video, player?.url == video,
              let surface = buffer.withUnsafeBuffer({ CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() })
        else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !hasFrame {
            hasFrame = true
            if videoLayer.opacity > 0, let last = videoLayer.contents {
                // The last video's final frame stays on top, opaque, and fades
                // away off the new one: never a dip to what's beneath.
                let ghost = CALayer()
                ghost.frame = videoLayer.frame
                ghost.contents = last
                ghost.contentsGravity = videoLayer.contentsGravity
                ghost.contentsScale = videoLayer.contentsScale
                ghost.masksToBounds = true
                layer?.insertSublayer(ghost, above: videoLayer)
                animateOpacity(of: ghost, to: 0) { [weak ghost] in ghost?.removeFromSuperlayer() }
            } else {
                animateOpacity(of: videoLayer, to: 1)
            }
        }
        videoLayer.contents = surface
        CATransaction.commit()
    }

    private func animateOpacity(of layer: CALayer, to target: Float, completion: (() -> Void)? = nil) {
        let from = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = target
        animation.duration = Self.fade
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.opacity = target
        layer.add(animation, forKey: "fade")
        CATransaction.commit()
    }
}
