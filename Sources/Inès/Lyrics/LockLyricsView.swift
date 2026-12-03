//
//  LockLyricsView.swift
//  Inès
//
//  The lock screen's lyrics column, beside the cover (see
//  `LockCoverScreen.lyricsFrame`). The line being sung sits level with the
//  cover's middle in bold white; the lines either side of it are dimmed and
//  softly blurred, and fade out towards the column's top and bottom.
//
//  When the next line comes up the column glides up: the old line blurs and
//  dims as it leaves the middle, the new one comes into focus, and the lines
//  below follow a beat apart, a soft cascade. Long intros and instrumental
//  breaks get three breathing dots in the middle until the singing resumes.
//
//  Pointing at a line brings it into focus; clicking it seeks there.
//

import SwiftUI

struct LockLyricsView: View {
    let track: NowPlaying
    /// nil while they're looked up: the dots breathe in the middle.
    let lyrics: SyncedLyrics?
    /// The lines' type size, in points.
    let fontSize: CGFloat
    var onSeek: (TimeInterval) -> Void

    /// Lines light up this much ahead of their time: the glide takes a
    /// moment, and lyrics read as on time only when they're a hair early.
    private static let lead: TimeInterval = 0.35

    var body: some View {
        let rows = lyrics.map(LyricsRow.rows(for:)) ?? [LyricsRow.waiting]
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !track.isPlaying)) { context in
            let position = track.elapsed(at: context.date) + Self.lead
            let active = LyricsRow.activeIndex(in: rows, at: position)
            LyricsColumn(
                rows: rows,
                active: active,
                progress: active.map { rows[$0].progress(at: position) } ?? 0,
                time: context.date.timeIntervalSinceReferenceDate,
                fontSize: fontSize,
                onSeek: onSeek
            )
        }
        // A new song's lyrics come in fresh, rather than gliding from the last one's.
        .id("\(track.id)|\(lyrics?.source ?? "waiting")")
        .transition(.lyricsSwap)
    }
}

// MARK: - Rows

/// A line, or the dots standing in for one (an intro, a break, or lyrics
/// still on their way).
struct LyricsRow: Identifiable {
    enum Kind {
        case line(LyricLine)
        /// Until `end`.
        case dots(end: TimeInterval)
    }

    let id: Int
    /// When it becomes the active row.
    let time: TimeInterval
    let kind: Kind

    var isDots: Bool {
        if case .dots = kind { return true }
        return false
    }

    /// How far through its time a row of dots is, 0…1.
    func progress(at position: TimeInterval) -> Double {
        guard case let .dots(end) = kind, end.isFinite, end > time else { return 0 }
        return min(max((position - time) / (end - time), 0), 1)
    }

    /// While the lyrics are looked up.
    static let waiting = LyricsRow(id: -2, time: -.infinity, kind: .dots(end: .infinity))

    /// An intro longer than this gets dots.
    private static let introGap: TimeInterval = 4
    /// A gap between lines longer than this is a break…
    private static let breakGap: TimeInterval = 13
    /// …that starts this long after the line before it (which is still being
    /// sung for a while).
    private static let lineHold: TimeInterval = 6

    static func rows(for lyrics: SyncedLyrics) -> [LyricsRow] {
        let lines = lyrics.lines
        var rows: [LyricsRow] = []
        if let first = lines.first, first.time > introGap {
            rows.append(LyricsRow(id: -1, time: 0, kind: .dots(end: first.time)))
        }
        for (index, line) in lines.enumerated() {
            rows.append(LyricsRow(id: line.id, time: line.time, kind: .line(line)))
            if index + 1 < lines.count, lines[index + 1].time - line.time > breakGap {
                rows.append(LyricsRow(id: 100_000 + line.id, time: line.time + lineHold,
                                      kind: .dots(end: lines[index + 1].time)))
            }
        }
        return rows
    }

    /// The last row that has begun at `position` (nil before the first).
    static func activeIndex(in rows: [LyricsRow], at position: TimeInterval) -> Int? {
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if rows[mid].time <= position { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }
}

// MARK: - Column

private struct LyricsColumn: View {
    let rows: [LyricsRow]
    let active: Int?
    /// Through the active row, when it's dots.
    let progress: Double
    /// For the dots' breathing.
    let time: TimeInterval
    let fontSize: CGFloat
    var onSeek: (TimeInterval) -> Void

    /// Measured heights of the line rows, by row id.
    @State private var heights: [Int: CGFloat] = [:]
    @State private var hovered: Int?

    /// The glide from line to line.
    static let glide = Animation.spring(response: 0.62, dampingFraction: 0.86)
    /// Each line below the new one sets off this much after the one above.
    private static let stagger: Double = 0.045
    /// Rows drawn either side of the active one.
    private static let above = 4, below = 7

    private var spacing: CGFloat { (fontSize * 0.62).rounded() }
    private var dotsHeight: CGFloat { (fontSize * 1.15).rounded() }

    var body: some View {
        GeometryReader { geo in
            let a = active ?? -1
            let tops = self.tops(anchor: geo.size.height / 2, active: a)
            ZStack(alignment: .topLeading) {
                ForEach(visibleRange(active: a), id: \.self) { index in
                    let row = rows[index]
                    rowView(row, distance: index - a, width: geo.size.width)
                        .offset(y: tops[index] ?? 0)
                        .animation(Self.glide.delay(index > a ? Double(min(index - a, 5)) * Self.stagger : 0), value: a)
                        .transition(.opacity.animation(.easeInOut(duration: 0.3)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.16), radius: 10, y: 2)
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.18),
                    .init(color: .black, location: 0.82),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func visibleRange(active a: Int) -> [Int] {
        guard !rows.isEmpty else { return [] }
        let lower = max(0, a - Self.above)
        let upper = min(rows.count - 1, a + Self.below)
        return lower <= upper ? Array(lower ... upper) : []
    }

    // MARK: Layout

    private func height(_ index: Int, active a: Int) -> CGFloat {
        let row = rows[index]
        if row.isDots { return index == a ? dotsHeight : 0 }
        return heights[row.id] ?? (fontSize * 1.25).rounded()
    }

    private func gap(_ index: Int, active a: Int) -> CGFloat {
        rows[index].isDots && index != a ? 0 : spacing
    }

    /// Each visible row's top: the active one centred on `anchor`, the rest
    /// stacked above and below it. Before the first row, the first sits
    /// just under the middle.
    private func tops(anchor: CGFloat, active a: Int) -> [Int: CGFloat] {
        var tops: [Int: CGFloat] = [:]
        let range = visibleRange(active: a)
        guard let first = range.first, let last = range.last else { return tops }

        var y: CGFloat
        if a >= 0 {
            let top = (anchor - height(a, active: a) / 2).rounded()
            tops[a] = top
            y = top + height(a, active: a) + gap(a, active: a)
        } else {
            y = anchor + spacing / 2
        }
        if a + 1 <= last {
            for index in max(a + 1, first) ... last {
                tops[index] = y
                y += height(index, active: a) + gap(index, active: a)
            }
        }
        if a > first {
            y = tops[a] ?? anchor
            for index in stride(from: a - 1, through: first, by: -1) {
                y -= height(index, active: a) + gap(index, active: a)
                tops[index] = y
            }
        }
        return tops
    }

    // MARK: Rows

    @ViewBuilder
    private func rowView(_ row: LyricsRow, distance: Int, width: CGFloat) -> some View {
        switch row.kind {
        case let .line(line):
            lineView(line, rowID: row.id, distance: distance, width: width)
        case .dots:
            LyricsDots(size: fontSize * 0.3, progress: progress, time: time)
                .frame(width: width, height: dotsHeight, alignment: .leading)
                .opacity(distance == 0 ? 1 : 0)
                .scaleEffect(distance == 0 ? 1 : 0.6, anchor: .leading)
        }
    }

    private func lineView(_ line: LyricLine, rowID: Int, distance: Int, width: CGFloat) -> some View {
        let isActive = distance == 0
        let isHovered = hovered == rowID && !isActive
        let far = abs(distance)
        let opacity: Double = isActive ? 1 : isHovered ? 0.75 : far == 1 ? 0.34 : far == 2 ? 0.24 : 0.16
        let blur: CGFloat = isActive || isHovered ? 0 : far == 1 ? 2.4 : far == 2 ? 3.6 : 4.6

        return VStack(alignment: .leading, spacing: fontSize * 0.12) {
            Text(line.text)
                .font(.system(size: fontSize, weight: .bold))
            if let translation = line.translation, !translation.isEmpty, translation != line.text {
                Text(translation)
                    .font(.system(size: fontSize * 0.62, weight: .semibold))
                    .opacity(0.8)
            }
        }
        .lineSpacing(fontSize * 0.04)
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[rowID] = $0.rounded() }
        .scaleEffect(isActive ? 1 : 0.96, anchor: .leading)
        .blur(radius: blur)
        .opacity(opacity)
        .animation(.easeOut(duration: 0.2), value: isHovered)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = rowID } else if hovered == rowID { hovered = nil }
        }
        .onTapGesture { onSeek(line.time) }
        .pointerStyle(.link)
    }
}

// MARK: - Dots

/// Three dots breathing gently, lighting up one by one as the break runs
/// out (or just breathing, while the lyrics are on their way).
private struct LyricsDots: View {
    let size: CGFloat
    /// Through the break, 0…1.
    let progress: Double
    let time: TimeInterval

    var body: some View {
        let breath = 1 + 0.08 * sin(time * 2 * .pi / 2.4)
        HStack(spacing: size * 0.7) {
            ForEach(0 ..< 3) { index in
                let lit = min(max(progress * 3 - Double(index), 0), 1)
                Circle()
                    .fill(.white)
                    .frame(width: size, height: size)
                    .opacity(0.35 + 0.65 * lit)
            }
        }
        .scaleEffect(breath, anchor: .leading)
        // The last moment of a break: they swell, then hand over to the line.
        .scaleEffect(progress > 0.94 ? 1.12 : 1, anchor: .leading)
        .animation(.easeOut(duration: 0.25), value: progress > 0.94)
    }
}

// MARK: - Transitions

private struct LyricsSwapModifier: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 10 : 0)
            .opacity(active ? 0 : 1)
            .offset(y: active ? 14 : 0)
    }
}

extension AnyTransition {
    /// One song's lyrics blurring away as the next one's rise in.
    static var lyricsSwap: AnyTransition {
        .modifier(active: LyricsSwapModifier(active: true), identity: LyricsSwapModifier(active: false))
            .animation(.easeInOut(duration: 0.45))
    }

    /// The column coming out from behind the cover as it moves aside, and
    /// going back behind it.
    static var lyricsReveal: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: LyricsRevealModifier(active: true), identity: LyricsRevealModifier(active: false))
                .animation(.spring(response: 0.7, dampingFraction: 0.9).delay(0.16)),
            removal: .modifier(active: LyricsRevealModifier(active: true), identity: LyricsRevealModifier(active: false))
                .animation(.easeIn(duration: 0.26))
        )
    }
}

private struct LyricsRevealModifier: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 14 : 0)
            .opacity(active ? 0 : 1)
            .offset(x: active ? -36 : 0)
    }
}
