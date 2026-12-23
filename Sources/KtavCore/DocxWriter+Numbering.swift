import Foundation

// MARK: - numbering.xml

extension DocxWriter {

    /// Word numbering for `DocModel.lists`: one `w:abstractNum` per counter group (lists in a group
    /// continue each other's numbers) and one `w:num` per list.
    struct NumberingPlan {
        struct Abstract { var id: Int; var levels: [DocListLevel] }
        struct Override { var level: Int; var start: Int?; var definition: DocListLevel? }
        struct Num { var numId: Int; var abstractId: Int; var overrides: [Override] }

        private(set) var abstracts: [Abstract] = []
        private(set) var nums: [Num] = []
        /// DocList.id → (numId, list).
        private var byList: [Int: (numId: Int, list: DocList)] = [:]

        var isEmpty: Bool { nums.isEmpty }

        init(lists: [DocList]) {
            var unique: [DocList] = []
            var seen: Set<Int> = []
            for l in lists where !seen.contains(l.id) { seen.insert(l.id); unique.append(l) }
            // Keep DocList ids as numIds where valid (> 0); give the others free ids.
            var used = Set(unique.map { $0.id }.filter { $0 > 0 })
            var nextFree = (used.max() ?? 0) + 1
            var groups: [String: Int] = [:]
            for list in unique {
                var numId = list.id
                if numId <= 0 {
                    while used.contains(nextFree) { nextFree += 1 }
                    numId = nextFree
                    used.insert(numId)
                }
                let levels = (0..<9).map { list.level($0) }
                let key = list.counterGroup.map { "g\($0)" } ?? "l\(list.id)"
                var overrides: [Override] = []
                let abstractId: Int
                if let a = groups[key] {
                    abstractId = a
                    let shared = abstracts[a].levels
                    for i in 0..<9 where shared[i] != levels[i] {
                        overrides.append(Override(level: i, start: nil, definition: levels[i]))
                    }
                } else {
                    abstractId = abstracts.count
                    abstracts.append(Abstract(id: abstractId, levels: levels))
                    groups[key] = abstractId
                }
                for (level, start) in list.startOverrides where (0...8).contains(level) {
                    if let i = overrides.firstIndex(where: { $0.level == level }) {
                        overrides[i].start = start
                    } else {
                        overrides.append(Override(level: level, start: start, definition: nil))
                    }
                }
                overrides.sort { $0.level < $1.level }
                nums.append(Num(numId: numId, abstractId: abstractId, overrides: overrides))
                byList[list.id] = (numId, list)
            }
        }

        /// numPr for a paragraph's list reference (nil when the list is not defined).
        func reference(_ ref: DocListRef) -> NumberingReference? {
            guard let entry = byList[ref.listId] else { return nil }
            let level = max(0, min(8, ref.level))
            return NumberingReference(level: level, numId: entry.numId, definition: entry.list.level(level))
        }
    }

    func numberingXML(_ ctx: Context) -> String? {
        let plan = ctx.numbering
        guard !plan.isEmpty else { return nil }
        var x = Self.xmlDeclaration + "<w:numbering xmlns:w=\"\(Self.wNS)\">"
        for a in plan.abstracts {
            let multilevel = a.levels.contains { l in
                l.isLegal || l.text.components(separatedBy: "%").count > 2
            }
            x += "<w:abstractNum w:abstractNumId=\"\(a.id)\">"
            let nsid = String(UInt32(truncatingIfNeeded: 0x4B54_0000 + a.id), radix: 16, uppercase: true)
            x += "<w:nsid w:val=\"\(String(repeating: "0", count: max(0, 8 - nsid.count)) + nsid)\"/>"
            x += "<w:multiLevelType w:val=\"\(multilevel ? "multilevel" : "hybridMultilevel")\"/>"
            for (i, level) in a.levels.enumerated() { x += levelXML(level, index: i) }
            x += "</w:abstractNum>"
        }
        for n in plan.nums {
            x += "<w:num w:numId=\"\(n.numId)\"><w:abstractNumId w:val=\"\(n.abstractId)\"/>"
            for o in n.overrides {
                x += "<w:lvlOverride w:ilvl=\"\(o.level)\">"
                if let s = o.start { x += "<w:startOverride w:val=\"\(max(0, s))\"/>" }
                if let d = o.definition { x += levelXML(d, index: o.level) }
                x += "</w:lvlOverride>"
            }
            x += "</w:num>"
        }
        return x + "</w:numbering>"
    }

    /// Fonts whose glyphs live in the private-use area; our bullets are real Unicode characters
    /// (see `DocListLevel.effectiveMarkerFont` for the ones the reader could not convert).
    static let symbolFonts: Set<String> = ["symbol", "wingdings", "wingdings 2", "wingdings 3", "webdings",
                                           "zapf dingbats", "zapfdingbats", "marlett"]

    /// One `w:lvl`, children in CT_Lvl order.
    func levelXML(_ l: DocListLevel, index: Int) -> String {
        var x = "<w:lvl w:ilvl=\"\(index)\">"
        x += "<w:start w:val=\"\(max(0, l.start))\"/>"
        x += "<w:numFmt w:val=\"\(l.format.rawValue)\"/>"
        if let r = l.restartAfterLevel { x += "<w:lvlRestart w:val=\"\(max(0, min(9, r)))\"/>" }
        if l.isLegal { x += "<w:isLgl/>" }
        switch l.suffix {
        case .tab: break
        case .space: x += "<w:suff w:val=\"space\"/>"
        case .nothing: x += "<w:suff w:val=\"nothing\"/>"
        }
        let text = l.format == .bullet && l.text.isEmpty ? "•" : l.text
        x += "<w:lvlText w:val=\"\(Self.esc(text))\"/>"
        let jc: String
        switch l.alignment {
        case .center: jc = "center"
        case .end: jc = "right"
        default: jc = "left"
        }
        x += "<w:lvlJc w:val=\"\(jc)\"/>"
        // Logical indents: w:left/w:right are start/end in right-to-left paragraphs.
        let hanging = Self.tw(l.hanging)
        x += "<w:pPr><w:ind w:left=\"\(Self.tw(l.indent))\""
        x += hanging >= 0 ? " w:hanging=\"\(hanging)\"/>" : " w:firstLine=\"\(-hanging)\"/>"
        x += "</w:pPr>"
        if let font = l.effectiveMarkerFont {
            let e = Self.esc(font)
            x += "<w:rPr><w:rFonts w:ascii=\"\(e)\" w:hAnsi=\"\(e)\" w:eastAsia=\"\(e)\" w:cs=\"\(e)\" w:hint=\"default\"/></w:rPr>"
        }
        return x + "</w:lvl>"
    }
}

extension DocListLevel {
    /// The font the marker is drawn and saved in (nil = the paragraph's font): `markerFont`, except
    /// a symbol font (Symbol, Wingdings …) for a marker of real Unicode characters, where it would
    /// show the wrong glyph. A bullet the reader could not convert to Unicode (Wingdings 2/3,
    /// Webdings, unmapped codes) is still a symbol-font code — a private-use character U+F000–F0FF
    /// or a character code up to U+00FF — and keeps its font.
    public var effectiveMarkerFont: String? {
        guard let font = markerFont, !font.isEmpty else { return nil }
        guard DocxWriter.symbolFonts.contains(font.lowercased()) else { return font }
        let symbolCodes = format == .bullet && text.unicodeScalars.contains {
            (0xF000...0xF0FF).contains($0.value) || (0x21...0xFF).contains($0.value)
        }
        return symbolCodes ? font : nil
    }
}
