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

/// Standard notation + TAB, drawn from the composition. Both staves come from the same
/// layout items, so they are always in sync. Tap a note (in either staff) to select it.
struct ScoreView: View {
    let composition: Composition
    let revision: Int
    var zoom: CGFloat = 1
    var highlight: ScoreHighlight
    var autoScroll: Bool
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
                                         isFirst: system.index == 0, songEndTick: composition.totalTicks, onSelect: onSelect)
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
    let onSelect: (LayoutItem?) -> Void

    var body: some View {
        Canvas { ctx, _ in
            ScoreRenderer.draw(system, context: ctx, metrics: metrics, info: info, palette: .screen,
                               highlight: highlight, isFirstSystem: isFirst, songEndTick: songEndTick)
        }
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { value in
            onSelect(hitTest(value.location))
        })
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
