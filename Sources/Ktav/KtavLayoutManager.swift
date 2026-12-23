import AppKit
import CoreText
import KtavCore

/// The layout manager of every Ktav text view (editor, printing, PDF export). On top of
/// NSLayoutManager it draws Word list markers ("1.", "a)", "א.", "•") for paragraphs carrying
/// `.ktavList`; the marker is not part of the text.
///
/// Numbering is computed with `ListNumbering` over all list paragraphs in document order, cached
/// (paragraph start → marker) and recomputed lazily after edits that can change it. Typing inside
/// a paragraph only shifts the cached positions, so it stays cheap in long documents.
final class KtavLayoutManager: NSLayoutManager {

    private struct Entry {
        var start: Int
        var list: KtavListAttribute
        var marker: String
    }

    /// List paragraphs in document order (sorted by `start`).
    private var entries: [Entry] = []
    private var cacheValid = false
    /// True once markers were computed at least once (later recomputations redraw what changed).
    private var hasComputed = false
    private var recomputeScheduled = false
    /// Numbering state after the last list paragraph: numbers the empty last paragraph.
    private var finalState = ListNumbering.State()

    override init() {
        super.init()
        typesetter = KtavTypesetter()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        typesetter = KtavTypesetter()
    }

    static func isParagraphBreak(_ c: unichar) -> Bool {
        c == 0x0A || c == 0x0D || c == 0x2029
    }

    // MARK: - Cache maintenance

    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions,
                                 range newCharRange: NSRange, changeInLength delta: Int,
                                 invalidatedRange invalidatedCharRange: NSRange) {
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta,
                             invalidatedRange: invalidatedCharRange)
        noteEdit(textStorage, mask: editMask, range: newCharRange, delta: delta)
    }

    private func noteEdit(_ storage: NSTextStorage, mask: NSTextStorageEditActions, range: NSRange, delta: Int) {
        guard hasComputed else { return }   // computed from scratch when first drawn
        let s = storage.mutableString
        let length = s.length
        let location = range.location

        // Attributes only (bold, colour, a style…): numbering changes only if a paragraph's list
        // membership changed.
        if cacheValid, delta == 0, !mask.contains(.editedCharacters) {
            if range.length == 0 || listAttributesUnchanged(storage, in: range) { return }
        }

        // Typing: an insertion without paragraph breaks. Inside a paragraph nothing but positions
        // change; at a paragraph's start the inserted text becomes the paragraph's first character,
        // which now decides its list membership.
        if cacheValid, delta > 0, range.length == delta, location <= length, NSMaxRange(range) <= length {
            var hasBreak = false
            var i = location
            while i < NSMaxRange(range) {
                if Self.isParagraphBreak(s.character(at: i)) { hasBreak = true; break }
                i += 1
            }
            if !hasBreak {
                let startsParagraph = location == 0 || Self.isParagraphBreak(s.character(at: location - 1))
                if !startsParagraph || sameListMembership(storage, paragraphStart: location) {
                    shiftEntries(after: location, by: delta)
                    return
                }
            }
        }

        // Deletion that didn't touch a list paragraph's start.
        if cacheValid, delta < 0, range.length == 0 {
            let oldEnd = location - delta
            let first = firstEntryIndex(atOrAfter: location)
            if first >= entries.count || entries[first].start > oldEnd {
                shiftEntries(after: oldEnd, by: delta)
                return
            }
        }

        // Anything else may change numbering: keep the old markers (in new coordinates) to redraw
        // only the paragraphs whose marker changes.
        let oldEnd = NSMaxRange(range) - delta
        var kept: [Entry] = []
        kept.reserveCapacity(entries.count)
        for var e in entries {
            if e.start < location {
                kept.append(e)
            } else if e.start >= oldEnd {
                e.start += delta
                kept.append(e)
            }
            // Entries inside the edited range are redrawn by the edit itself.
        }
        entries = kept
        cacheValid = false
        scheduleRecompute()
    }

    /// True when the cached entry for the paragraph starting at `start` matches the list attribute
    /// at `start` now (both absent, or equal). Equal attributes give the same markers; the entry
    /// takes the current object.
    private func sameListMembership(_ storage: NSTextStorage, paragraphStart start: Int) -> Bool {
        let current: KtavListAttribute? = start < storage.length
            ? storage.attribute(.ktavList, at: start, effectiveRange: nil) as? KtavListAttribute : nil
        let i = firstEntryIndex(atOrAfter: start)
        let hasEntry = i < entries.count && entries[i].start == start
        guard let current else { return !hasEntry }
        guard hasEntry, entries[i].list.isEqual(current) else { return false }
        entries[i].list = current
        return true
    }

    /// For an attribute-only edit of `range`: true when every paragraph starting in it keeps its
    /// list membership (the attribute is read at the paragraph's first character).
    private func listAttributesUnchanged(_ storage: NSTextStorage, in range: NSRange) -> Bool {
        let s = storage.mutableString
        let length = s.length
        let end = min(NSMaxRange(range), length)
        guard range.location < end else { return true }
        var p = s.paragraphRange(for: NSRange(location: range.location, length: 0)).location
        if p < range.location {
            // That paragraph's first character wasn't edited: start with the next paragraph.
            p = NSMaxRange(s.paragraphRange(for: NSRange(location: range.location, length: 0)))
        }
        while p < end {
            if !sameListMembership(storage, paragraphStart: p) { return false }
            let next = NSMaxRange(s.paragraphRange(for: NSRange(location: p, length: 0)))
            if next <= p { break }
            p = next
        }
        return true
    }

    private func shiftEntries(after location: Int, by delta: Int) {
        var i = firstEntryIndex(atOrAfter: location + 1)
        while i < entries.count {
            entries[i].start += delta
            i += 1
        }
    }

    /// Index of the first entry whose start is ≥ `location`.
    private func firstEntryIndex(atOrAfter location: Int) -> Int {
        var lo = 0, hi = entries.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if entries[mid].start < location { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func scheduleRecompute() {
        guard !recomputeScheduled else { return }
        recomputeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.recomputeScheduled = false
            self.recomputeIfNeeded()
        }
    }

    /// Forces the numbering to be computed again (e.g. after list definitions change without a
    /// text edit). Normally edits do this automatically.
    func invalidateListNumbering() {
        cacheValid = false
        scheduleRecompute()
    }

    private func recomputeIfNeeded() {
        guard !cacheValid else { return }
        guard let storage = textStorage else { return }
        let old = entries
        let (fresh, state) = Self.computeEntries(storage)
        entries = fresh
        finalState = state
        cacheValid = true
        let redraw = hasComputed
        hasComputed = true
        guard redraw else { return }

        // Redraw the paragraphs whose marker changed (e.g. the items after an inserted one).
        var changed: [Int] = []
        var j = 0
        for e in fresh {
            while j < old.count && old[j].start < e.start { j += 1 }
            if j < old.count, old[j].start == e.start, old[j].marker == e.marker { continue }
            changed.append(e.start)
        }
        if !changed.isEmpty {
            // Never invalidate display from inside drawing.
            DispatchQueue.main.async { [weak self] in self?.redrawMarkers(at: changed) }
        }
        // The empty last paragraph's number may have changed too.
        DispatchQueue.main.async { [weak self] in self?.invalidateExtraLineMarker() }
    }

    private static func computeEntries(_ storage: NSTextStorage) -> ([Entry], ListNumbering.State) {
        var result: [Entry] = []
        var state = ListNumbering.State()
        let s = storage.mutableString
        let length = s.length
        guard length > 0 else { return (result, state) }
        storage.enumerateAttribute(.ktavList, in: NSRange(location: 0, length: length), options: []) { value, range, _ in
            guard let list = value as? KtavListAttribute else { return }
            var p = range.location
            if p > 0, !isParagraphBreak(s.character(at: p - 1)) {
                // The run starts inside a paragraph (its first character decides): skip to the next one.
                p = NSMaxRange(s.paragraphRange(for: NSRange(location: p, length: 0)))
            }
            let end = NSMaxRange(range)
            while p < end {
                let marker = state.next(ListNumbering.Item(list: list.list, level: list.level))
                result.append(Entry(start: p, list: list, marker: marker))
                let next = NSMaxRange(s.paragraphRange(for: NSRange(location: p, length: 0)))
                if next <= p { break }
                p = next
            }
        }
        return (result, state)
    }

    private func redrawMarkers(at starts: [Int]) {
        guard let storage = textStorage else { return }
        let length = storage.length
        let laidOut = firstUnlaidCharacterIndex()
        for start in starts where start < length {
            if start < laidOut {
                let glyph = glyphIndexForCharacter(at: start)
                guard glyph < numberOfGlyphs,
                      let container = textContainer(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true),
                      let tv = container.textView else { continue }
                let rect = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
                guard !rect.isEmpty else { continue }
                let origin = tv.textContainerOrigin
                tv.setNeedsDisplay(rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: 0))
            } else {
                invalidateDisplay(forCharacterRange: NSRange(location: start, length: 1))
            }
        }
    }

    /// Redraws the empty last paragraph (its marker depends on the typing attributes).
    func invalidateExtraLineMarker() {
        guard let container = extraLineFragmentTextContainer, let tv = container.textView else { return }
        let rect = extraLineFragmentRect
        guard rect.height > 0 else { return }
        let origin = tv.textContainerOrigin
        tv.setNeedsDisplay(NSRect(x: tv.bounds.minX, y: rect.minY + origin.y, width: tv.bounds.width, height: rect.height))
    }

    // MARK: - Queries used by the editor

    /// The marker shown for the list paragraph starting at `start`, if any.
    func marker(forParagraphAt start: Int) -> String? {
        recomputeIfNeeded()
        let i = firstEntryIndex(atOrAfter: start)
        guard i < entries.count, entries[i].start == start else { return nil }
        return entries[i].marker
    }

    // MARK: - Drawing

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard glyphsToShow.length > 0, let storage = textStorage, storage.length > 0 else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        drawTabLeaders(glyphsToShow: glyphsToShow, origin: origin, storage: storage)
        recomputeIfNeeded()
        guard !entries.isEmpty else { return }
        let end = NSMaxRange(charRange)
        var i = firstEntryIndex(atOrAfter: charRange.location)
        while i < entries.count, entries[i].start < end {
            let entry = entries[i]
            i += 1
            guard entry.start < storage.length else { break }
            let glyph = glyphIndexForCharacter(at: entry.start)
            guard NSLocationInRange(glyph, glyphsToShow) else { continue }
            drawMarker(entry.marker, list: entry.list, paragraphStart: entry.start, glyph: glyph, origin: origin, storage: storage)
        }
    }

    private func drawMarker(_ marker: String, list: KtavListAttribute, paragraphStart start: Int, glyph: Int,
                            origin: NSPoint, storage: NSTextStorage) {
        guard let container = textContainer(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true) else { return }
        let lineRect = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
        guard !lineRect.isEmpty else { return }
        let baseline = lineRect.minY + location(forGlyphAt: glyph).y
        let attrs = storage.attributes(at: start, effectiveRange: nil)
        let ps = (attrs[.paragraphStyle] as? NSParagraphStyle) ?? .default
        let isRTL = Self.isRightToLeft(ps, storage: storage, paragraphStart: start)
        draw(marker: marker, list: list, attributes: attrs, paragraphStyle: ps, isRTL: isRTL,
             lineRect: lineRect, baseline: baseline, padding: container.lineFragmentPadding, origin: origin)
    }

    /// Draws the marker of the empty last paragraph (after a final paragraph break, or in an empty
    /// document), whose formatting lives only in the typing attributes. Called by the text view
    /// that shows the extra line fragment.
    func drawExtraLineMarker(in textView: NSTextView) {
        guard let storage = textStorage, let container = extraLineFragmentTextContainer,
              container === textView.textContainer else { return }
        let length = storage.length
        if length > 0, !Self.isParagraphBreak(storage.mutableString.character(at: length - 1)) { return }
        let sel = textView.selectedRange()
        guard sel.location >= length else { return }   // its formatting is known only while the caret is there
        let typing = textView.typingAttributes
        guard let list = typing[.ktavList] as? KtavListAttribute else { return }
        let rect = extraLineFragmentRect
        guard rect.height > 0 else { return }
        recomputeIfNeeded()
        var state = finalState
        let marker = state.next(ListNumbering.Item(list: list.list, level: list.level))
        let ps = (typing[.paragraphStyle] as? NSParagraphStyle) ?? textView.defaultParagraphStyle ?? .default
        let font = (typing[.font] as? NSFont) ?? TextDefaults.bodyFont()
        // Baseline: the line's natural height sits at the bottom, below the space before.
        let natural = defaultLineHeight(for: font)
        let before = ps.paragraphSpacingBefore
        let extra = max(0, rect.height - before - natural)
        let baseline = rect.minY + before + extra + defaultBaselineOffset(for: font)
        var isRTL = ps.baseWritingDirection == .rightToLeft
        if ps.baseWritingDirection == .natural {
            isRTL = NSParagraphStyle.defaultWritingDirection(forLanguage: nil) == .rightToLeft
        }
        draw(marker: marker, list: list, attributes: typing, paragraphStyle: ps, isRTL: isRTL, lineRect: rect,
             baseline: baseline, padding: container.lineFragmentPadding, origin: textView.textContainerOrigin)
    }

    private static func isRightToLeft(_ ps: NSParagraphStyle, storage: NSTextStorage, paragraphStart start: Int) -> Bool {
        switch ps.baseWritingDirection {
        case .rightToLeft: return true
        case .leftToRight: return false
        default:
            let s = storage.mutableString
            let paragraph = s.paragraphRange(for: NSRange(location: start, length: 0))
            let sample = NSRange(location: paragraph.location, length: min(paragraph.length, 256))
            switch BidiDetector.firstStrongDirection(s.substring(with: sample)) {
            case .rightToLeft: return true
            case .leftToRight: return false
            case .neutral: return NSParagraphStyle.defaultWritingDirection(forLanguage: nil) == .rightToLeft
            }
        }
    }

    private struct MarkerFontKey: Hashable {
        let family: String
        let size: CGFloat
    }
    /// Marker fonts by (family, size), nil when the family has no font: markers are drawn on every
    /// repaint, and a font lookup is a font-matching query.
    private var markerFonts: [MarkerFontKey: NSFont?] = [:]

    private func markerFont(family: String, size: CGFloat) -> NSFont? {
        let key = MarkerFontKey(family: family, size: size)
        if let known = markerFonts[key] { return known }
        let display = AttributeMapping.displayFamily(for: family)
        let font = NSFontManager.shared.font(withFamily: display, traits: [], weight: 5, size: size)
        markerFonts.updateValue(font, forKey: key)
        return font
    }

    private func draw(marker: String, list: KtavListAttribute, attributes attrs: [NSAttributedString.Key: Any],
                      paragraphStyle ps: NSParagraphStyle, isRTL: Bool, lineRect: NSRect, baseline: CGFloat,
                      padding: CGFloat, origin: NSPoint) {
        guard !marker.isEmpty, let context = NSGraphicsContext.current else { return }
        let level = list.levelDefinition

        // Font and colour of the paragraph's first character (full size for super/subscript text).
        var font = (attrs[.font] as? NSFont) ?? TextDefaults.bodyFont()
        if ((attrs[.superscript] as? Int) ?? 0) != 0,
           let nominal = (attrs[.ktavRunExtras] as? KtavRunExtras)?.scriptNominalSize, nominal > 0 {
            font = NSFontManager.shared.convert(font, toSize: CGFloat(nominal))
        }
        // Not a symbol font for a marker of Unicode characters (`DocListLevel.effectiveMarkerFont`).
        if let family = level.effectiveMarkerFont, let f = markerFont(family: family, size: font.pointSize) {
            font = f
        }
        let color = ((attrs[.foregroundColor] as? NSColor) ?? .black).usingColorSpace(.sRGB) ?? .black

        // A directional mark makes the marker read in the paragraph's direction ("1." → ".1" in RTL).
        let text = (isRTL ? "\u{200F}" : "\u{200E}") + marker
        let ctAttributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: ctAttributes))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))

        // Word: the marker is anchored `hanging` points before the text indent and aligned at that
        // point (start: begins there, center: centred on it, end: ends there).
        let anchor = ps.headIndent - CGFloat(level.hanging)
        var startOffset: CGFloat
        switch level.alignment {
        case .center: startOffset = anchor - width / 2
        case .end: startOffset = anchor - width
        default: startOffset = anchor
        }
        startOffset = max(0, startOffset)
        let x: CGFloat
        if isRTL {
            x = lineRect.maxX - padding - startOffset - width
        } else {
            x = lineRect.minX + padding + startOffset
        }

        let cg = context.cgContext
        cg.saveGState()
        cg.textMatrix = context.isFlipped ? CGAffineTransform(scaleX: 1, y: -1) : .identity
        cg.textPosition = CGPoint(x: origin.x + x, y: origin.y + baseline)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    // MARK: - Tab leaders

    /// The `NSTextTab` option that holds a tab stop's Word leader: a `DocTabStop.Leader` raw value
    /// ("dot", "hyphen", "underscore"; absent = none). `AttributeMapping` writes and reads it.
    static let tabLeaderOption = AttributeMapping.tabLeaderOption   // one key for writer and reader

    /// The character a leader is drawn with.
    static func leaderCharacter(_ value: Any?) -> String? {
        switch value as? String {
        case "dot"?: return "."
        case "hyphen"?: return "-"
        case "underscore"?, "heavy"?: return "_"
        case "middleDot"?: return "\u{00B7}"
        default: return nil
        }
    }

    private static func hasLeaders(_ ps: NSParagraphStyle) -> Bool {
        ps.tabStops.contains { leaderCharacter($0.options[tabLeaderOption]) != nil }
    }

    /// Draws Word tab leaders ("Heading ........ 12") across the whitespace of the tabs whose tab
    /// stop has one, on the lines of `glyphsToShow`. Only paragraphs with leader stops are scanned.
    private func drawTabLeaders(glyphsToShow: NSRange, origin: NSPoint, storage: NSTextStorage) {
        guard NSMaxRange(glyphsToShow) <= numberOfGlyphs else { return }
        // Whole lines: a redraw of part of a line (e.g. around the caret) may not include the tab
        // glyph itself but still erase part of its leader.
        var firstLine = NSRange(location: NSNotFound, length: 0), lastLine = NSRange(location: NSNotFound, length: 0)
        _ = lineFragmentRect(forGlyphAt: glyphsToShow.location, effectiveRange: &firstLine, withoutAdditionalLayout: true)
        _ = lineFragmentRect(forGlyphAt: NSMaxRange(glyphsToShow) - 1, effectiveRange: &lastLine, withoutAdditionalLayout: true)
        var lines = glyphsToShow
        if firstLine.location != NSNotFound, firstLine.length > 0 { lines = NSUnionRange(lines, firstLine) }
        if lastLine.location != NSNotFound, lastLine.length > 0 { lines = NSUnionRange(lines, lastLine) }
        lines = NSIntersectionRange(lines, NSRange(location: 0, length: numberOfGlyphs))
        let range = NSIntersectionRange(characterRange(forGlyphRange: lines, actualGlyphRange: nil),
                                        NSRange(location: 0, length: storage.length))
        guard range.length > 0 else { return }
        let s = storage.mutableString
        storage.enumerateAttribute(.paragraphStyle, in: range, options: []) { value, run, _ in
            guard let ps = value as? NSParagraphStyle, Self.hasLeaders(ps) else { return }
            let stops = ps.tabStops.sorted { $0.location < $1.location }
            var search = run
            while search.length > 0 {
                let found = s.range(of: "\t", options: .literal, range: search)
                guard found.location != NSNotFound, found.length > 0 else { break }
                drawLeader(forTabAt: found.location, stops: stops, paragraphStyle: ps, lines: lines,
                           origin: origin, storage: storage)
                let next = NSMaxRange(found)
                search = NSRange(location: next, length: max(0, NSMaxRange(run) - next))
            }
        }
    }

    private func drawLeader(forTabAt index: Int, stops: [NSTextTab], paragraphStyle ps: NSParagraphStyle,
                            lines: NSRange, origin: NSPoint, storage: NSTextStorage) {
        let glyph = glyphIndexForCharacter(at: index)
        guard NSLocationInRange(glyph, lines), glyph < numberOfGlyphs, propertyForGlyph(at: glyph) != .null,
              let container = textContainer(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true),
              let context = NSGraphicsContext.current else { return }
        let lineRect = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
        guard !lineRect.isEmpty else { return }

        // The tab's whitespace — from the end of the text before it to the start of the text after
        // it — is what the selection highlights for the tab glyph (visual, so right to left too).
        var gap = NSRect.null
        enumerateEnclosingRects(forGlyphRange: NSRange(location: glyph, length: 1),
                                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                in: container) { rect, _ in
            gap = gap.union(rect)
        }
        guard !gap.isNull else { return }
        let padding = container.lineFragmentPadding
        // Horizontal extent only, kept inside the line.
        let gapMinX = max(gap.minX, lineRect.minX + padding), gapMaxX = min(gap.maxX, lineRect.maxX - padding)
        guard gapMaxX - gapMinX > 1 else { return }

        // The tab stop this tab went to: the first one past the pen position where the tab starts,
        // measured from the paragraph's start edge (the right edge in right-to-left paragraphs).
        let isRTL = Self.isRightToLeft(ps, storage: storage, paragraphStart: index)
        let pen = isRTL ? (lineRect.maxX - padding) - gapMaxX : gapMinX - (lineRect.minX + padding)
        guard let stop = stops.first(where: { $0.location > pen + 0.01 }),
              let leader = Self.leaderCharacter(stop.options[Self.tabLeaderOption]) else { return }

        // The tab character's font and colour (Word draws the leader in the tab's formatting).
        let attrs = storage.attributes(at: index, effectiveRange: nil)
        let font = (attrs[.font] as? NSFont) ?? TextDefaults.bodyFont()
        let color = ((attrs[.foregroundColor] as? NSColor) ?? .black).usingColorSpace(.sRGB) ?? .black
        let unit = leaderWidth(leader, font: font)
        guard unit > 0.5 else { return }

        // Leader characters sit on a grid from the line's start edge, so the leaders of a table of
        // contents line up; a point of air on both sides keeps them off the text.
        let inset: CGFloat = 1
        let low = gapMinX + inset, high = gapMaxX - inset
        let first: CGFloat
        let count: Int
        if isRTL {
            let anchor = lineRect.maxX - padding
            let right = anchor - ((anchor - high) / unit).rounded(.up) * unit
            let n = ((right - low) / unit).rounded(.down)
            guard n >= 1, n < 10_000 else { return }
            count = Int(n)
            first = right - CGFloat(count) * unit
        } else {
            let anchor = lineRect.minX + padding
            let left = anchor + ((low - anchor) / unit).rounded(.up) * unit
            let n = ((high - left) / unit).rounded(.down)
            guard n >= 1, n < 10_000 else { return }
            count = Int(n)
            first = left
        }

        let baseline = lineRect.minY + location(forGlyphAt: glyph).y
        let ctAttributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        let text = String(repeating: leader, count: count)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: ctAttributes))
        let cg = context.cgContext
        cg.saveGState()
        cg.textMatrix = context.isFlipped ? CGAffineTransform(scaleX: 1, y: -1) : .identity
        cg.textPosition = CGPoint(x: origin.x + first, y: origin.y + baseline)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    private struct LeaderKey: Hashable {
        let font: String
        let size: CGFloat
        let character: String
    }
    /// Advance of a leader character by font (leaders are drawn on every repaint).
    private var leaderWidths: [LeaderKey: CGFloat] = [:]

    private func leaderWidth(_ character: String, font: NSFont) -> CGFloat {
        let key = LeaderKey(font: font.fontName, size: font.pointSize, character: character)
        if let known = leaderWidths[key] { return known }
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: character, attributes: attributes))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if leaderWidths.count > 256 { leaderWidths.removeAll() }
        leaderWidths[key] = width
        return width
    }
}

/// TextKit's typesetter with one guard. A table row can't continue on the next page, and a
/// paragraph in a cell with at least a page of space before (or after) it (Word allows 1584 pt; a damaged
/// file can ask for more) makes the typesetter retry the row forever, which froze the window as
/// soon as such a document was shown. In a cell the space shown around a paragraph therefore
/// stays well under the page's height. Only the layout: the paragraph keeps its own spacing, and
/// that is what gets saved. Everything else is the stock typesetter (`super`).
final class KtavTypesetter: NSATSTypesetter {

    /// The share of the text container's height that space before or after a cell paragraph may take.
    static let maximumCellSpacingShare: CGFloat = 0.75

    override func paragraphSpacing(beforeGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        cellSpacing(super.paragraphSpacing(beforeGlyphAt: glyphIndex, withProposedLineFragmentRect: rect))
    }

    override func paragraphSpacing(afterGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        cellSpacing(super.paragraphSpacing(afterGlyphAt: glyphIndex, withProposedLineFragmentRect: rect))
    }

    private func cellSpacing(_ spacing: CGFloat) -> CGFloat {
        guard spacing > 0, let height = currentTextContainer?.size.height, height > 0, height < 1_000_000,
              currentParagraphStyle?.textBlocks.contains(where: { $0 is NSTextTableBlock }) == true else { return spacing }
        return min(spacing, floor(height * Self.maximumCellSpacingShare))
    }
}
