import FWordCore
import SwiftUI

/// Caches the layout so it is only recomputed when the song, width or zoom changes
/// (not on every playhead update).
@MainActor
final class LayoutCache {
    private var key: (Int, UUID, CGFloat, CGFloat)?
    private var cached: NotationLayout?

    func layout(for c: Composition, revision: Int, width: CGFloat, zoom: CGFloat) -> NotationLayout {
        if let key, let cached, key.0 == revision, key.1 == c.id, abs(key.2 - width) < 0.5, key.3 == zoom { return cached }
        let l = NotationLayout(composition: c, availableWidth: Double(max(200, width)), scale: Double(zoom))
        key = (revision, c.id, width, zoom)
        cached = l
        return l
    }
}

/// Where the user tapped in edit mode: the time under the finger and which part of the system.
struct ScoreTap {
    enum Region: Equatable {
        /// A line or space of the standard staff (0 = bottom line, 2 per staff space).
        case staff(step: Int)
        /// A TAB string (1 = high E).
        case tab(string: Int)
        /// The rhythm row under the TAB.
        case rhythm
    }
    var tick: Int
    var region: Region
    /// The note or rest the tap landed on, if any (its start is `tick`).
    var item: LayoutItem?
}

/// Standard notation + TAB, drawn from the composition. Both staves come from the same
/// layout items, so they are always in sync. Tap a note (in either staff) to select it.
/// With `onEditTap` set (edit mode) a tap reports the time, staff line or TAB string instead.
struct ScoreView: View {
    let composition: Composition
    let revision: Int
    var zoom: CGFloat = 1
    var highlight: ScoreHighlight
    var autoScroll: Bool
    /// Snap for edit taps that do not land on a note (ticks).
    var editGrid: Int = Ticks.sixteenth
    var onEditTap: ((ScoreTap) -> Void)? = nil
    /// A tap on a chord symbol above the staff (chord change).
    var onChordTap: ((UUID) -> Void)? = nil
    var onSelect: (LayoutItem?) -> Void

    @State private var cache = LayoutCache()

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width - 24
            let layout = cache.layout(for: composition, revision: revision, width: width, zoom: zoom)
            let info = ScoreHeaderInfo(composition)
            let playingSystem = highlight.playheadTick.map { layout.systemIndex(forTick: Int($0)) }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(layout.systems) { system in
                            let metrics = ScoreMetrics.forSystem(system, zoom: zoom)
                            SystemCanvas(system: system, metrics: metrics, info: info, highlight: highlight,
                                         isFirst: system.index == 0, songEndTick: composition.totalTicks,
                                         editGrid: editGrid, onEditTap: onEditTap, onChordTap: onChordTap, onSelect: onSelect)
                                .frame(width: width, height: metrics.height)
                                .id(system.index)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.hidden)
                .onChange(of: playingSystem) { _, newValue in
                    guard autoScroll, let newValue else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(newValue, anchor: .top) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Score and guitar tab")
    }
}

private struct SystemCanvas: View {
    let system: LayoutSystem
    let metrics: ScoreMetrics
    let info: ScoreHeaderInfo
    let highlight: ScoreHighlight
    let isFirst: Bool
    let songEndTick: Int
    let editGrid: Int
    let onEditTap: ((ScoreTap) -> Void)?
    let onChordTap: ((UUID) -> Void)?
    let onSelect: (LayoutItem?) -> Void

    var body: some View {
        Canvas { ctx, _ in
            ScoreRenderer.draw(system, context: ctx, metrics: metrics, info: info, palette: .screen,
                               highlight: highlight, isFirstSystem: isFirst, songEndTick: songEndTick)
        }
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { value in
            if let onChordTap, let chord = chordHit(value.location) {
                onChordTap(chord)
                return
            }
            if let onEditTap {
                if let tap = editTap(value.location) { onEditTap(tap) }
            } else {
                onSelect(hitTest(value.location))
            }
        })
        .overlay {
            // The chord symbols are drawn on the canvas; these invisible elements make each one a
            // button for VoiceOver (and UI tests). Touches still go to the canvas (chordHit).
            if let onChordTap {
                ForEach(system.chords) { ch in
                    let w = (CGFloat(NotationLayout.chordWidth(ch.symbol)) + 8) * metrics.zoom
                    Color.clear
                        .frame(width: w, height: 22 * metrics.zoom)
                        .accessibilityElement()
                        .accessibilityLabel("Chord \(ch.symbol)")
                        .accessibilityHint("Opens Change Chord")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("scoreChord.\(ch.symbol)")
                        .accessibilityAction { onChordTap(ch.id) }
                        .position(x: CGFloat(ch.x) - 4 * metrics.zoom + w / 2, y: metrics.chordY)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// Edit mode: the time under the finger (snapped to a note that starts nearby, else to the
    /// grid) and the staff line/space or TAB string that was tapped.
    private func editTap(_ p: CGPoint) -> ScoreTap? {
        guard p.y >= 0, p.y <= metrics.height else { return nil }
        let items = system.measures.flatMap(\.items).filter { !$0.isTieContinuation }
        let near = items.filter { abs($0.x - p.x) <= 11 * metrics.zoom }
            .min { (a: LayoutItem, b: LayoutItem) in (a.isRest ? 1 : 0, abs(a.x - p.x)) < (b.isRest ? 1 : 0, abs(b.x - p.x)) }
        let tick = near?.start ?? system.tick(forX: p.x, grid: editGrid)
        let region: ScoreTap.Region
        if p.y < (metrics.staffBottom + metrics.tabTop) / 2 {
            let step = Int(((metrics.staffBottom - p.y) / (metrics.space / 2)).rounded())
            region = .staff(step: min(max(step, -9), 22))
        } else if p.y <= metrics.tabBottom + metrics.tabSpace / 2 {
            let s = Int(((p.y - metrics.tabTop) / metrics.tabSpace).rounded()) + 1
            region = .tab(string: min(max(s, 1), 6))
        } else {
            region = .rhythm
        }
        return ScoreTap(tick: tick, region: region, item: near)
    }

    /// The chord symbol under a tap in the chord row.
    private func chordHit(_ p: CGPoint) -> UUID? {
        guard !system.chords.isEmpty, abs(p.y - metrics.chordY) <= 14 * metrics.zoom else { return nil }
        return system.chords.last { ch in
            p.x >= ch.x - 8 * metrics.zoom && p.x <= ch.x + (CGFloat(NotationLayout.chordWidth(ch.symbol)) + 10) * metrics.zoom
        }?.id
    }

    private func hitTest(_ p: CGPoint) -> LayoutItem? {
        guard p.y >= 0, p.y <= metrics.rhythmBottom + 6 else { return nil }
        let items = system.measures.flatMap(\.items)
        let threshold = 16 * metrics.zoom
        let candidates = items.filter { abs($0.x - p.x) <= threshold }
        // Prefer notes over rests, then the closest one; a tied piece selects its note.
        let best = candidates.min { a, b in
            let pa = a.isRest ? 1.0 : 0.0, pb = b.isRest ? 1.0 : 0.0
            return (pa, abs(a.x - p.x)) < (pb, abs(b.x - p.x))
        }
        return best
    }
}

/// Non-interactive page used for PDF export (black on white).
struct PrintableScorePage: View {
    let title: String
    let subtitle: String
    let systems: [LayoutSystem]
    let info: ScoreHeaderInfo
    let showTitle: Bool
    let pageNumber: Int
    let songEndTick: Int
    let size: CGSize
    let margin: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showTitle {
                Text(title).font(.system(size: 22, weight: .heavy)).foregroundStyle(.black)
                Text(subtitle).font(.system(size: 9)).foregroundStyle(.black.opacity(0.7))
                Spacer().frame(height: 6)
            }
            ForEach(systems) { system in
                let metrics = ScoreMetrics.forSystem(system, zoom: 1)
                Canvas { ctx, _ in
                    ScoreRenderer.draw(system, context: ctx, metrics: metrics, info: info, palette: .print,
                                       highlight: ScoreHighlight(), isFirstSystem: system.index == 0, songEndTick: songEndTick)
                }
                .frame(width: size.width - margin * 2, height: metrics.height)
            }
            Spacer(minLength: 0)
            HStack {
                Text("F WORD").font(.system(size: 8, weight: .black)).foregroundStyle(.black.opacity(0.5))
                Spacer()
                Text("\(pageNumber)").font(.system(size: 8)).foregroundStyle(.black.opacity(0.5))
            }
        }
        .padding(margin)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}
