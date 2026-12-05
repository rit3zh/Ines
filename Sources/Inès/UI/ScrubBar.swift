//
//  ScrubBar.swift
//  Inès
//
//  Seek bar modelled on inspo/SeekBar:
//  • Hold-and-drag only. A tap never seeks (the gesture needs real movement).
//  • Relative dragging: the value moves by how far you drag from where you
//    grabbed it, it doesn't jump to the pointer (SeekBar's `dragStartOffset`).
//  • While editing the track grows taller and widens outward (SeekBar's
//    "animate with" sample: trackHeight ↑, horizontal padding ↓).
//  Plus Apple's rubber-band stretch when dragging past either end.
//

import SwiftUI

struct ScrubBar: View {
    let track: NowPlaying
    var accent: Color = .white
    /// The times under the bar's two ends (the sticky player), instead of
    /// either side of it.
    var timesBelow = false
    /// The bar's thickness at rest; it grows by `editGrowth` while dragged.
    var barHeight: CGFloat = 7
    var timeSize: CGFloat = 11
    /// How bright the times are at rest (full while dragging).
    var timeOpacity: Double = 0.92
    var onSeek: (TimeInterval) -> Void

    /// Fraction while editing, nil otherwise.
    @State private var editValue: Double?
    /// Fraction at the moment the drag began.
    @State private var startValue: Double = 0
    /// Rubber-banded overshoot past either end, in points (+ right, − left).
    @State private var stretch: CGFloat = 0
    @State private var isHovering = false

    private var isEditing: Bool { editValue != nil }

    private static let editGrowth: CGFloat = 4
    private static let widen: CGFloat = 6
    private static let spring = Animation.spring(response: 0.34, dampingFraction: 0.86)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let duration = max(track.duration, 0.001)
            let fraction = min(max(editValue ?? liveFraction(at: context.date), 0), 1)
            let shown = fraction * duration

            if timesBelow {
                VStack(spacing: timeSize * 0.15) {
                    bar(fraction: fraction)
                    HStack {
                        time(seconds: shown)
                        Spacer(minLength: 8)
                        time(seconds: duration - shown, remaining: true)
                    }
                    // Nudged outward with the bar as it widens.
                    .padding(.horizontal, isEditing ? -Self.widen : 0)
                }
            } else {
                HStack(spacing: 10) {
                    time(seconds: shown)
                        .offset(x: isEditing ? -2 : 0)
                    bar(fraction: fraction)
                    time(seconds: duration - shown, remaining: true)
                        .offset(x: isEditing ? 2 : 0)
                }
            }
        }
        // Moves as one piece when the card around it springs to a new
        // layout (artwork mode on and off). Without it SwiftUI animates each
        // label's on-screen position on its own, and a label whose seconds
        // tick over mid-spring was re-animated by the digit roll's 0.3s
        // snappy curve: it raced ahead of the bar to its new spot and the
        // card caught up with it after.
        .geometryGroup()
        .animation(Self.spring, value: isEditing)
    }

    // MARK: Pieces

    /// A time label whose digits roll as they change: every tick while
    /// playing, live while dragging, and on release. Keyed to the whole
    /// seconds shown, so the roll runs in the right direction (up when the
    /// value grows, down when it shrinks) and the label never crossfades.
    private func time(seconds: TimeInterval, remaining: Bool = false) -> some View {
        let whole = max(0, Int(seconds.rounded(.down)))
        return Text((remaining ? "−" : "") + ScrubBar.format(seconds))
            .font(.system(size: timeSize, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(isEditing ? 1 : timeOpacity))
            .fixedSize()
            .contentTransition(.numericText(value: Double(whole)))
            // Its own animation, so a change always rolls: the timeline's
            // ticks and drag updates otherwise arrive unanimated, and the
            // release spring would blur the digits instead.
            .animation(Self.digitRoll, value: whole)
    }

    private static let digitRoll = Animation.snappy(duration: 0.3)

    private func bar(fraction: Double) -> some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = isEditing ? barHeight + Self.editGrowth : barHeight

            ZStack {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(.white.opacity(isEditing ? 0.48 : isHovering ? 0.44 : 0.4))
                    Rectangle()
                        .fill(fill)
                        .frame(width: (width + (isEditing ? Self.widen * 2 : 0)) * fraction)
                        .animation(isEditing ? nil : .linear(duration: 0.25), value: fraction)
                }
                .frame(height: height)
                .clipShape(Capsule())
                .padding(.horizontal, isEditing ? -Self.widen : 0)
                .shadow(color: accent.opacity(isEditing ? 0.3 : 0), radius: 6)
                .scaleEffect(
                    x: 1 + abs(stretch) / width,
                    y: 1 - min(abs(stretch) / 70, 0.18),
                    anchor: stretch >= 0 ? .leading : .trailing
                )

                // Unscaled hit target, taller than the bar for easy grabbing.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(drag(width: width))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: max(18, barHeight + 11))
        .onHover { isHovering = $0 }
    }

    private var fill: some ShapeStyle {
        // Translucent at the start, solid at the playhead: the start picks up
        // the colour behind the glass, like the reference.
        LinearGradient(
            colors: [.white.opacity(isEditing ? 0.85 : 0.78), .white],
            startPoint: .leading, endPoint: .trailing
        )
    }

    // MARK: Gesture

    private func drag(width: CGFloat) -> some Gesture {
        // minimumDistance > 0: a click/tap never starts editing, so it can't seek.
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .onChanged { value in
                if editValue == nil {
                    startValue = liveFraction(at: .now)
                    withAnimation(Self.spring) { editValue = startValue }
                }
                let raw = startValue + Double(value.translation.width / width)
                editValue = min(max(raw, 0), 1)
                let overshoot = raw < 0 ? raw * width : raw > 1 ? (raw - 1) * width : 0
                stretch = Self.rubberBand(overshoot)
            }
            .onEnded { _ in
                if let editValue {
                    onSeek(editValue * track.duration)
                }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) {
                    editValue = nil
                    stretch = 0
                }
            }
    }

    // MARK: Helpers

    private func liveFraction(at date: Date) -> Double {
        track.duration > 0 ? track.elapsed(at: date) / track.duration : 0
    }

    /// iOS-style resistance: free at first, asymptotically capped.
    private static func rubberBand(_ overshoot: CGFloat, limit: CGFloat = 12) -> CGFloat {
        guard overshoot != 0 else { return 0 }
        let magnitude = limit * (1 - exp(-abs(overshoot) / (limit * 2.5)))
        return overshoot < 0 ? -magnitude : magnitude
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
