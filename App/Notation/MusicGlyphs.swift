import CoreGraphics
import CoreText
import Foundation
import SwiftUI

/// SMuFL glyphs from the bundled Bravura font (SIL Open Font License 1.1).
/// Glyph outlines are taken with CoreText at 1000 units per em, so placement is exact:
/// one staff space = 250 units, glyph origin = SMuFL baseline.
enum SMuFL: UInt32 {
    case gClef8vb = 0xE052
    case sharp = 0xE262, flat = 0xE260, natural = 0xE261, doubleSharp = 0xE263, doubleFlat = 0xE264
    case restWhole = 0xE4E3, restHalf = 0xE4E4, restQuarter = 0xE4E5, rest8th = 0xE4E6, rest16th = 0xE4E7, rest32nd = 0xE4E8
    case flag8thUp = 0xE240, flag8thDown = 0xE241, flag16thUp = 0xE242, flag16thDown = 0xE243, flag32ndUp = 0xE244, flag32ndDown = 0xE245
    case noteheadWhole = 0xE0A2, noteheadHalf = 0xE0A3, noteheadBlack = 0xE0A4
    case augmentationDot = 0xE1E7
    case tuplet3 = 0xE883
    case metNoteQuarterUp = 0xECA5
    case timeSig0 = 0xE080

    static func timeSigDigit(_ d: Int) -> UInt32 { 0xE080 + UInt32(max(0, min(9, d))) }
}

final class MusicGlyphs: @unchecked Sendable {
    static let shared = MusicGlyphs()
    private let font: CTFont?
    private var cache: [UInt32: CGPath] = [:]
    private var advances: [UInt32: CGFloat] = [:]
    private let lock = NSLock()

    var isAvailable: Bool { font != nil }

    private init() {
        guard let url = Bundle.main.url(forResource: "Bravura", withExtension: "otf"),
              let provider = CGDataProvider(url: url as CFURL),
              let cgFont = CGFont(provider) else {
            font = nil
            return
        }
        font = CTFontCreateWithGraphicsFont(cgFont, 1000, nil, nil)
    }

    /// Glyph path in font units (y up), or nil if the font is missing.
    func unitPath(_ codepoint: UInt32) -> CGPath? {
        lock.lock(); defer { lock.unlock() }
        if let p = cache[codepoint] { return p }
        guard let font, let scalar = Unicode.Scalar(codepoint) else { return nil }
        var utf16 = Array(String(Character(scalar)).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        guard CTFontGetGlyphsForCharacters(font, &utf16, &glyphs, utf16.count), glyphs[0] != 0,
              let path = CTFontCreatePathForGlyph(font, glyphs[0], nil) else { return nil }
        var adv = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, [glyphs[0]], &adv, 1)
        cache[codepoint] = path
        advances[codepoint] = adv.width
        return path
    }

    /// Advance width in staff spaces.
    func width(_ codepoint: UInt32) -> CGFloat {
        _ = unitPath(codepoint)
        lock.lock(); defer { lock.unlock() }
        return (advances[codepoint] ?? 250) / 250
    }

    /// Path placed with its SMuFL origin at `origin`, scaled so one staff space = `space` points.
    func path(_ codepoint: UInt32, at origin: CGPoint, space: CGFloat) -> Path? {
        guard let unit = unitPath(codepoint) else { return nil }
        let s = space / 250
        var t = CGAffineTransform(a: s, b: 0, c: 0, d: -s, tx: origin.x, ty: origin.y)
        guard let placed = unit.copy(using: &t) else { return nil }
        return Path(placed)
    }
}
