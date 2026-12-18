import FWordCore
import SwiftUI

/// Vertical geometry of one score system (standard staff on top, TAB below, rhythm under TAB).
struct ScoreMetrics {
    var zoom: CGFloat = 1
    /// Extra room above the staff, in unzoomed points, for notes on ledger lines far above it.
    var extraTop: CGFloat = 0
    var space: CGFloat { 8 * zoom }
    var tabSpace: CGFloat { 12 * zoom }
    var staffTop: CGFloat { (38 + extraTop) * zoom }
    /// Baseline for the tempo mark and section labels, always above every notehead.
    var labelY: CGFloat { 12 * zoom }
    /// Centre line of the chord symbols (systems with chords get extra room for them).
    var chordY: CGFloat { 30 * zoom }
    var staffBottom: CGFloat { staffTop + 4 * space }
    var tabTop: CGFloat { staffBottom + 70 * zoom }
    var tabBottom: CGFloat { tabTop + 5 * tabSpace }
    var rhythmTop: CGFloat { tabBottom + 7 * zoom }
    var rhythmBottom: CGFloat { rhythmTop + 18 * zoom }
    var height: CGFloat { rhythmBottom + 14 * zoom }

    func y(step: Int) -> CGFloat { staffBottom - CGFloat(step) * space / 2 }

    /// Metrics for one system: the staff moves down when the system has notes high above it,
    /// so they clear the tempo mark and section label and stay inside the system.
    static func forSystem(_ system: LayoutSystem, zoom: CGFloat) -> ScoreMetrics {
        let highest = system.measures.flatMap(\.items).filter { !$0.isRest }.map(\.staffStep).max() ?? 0
        // Step 8 is the top line; noteheads up to step 11 fit under the label without extra room.
        // A row of chord symbols needs 16 more points between the section label and the staff.
        return ScoreMetrics(zoom: zoom, extraTop: CGFloat(max(0, highest - 11)) * 4 + (system.chords.isEmpty ? 0 : 16))
    }
    func tabY(string: Int) -> CGFloat { tabTop + CGFloat(string - 1) * tabSpace }
}

/// Static information the renderer needs about the composition.
struct ScoreHeaderInfo {
    var fifths: Int
    var timeSignature: TimeSignature
    var tempo: Int
    var stringLabels: [String] // high to low

    init(_ c: Composition) {
        fifths = c.key.fifths
        timeSignature = c.timeSignature
        tempo = c.tempo
        stringLabels = c.tuning.stringLabelsHighToLow
    }
}

struct ScoreHighlight {
    var playingNoteID: UUID?
    var selectedItemID: Int?
    var selectedNoteID: UUID?
    var playheadTick: Double?
    /// Edit mode: where the next fret or note is written (tick and TAB string).
    var cursorTick: Int?
    var cursorString: Int?
    /// Edit mode: notes picked for copy, transpose, delete and so on.
    var selectedNoteIDs: Set<UUID> = []
    /// The chord picked for a chord change.
    var selectedChordID: UUID?
}

enum ScoreRenderer {
    static func draw(_ system: LayoutSystem, context ctx: GraphicsContext, metrics m: ScoreMetrics, info: ScoreHeaderInfo,
                     palette: ScorePalette, highlight: ScoreHighlight, isFirstSystem: Bool, songEndTick: Int) {
        let glyphs = MusicGlyphs.shared
        let width = system.width
        let lineW = max(0.8, 0.9 * m.zoom)

        // Staff and TAB lines.
        var lines = Path()
        for i in 0..<5 {
            let y = m.staffTop + CGFloat(i) * m.space
            lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: width, y: y))
        }
        for s in 1...6 {
            let y = m.tabY(string: s)
            lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: width, y: y))
        }
        ctx.stroke(lines, with: .color(palette.faint), lineWidth: lineW)

        // System bracket line connecting staff and TAB.
        var bracket = Path()
        bracket.move(to: CGPoint(x: 0, y: m.staffTop)); bracket.addLine(to: CGPoint(x: 0, y: m.tabBottom))
        ctx.stroke(bracket, with: .color(palette.ink), lineWidth: lineW * 1.6)

        if isFirstSystem { drawTempo(ctx, m: m, info: info, palette: palette, glyphs: glyphs) }

        // Chord symbols.
        for ch in system.chords {
            let text = Text(ch.symbol).font(.system(size: 13 * m.zoom, weight: .semibold))
            if highlight.selectedChordID == ch.id {
                let w = CGFloat(NotationLayout.chordWidth(ch.symbol)) * m.zoom + 8 * m.zoom
                let r = CGRect(x: ch.x - 4 * m.zoom, y: m.chordY - 10 * m.zoom, width: w, height: 20 * m.zoom)
                ctx.fill(Path(roundedRect: r, cornerRadius: 5 * m.zoom), with: .color(palette.selection.opacity(0.45)))
            }
            ctx.draw(text.foregroundColor(highlight.selectedChordID == ch.id ? palette.highlight : palette.ink),
                     at: CGPoint(x: ch.x, y: m.chordY), anchor: .leading)
        }

        let allItems = system.measures.flatMap(\.items)
        for (mi, measure) in system.measures.enumerated() {
            if measure.showHeader { drawHeader(ctx, measure: measure, m: m, info: info, palette: palette, glyphs: glyphs) }
            // Measure number and section label.
            if mi == 0 || measure.sectionLabel != nil {
                let numberX = measure.x + (measure.showHeader ? 2 : 4)
                ctx.draw(Text("\(measure.index + 1)").font(.system(size: 9 * m.zoom, weight: .medium)).foregroundColor(palette.faint),
                         at: CGPoint(x: numberX, y: m.staffTop - 8 * m.zoom), anchor: .leading)
            }
            if let label = measure.sectionLabel {
                let x = measure.x + measure.headerWidth + 6
                ctx.draw(Text(label.uppercased()).font(.system(size: 10 * m.zoom, weight: .bold)).tracking(1).foregroundColor(palette.label),
                         at: CGPoint(x: x, y: m.labelY), anchor: .leading)
            }
            // Barline at the end of the measure (both staves).
            let bx = measure.x + measure.width
            var bar = Path()
            bar.move(to: CGPoint(x: bx, y: m.staffTop)); bar.addLine(to: CGPoint(x: bx, y: m.staffBottom))
            bar.move(to: CGPoint(x: bx, y: m.tabTop)); bar.addLine(to: CGPoint(x: bx, y: m.tabBottom))
            ctx.stroke(bar, with: .color(palette.ink.opacity(0.7)), lineWidth: lineW)
        }
        if let last = system.measures.last, last.endTick == songEndTick {
            let bx = last.x + last.width
            ctx.fill(Path(CGRect(x: bx - 3 * m.zoom, y: m.staffTop, width: 3 * m.zoom, height: m.staffBottom - m.staffTop)), with: .color(palette.ink))
            ctx.fill(Path(CGRect(x: bx - 3 * m.zoom, y: m.tabTop, width: 3 * m.zoom, height: m.tabBottom - m.tabTop)), with: .color(palette.ink))
        }

        // Selection background.
        let selectedItem = highlight.selectedItemID.flatMap { sel in allItems.first(where: { $0.id == sel }) }
            ?? highlight.selectedNoteID.flatMap { sel in allItems.first(where: { $0.noteID == sel && !$0.isTieContinuation }) }
        if let it = selectedItem {
            let r = CGRect(x: it.x - 10 * m.zoom, y: m.staffTop - 18 * m.zoom, width: 20 * m.zoom, height: m.rhythmBottom - m.staffTop + 22 * m.zoom)
            ctx.fill(Path(roundedRect: r, cornerRadius: 6 * m.zoom), with: .color(palette.selection.opacity(0.16)))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 6 * m.zoom), with: .color(palette.selection.opacity(0.7)), lineWidth: 1.2)
        }

        // Notes picked in edit mode.
        if !highlight.selectedNoteIDs.isEmpty {
            for it in allItems where !it.isRest && !it.isTieContinuation {
                guard let id = it.noteID, highlight.selectedNoteIDs.contains(id) else { continue }
                let r = CGRect(x: it.x - 9 * m.zoom, y: m.staffTop - 14 * m.zoom, width: 18 * m.zoom, height: m.tabBottom - m.staffTop + 20 * m.zoom)
                ctx.fill(Path(roundedRect: r, cornerRadius: 5 * m.zoom), with: .color(palette.highlight.opacity(0.18)))
            }
        }

        // Playhead.
        if let tick = highlight.playheadTick, Int(tick) >= system.startTick, Int(tick) < system.endTick {
            let x = system.x(forTick: Int(tick))
            var ph = Path()
            ph.move(to: CGPoint(x: x, y: m.staffTop - 12 * m.zoom)); ph.addLine(to: CGPoint(x: x, y: m.rhythmBottom))
            ctx.stroke(ph, with: .color(palette.highlight.opacity(0.55)), lineWidth: 2)
        }

        drawStandardNotation(ctx, items: allItems, system: system, m: m, palette: palette, highlight: highlight, glyphs: glyphs)
        drawTab(ctx, items: allItems, system: system, m: m, palette: palette, highlight: highlight)

        // Edit cursor: a line through both staves and a box on the TAB string being written.
        if let tick = highlight.cursorTick, tick >= system.startTick, tick < system.endTick {
            let x = system.x(forTick: tick)
            var line = Path()
            line.move(to: CGPoint(x: x, y: m.staffTop - 10 * m.zoom)); line.addLine(to: CGPoint(x: x, y: m.tabBottom + 4 * m.zoom))
            ctx.stroke(line, with: .color(palette.selection.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            if let s = highlight.cursorString {
                let box = CGRect(x: x - 9 * m.zoom, y: m.tabY(string: s) - 7 * m.zoom, width: 18 * m.zoom, height: 14 * m.zoom)
                ctx.fill(Path(roundedRect: box, cornerRadius: 3 * m.zoom), with: .color(palette.selection.opacity(0.25)))
                ctx.stroke(Path(roundedRect: box, cornerRadius: 3 * m.zoom), with: .color(palette.selection), lineWidth: 1.5)
            }
        }
    }

    // MARK: Header

    private static func drawTempo(_ ctx: GraphicsContext, m: ScoreMetrics, info: ScoreHeaderInfo, palette: ScorePalette, glyphs: MusicGlyphs) {
        let y = m.labelY
        let x: CGFloat = 4
        if let note = glyphs.path(SMuFL.metNoteQuarterUp.rawValue, at: CGPoint(x: x, y: y + 3 * m.zoom), space: m.space * 0.8) {
            ctx.fill(note, with: .color(palette.ink))
            ctx.draw(Text("= \(info.tempo)").font(.system(size: 11 * m.zoom, weight: .semibold)).foregroundColor(palette.ink),
                     at: CGPoint(x: x + 10 * m.zoom, y: y), anchor: .leading)
        } else {
            ctx.draw(Text("\(info.tempo) BPM").font(.system(size: 11 * m.zoom, weight: .semibold)).foregroundColor(palette.ink),
                     at: CGPoint(x: x, y: y), anchor: .leading)
        }
    }

    private static func drawHeader(_ ctx: GraphicsContext, measure: LayoutMeasure, m: ScoreMetrics, info: ScoreHeaderInfo,
                                   palette: ScorePalette, glyphs: MusicGlyphs) {
        var x = measure.x + 4 * m.zoom
        // Clef (treble, octave lower: guitar is written an octave above sounding pitch).
        if let clef = glyphs.path(SMuFL.gClef8vb.rawValue, at: CGPoint(x: x, y: m.y(step: 2)), space: m.space) {
            ctx.fill(clef, with: .color(palette.ink))
        } else {
            ctx.draw(Text("𝄞").font(.system(size: 34 * m.zoom)).foregroundColor(palette.ink), at: CGPoint(x: x + 8, y: m.y(step: 4)))
        }
        // TAB clef as text.
        let tabMid = (m.tabTop + m.tabBottom) / 2
        for (i, ch) in ["T", "A", "B"].enumerated() {
            ctx.draw(Text(ch).font(.system(size: 11 * m.zoom, weight: .black)).foregroundColor(palette.ink),
                     at: CGPoint(x: x + 8 * m.zoom, y: tabMid + CGFloat(i - 1) * 13 * m.zoom))
        }
        // String names left of the TAB.
        for (i, label) in info.stringLabels.enumerated() {
            ctx.draw(Text(label).font(.system(size: 7 * m.zoom, weight: .medium)).foregroundColor(palette.faint),
                     at: CGPoint(x: x + 20 * m.zoom, y: m.tabY(string: i + 1)))
        }
        x += 24 * m.zoom
        // Key signature.
        let sharpSteps = [8, 5, 9, 6, 3, 7, 4]
        let flatSteps = [4, 7, 3, 6, 2, 5, 1]
        let count = abs(info.fifths)
        for i in 0..<count {
            let step = info.fifths > 0 ? sharpSteps[i] : flatSteps[i]
            let cp = info.fifths > 0 ? SMuFL.sharp.rawValue : SMuFL.flat.rawValue
            if let acc = glyphs.path(cp, at: CGPoint(x: x, y: m.y(step: step)), space: m.space) {
                ctx.fill(acc, with: .color(palette.ink))
            }
            x += 8 * m.zoom
        }
        // Time signature.
        if measure.showTimeSignature {
            x += 3 * m.zoom
            drawNumber(ctx, info.timeSignature.beats, at: CGPoint(x: x, y: m.y(step: 6)), m: m, palette: palette, glyphs: glyphs)
            drawNumber(ctx, info.timeSignature.beatUnit, at: CGPoint(x: x, y: m.y(step: 2)), m: m, palette: palette, glyphs: glyphs)
        }
    }

    private static func drawNumber(_ ctx: GraphicsContext, _ n: Int, at p: CGPoint, m: ScoreMetrics, palette: ScorePalette, glyphs: MusicGlyphs) {
        var x = p.x
        for ch in String(n) {
            let d = Int(String(ch)) ?? 0
            if let path = glyphs.path(SMuFL.timeSigDigit(d), at: CGPoint(x: x, y: p.y), space: m.space) {
                ctx.fill(path, with: .color(palette.ink))
                x += glyphs.width(SMuFL.timeSigDigit(d)) * m.space
            } else {
                ctx.draw(Text(String(ch)).font(.system(size: 16 * m.zoom, weight: .black)).foregroundColor(palette.ink), at: CGPoint(x: x + 5, y: p.y))
                x += 10 * m.zoom
            }
        }
    }

    // MARK: Standard notation

    private static func drawStandardNotation(_ ctx: GraphicsContext, items: [LayoutItem], system: LayoutSystem, m: ScoreMetrics,
                                             palette: ScorePalette, highlight: ScoreHighlight, glyphs: MusicGlyphs) {
        let stemLength = 3.5 * m.space
        let headHalf = 0.59 * m.space
        let stemW = max(1, 0.12 * m.space)
        var stemEnds: [Int: CGFloat] = [:]

        // Beam geometry (flat beams placed beyond the extreme note of the group).
        var beamY: [Int: CGFloat] = [:]
        for g in Set(items.compactMap(\.beamGroup)) {
            let group = items.filter { $0.beamGroup == g }
            guard let up = group.first?.stemUp else { continue }
            let ys = group.map { m.y(step: $0.staffStep) }
            let extra = CGFloat(max(0, (group.map(\.value.flagCount).max() ?? 1) - 1)) * 0.6 * m.space
            beamY[g] = up ? min(ys.min()! - stemLength - extra, m.y(step: 4)) : max(ys.max()! + stemLength + extra, m.y(step: 4))
        }

        for it in items {
            let color: Color = (it.noteID != nil && it.noteID == highlight.playingNoteID) ? palette.highlight : palette.ink
            if it.isRest {
                drawRest(ctx, it, m: m, color: palette.ink.opacity(0.85), glyphs: glyphs, wholeMeasure: it.value == .whole && it.staffStep == 6)
                continue
            }
            let y = m.y(step: it.staffStep)
            // Ledger lines.
            var ledgers = Path()
            if it.staffStep <= -2 {
                for s in stride(from: -2, through: it.staffStep, by: -2) {
                    ledgers.move(to: CGPoint(x: it.x - headHalf - 3, y: m.y(step: s)))
                    ledgers.addLine(to: CGPoint(x: it.x + headHalf + 3, y: m.y(step: s)))
                }
            } else if it.staffStep >= 10 {
                for s in stride(from: 10, through: it.staffStep, by: 2) {
                    ledgers.move(to: CGPoint(x: it.x - headHalf - 3, y: m.y(step: s)))
                    ledgers.addLine(to: CGPoint(x: it.x + headHalf + 3, y: m.y(step: s)))
                }
            }
            ctx.stroke(ledgers, with: .color(palette.ink.opacity(0.8)), lineWidth: max(0.9, m.zoom))

            // Notehead.
            let head: SMuFL = it.value == .whole ? .noteheadWhole : (it.value == .half ? .noteheadHalf : .noteheadBlack)
            let headW = (it.value == .whole ? 1.69 : 1.18) * m.space
            if let p = glyphs.path(head.rawValue, at: CGPoint(x: it.x - headW / 2, y: y), space: m.space) {
                ctx.fill(p, with: .color(color))
            } else {
                let r = CGRect(x: it.x - headW / 2, y: y - m.space / 2, width: headW, height: m.space)
                if it.value.isFilled { ctx.fill(Path(ellipseIn: r), with: .color(color)) } else { ctx.stroke(Path(ellipseIn: r), with: .color(color), lineWidth: 1.4) }
            }
            // Accidental.
            if let acc = it.accidental {
                let cp: SMuFL = switch acc {
                case .sharp: .sharp
                case .flat: .flat
                case .natural: .natural
                case .doubleSharp: .doubleSharp
                case .doubleFlat: .doubleFlat
                }
                if let p = glyphs.path(cp.rawValue, at: CGPoint(x: it.x - headW / 2 - glyphs.width(cp.rawValue) * m.space - 2, y: y), space: m.space) {
                    ctx.fill(p, with: .color(color))
                }
            }
            // Dots.
            if it.dots > 0 {
                let dotY = it.staffStep % 2 == 0 ? y - m.space / 2 : y
                let r = CGRect(x: it.x + headW / 2 + 0.35 * m.space, y: dotY - 0.2 * m.space, width: 0.4 * m.space, height: 0.4 * m.space)
                ctx.fill(Path(ellipseIn: r), with: .color(color))
            }
            // Stem.
            guard it.value.hasStem else { continue }
            let stemX = it.stemUp ? it.x + headW / 2 - stemW / 2 : it.x - headW / 2 + stemW / 2
            var endY = it.stemUp ? y - stemLength : y + stemLength
            if let g = it.beamGroup, let by = beamY[g] { endY = by }
            stemEnds[it.id] = endY
            var stem = Path()
            stem.move(to: CGPoint(x: stemX, y: y)); stem.addLine(to: CGPoint(x: stemX, y: endY))
            ctx.stroke(stem, with: .color(color), lineWidth: stemW)
            // Flag for unbeamed short notes.
            if it.beamGroup == nil && it.value.flagCount > 0 {
                let cp: SMuFL = switch (it.value.flagCount, it.stemUp) {
                case (1, true): .flag8thUp
                case (1, false): .flag8thDown
                case (2, true): .flag16thUp
                case (2, false): .flag16thDown
                case (_, true): .flag32ndUp
                default: .flag32ndDown
                }
                if let p = glyphs.path(cp.rawValue, at: CGPoint(x: stemX - stemW / 2, y: endY), space: m.space) {
                    ctx.fill(p, with: .color(color))
                }
            }
        }

        // Beams.
        let beamThickness = 0.5 * m.space
        for g in Set(items.compactMap(\.beamGroup)) {
            let group = items.filter { $0.beamGroup == g }.sorted { $0.x < $1.x }
            guard group.count > 1, let by = beamY[g], let up = group.first?.stemUp else { continue }
            let headW = 1.18 * m.space
            func sx(_ it: LayoutItem) -> CGFloat { up ? it.x + headW / 2 - stemW / 2 : it.x - headW / 2 + stemW / 2 }
            let dir: CGFloat = up ? 1 : -1
            for level in 1...3 {
                let y = by + dir * CGFloat(level - 1) * 0.75 * m.space
                var i = 0
                while i < group.count {
                    guard group[i].value.flagCount >= level else { i += 1; continue }
                    var j = i
                    while j + 1 < group.count && group[j + 1].value.flagCount >= level { j += 1 }
                    var x1 = sx(group[i]), x2 = sx(group[j])
                    if i == j { // Partial beam stub.
                        if i == group.count - 1 { x1 -= m.space * 1.1 } else { x2 += m.space * 1.1 }
                    }
                    let rect = CGRect(x: min(x1, x2), y: up ? y : y - beamThickness, width: abs(x2 - x1) + stemW / 2, height: beamThickness)
                    let playing = group[i...j].contains { $0.noteID == highlight.playingNoteID && $0.noteID != nil }
                    ctx.fill(Path(rect), with: .color(playing && i == j ? palette.highlight : palette.ink))
                    i = j + 1
                }
            }
        }

        // Triplet numbers.
        for g in Set(items.compactMap(\.tripletGroup)) {
            let group = items.filter { $0.tripletGroup == g }.sorted { $0.x < $1.x }
            guard let first = group.first, let last = group.last else { continue }
            let up = first.stemUp
            let ys = group.map { stemEnds[$0.id] ?? m.y(step: $0.staffStep) }
            let y = up ? (ys.min() ?? m.staffTop) - 0.8 * m.space : (ys.max() ?? m.staffBottom) + 1.6 * m.space
            let x = (first.x + last.x) / 2
            if let p = glyphs.path(SMuFL.tuplet3.rawValue, at: CGPoint(x: x - 0.6 * m.space, y: y), space: m.space * 0.8) {
                ctx.fill(p, with: .color(palette.ink))
            }
        }

        // Ties.
        for (i, it) in items.enumerated() where it.tiedToNext {
            let x1 = it.x + 0.6 * m.space
            let next = items[(i + 1)...].first { $0.noteID == it.noteID && $0.isTieContinuation }
            let x2: CGFloat = next.map { CGFloat($0.x) - 0.6 * m.space } ?? (CGFloat(system.width) - 2)
            drawTie(ctx, from: x1, to: x2, y: m.y(step: it.staffStep), below: it.stemUp, m: m, color: palette.ink)
        }
        if let first = items.first(where: { !$0.isRest }), first.isTieContinuation {
            drawTie(ctx, from: max(0, first.x - 3 * m.space), to: first.x - 0.6 * m.space, y: m.y(step: first.staffStep), below: first.stemUp, m: m, color: palette.ink)
        }
    }

    private static func drawTie(_ ctx: GraphicsContext, from x1: CGFloat, to x2: CGFloat, y: CGFloat, below: Bool, m: ScoreMetrics, color: Color) {
        guard x2 > x1 else { return }
        let dir: CGFloat = below ? 1 : -1
        let y0 = y + dir * 0.7 * m.space
        let h = min(1.2 * m.space, (x2 - x1) * 0.25)
        var p = Path()
        p.move(to: CGPoint(x: x1, y: y0))
        p.addQuadCurve(to: CGPoint(x: x2, y: y0), control: CGPoint(x: (x1 + x2) / 2, y: y0 + dir * h * 1.6))
        p.addQuadCurve(to: CGPoint(x: x1, y: y0), control: CGPoint(x: (x1 + x2) / 2, y: y0 + dir * h * 1.2))
        ctx.fill(p, with: .color(color))
    }

    private static func drawRest(_ ctx: GraphicsContext, _ it: LayoutItem, m: ScoreMetrics, color: Color, glyphs: MusicGlyphs, wholeMeasure: Bool) {
        let cp: SMuFL
        var step = 4
        switch it.value {
        case .whole: cp = .restWhole; step = 6
        case .half: cp = .restHalf
        case .quarter: cp = .restQuarter
        case .eighth: cp = .rest8th
        case .sixteenth: cp = .rest16th
        case .thirtySecond: cp = .rest32nd
        }
        let w = glyphs.width(cp.rawValue) * m.space
        if let p = glyphs.path(cp.rawValue, at: CGPoint(x: it.x - w / 2, y: m.y(step: step)), space: m.space) {
            ctx.fill(p, with: .color(color))
        }
        if it.dots > 0 {
            let r = CGRect(x: it.x + w / 2 + 0.3 * m.space, y: m.y(step: 5) - 0.2 * m.space, width: 0.4 * m.space, height: 0.4 * m.space)
            ctx.fill(Path(ellipseIn: r), with: .color(color))
        }
    }

    // MARK: TAB

    private static func drawTab(_ ctx: GraphicsContext, items: [LayoutItem], system: LayoutSystem, m: ScoreMetrics,
                                palette: ScorePalette, highlight: ScoreHighlight) {
        let fontSize = 10.5 * m.zoom
        var previousNote: LayoutItem?
        var pmStart: CGFloat?
        var pmEnd: CGFloat = 0
        func flushPM() {
            guard let s = pmStart else { return }
            let y = m.tabTop - 10 * m.zoom
            ctx.draw(Text("P.M.").font(.system(size: 8 * m.zoom, weight: .bold)).foregroundColor(palette.ink), at: CGPoint(x: s, y: y), anchor: .leading)
            if pmEnd > s + 26 * m.zoom {
                var dash = Path()
                dash.move(to: CGPoint(x: s + 22 * m.zoom, y: y)); dash.addLine(to: CGPoint(x: pmEnd, y: y))
                dash.addLine(to: CGPoint(x: pmEnd, y: y + 4 * m.zoom))
                ctx.stroke(dash, with: .color(palette.ink.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
            }
            pmStart = nil
        }

        for it in items {
            guard !it.isRest else { flushPM(); continue }
            let playing = it.noteID == highlight.playingNoteID
            let y = m.tabY(string: it.string)
            if !it.isTieContinuation {
                let text = "\(it.fret)"
                let w = CGFloat(text.count) * 6.4 * m.zoom + 3
                ctx.fill(Path(CGRect(x: it.x - w / 2, y: y - 6 * m.zoom, width: w, height: 12 * m.zoom)), with: .color(palette.background))
                if playing {
                    ctx.fill(Path(roundedRect: CGRect(x: it.x - w / 2 - 2, y: y - 7 * m.zoom, width: w + 4, height: 14 * m.zoom), cornerRadius: 4),
                             with: .color(palette.highlight))
                }
                ctx.draw(Text(text).font(.system(size: fontSize, weight: .bold, design: .rounded)).foregroundColor(playing ? .white : palette.ink),
                         at: CGPoint(x: it.x, y: y))
                drawTechnique(ctx, it, previous: previousNote, m: m, palette: palette, fontSize: fontSize)
                if it.technique == .palmMute {
                    if pmStart == nil { pmStart = it.x - 4 * m.zoom }
                    pmEnd = it.x + 6 * m.zoom
                } else {
                    flushPM()
                }
            }
            drawRhythm(ctx, it, items: items, m: m, color: playing ? palette.highlight : palette.ink.opacity(0.8))
            previousNote = it
        }
        flushPM()
    }

    private static func drawTechnique(_ ctx: GraphicsContext, _ it: LayoutItem, previous: LayoutItem?, m: ScoreMetrics,
                                      palette: ScorePalette, fontSize: CGFloat) {
        let y = m.tabY(string: it.string)
        switch it.technique {
        case .hammerOn, .pullOff:
            let x1 = (previous.map { CGFloat($0.x) } ?? CGFloat(it.x) - 18 * m.zoom) + 3
            let x2 = it.x - 3
            var arc = Path()
            let top = m.tabY(string: min(it.string, previous?.string ?? it.string)) - 8 * m.zoom
            arc.move(to: CGPoint(x: x1, y: top + 2)); arc.addQuadCurve(to: CGPoint(x: x2, y: top + 2), control: CGPoint(x: (x1 + x2) / 2, y: top - 7 * m.zoom))
            ctx.stroke(arc, with: .color(palette.ink.opacity(0.85)), lineWidth: 1)
            ctx.draw(Text(it.technique == .hammerOn ? "H" : "P").font(.system(size: 8 * m.zoom, weight: .bold)).foregroundColor(palette.ink),
                     at: CGPoint(x: (x1 + x2) / 2, y: top - 9 * m.zoom))
        case .slide:
            let x1 = (previous.map { CGFloat($0.x) } ?? CGFloat(it.x) - 18 * m.zoom) + 7 * m.zoom
            let x2 = it.x - 7 * m.zoom
            let up = (previous?.fret ?? 0) < it.fret
            var line = Path()
            line.move(to: CGPoint(x: x1, y: y + (up ? 4 : -4) * m.zoom)); line.addLine(to: CGPoint(x: x2, y: y + (up ? -4 : 4) * m.zoom))
            ctx.stroke(line, with: .color(palette.ink), lineWidth: 1.2)
        case .bend:
            let x0 = it.x + 7 * m.zoom
            let top = m.tabTop - 16 * m.zoom
            var curve = Path()
            curve.move(to: CGPoint(x: x0, y: y))
            curve.addQuadCurve(to: CGPoint(x: x0 + 8 * m.zoom, y: top + 4 * m.zoom), control: CGPoint(x: x0 + 8 * m.zoom, y: y))
            ctx.stroke(curve, with: .color(palette.ink), lineWidth: 1.2)
            var head = Path()
            head.move(to: CGPoint(x: x0 + 8 * m.zoom, y: top)); head.addLine(to: CGPoint(x: x0 + 5 * m.zoom, y: top + 5 * m.zoom))
            head.addLine(to: CGPoint(x: x0 + 11 * m.zoom, y: top + 5 * m.zoom)); head.closeSubpath()
            ctx.fill(head, with: .color(palette.ink))
            let amount = it.bendSemitones ?? 2
            let label = amount == 2 ? "full" : (amount == 1 ? "½" : (amount == 3 ? "1½" : String(format: "%.1f", amount / 2)))
            ctx.draw(Text(label).font(.system(size: 8 * m.zoom, weight: .semibold)).foregroundColor(palette.ink),
                     at: CGPoint(x: x0 + 8 * m.zoom, y: top - 6 * m.zoom))
        case .vibrato:
            let yTop = m.tabTop - 9 * m.zoom
            var wave = Path()
            let start = it.x - 4 * m.zoom
            wave.move(to: CGPoint(x: start, y: yTop))
            for k in 0..<6 {
                let x = start + CGFloat(k) * 4 * m.zoom
                wave.addQuadCurve(to: CGPoint(x: x + 4 * m.zoom, y: yTop), control: CGPoint(x: x + 2 * m.zoom, y: yTop + (k % 2 == 0 ? -3 : 3) * m.zoom))
            }
            ctx.stroke(wave, with: .color(palette.ink), lineWidth: 1.2)
        case .normal, .palmMute:
            break
        }
    }

    /// Rhythm stems below the TAB, so durations can be read without the standard staff.
    private static func drawRhythm(_ ctx: GraphicsContext, _ it: LayoutItem, items: [LayoutItem], m: ScoreMetrics, color: Color) {
        guard it.value.hasStem else { return }
        let top = it.value == .half ? m.rhythmTop + 8 * m.zoom : m.rhythmTop
        var stem = Path()
        stem.move(to: CGPoint(x: it.x, y: top)); stem.addLine(to: CGPoint(x: it.x, y: m.rhythmBottom))
        ctx.stroke(stem, with: .color(color), lineWidth: 1)
        if it.dots > 0 {
            ctx.fill(Path(ellipseIn: CGRect(x: it.x + 3 * m.zoom, y: m.rhythmBottom - 4 * m.zoom, width: 2.4 * m.zoom, height: 2.4 * m.zoom)), with: .color(color))
        }
        guard it.value.flagCount > 0 else { return }
        if let g = it.beamGroup {
            let group = items.filter { $0.beamGroup == g }.sorted { $0.x < $1.x }
            guard let idx = group.firstIndex(where: { $0.id == it.id }) else { return }
            for level in 1...it.value.flagCount {
                let y = m.rhythmBottom - CGFloat(level - 1) * 4 * m.zoom - 2.5 * m.zoom
                let hasPrev = idx > 0 && group[idx - 1].value.flagCount >= level
                let hasNext = idx + 1 < group.count && group[idx + 1].value.flagCount >= level
                if hasNext {
                    ctx.fill(Path(CGRect(x: it.x, y: y, width: group[idx + 1].x - it.x, height: 2.5 * m.zoom)), with: .color(color))
                } else if !hasPrev {
                    let w = 5 * m.zoom
                    let x = idx + 1 < group.count ? it.x : it.x - w
                    ctx.fill(Path(CGRect(x: x, y: y, width: w, height: 2.5 * m.zoom)), with: .color(color))
                }
            }
        } else {
            for level in 1...it.value.flagCount {
                var flag = Path()
                let y = m.rhythmBottom - CGFloat(level - 1) * 4 * m.zoom
                flag.move(to: CGPoint(x: it.x, y: y)); flag.addQuadCurve(to: CGPoint(x: it.x + 6 * m.zoom, y: y - 7 * m.zoom), control: CGPoint(x: it.x + 6 * m.zoom, y: y - 1))
                ctx.stroke(flag, with: .color(color), lineWidth: 1.2)
            }
        }
    }
}
