import XCTest
@testable import KtavCore

/// Developer aid: `KTAV_DOCX_SAMPLES=/path/to/dir` reads every .docx in the directory and prints
/// what DocxReader made of it (on Linux the files must use stored ZIP entries). Does nothing
/// without the variable.
final class DocxSampleDumpTests: XCTestCase {

    func testDumpSamples() throws {
        guard let dir = ProcessInfo.processInfo.environment["KTAV_DOCX_SAMPLES"] else { return }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".docx") }.sorted()
        for file in files {
            let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(file))
            print("===== \(file)")
            do {
                let m = try DocxReader().read(data)
                print(Self.dump(m))
                print("features: \(DocxInspector.inspect(data)?.features.map(\.rawValue) ?? [])")
            } catch {
                print("ERROR: \(error)")
            }
        }
    }

    static func dump(_ m: DocModel) -> String {
        var out = "title=\(m.title ?? "-") author=\(m.author ?? "-") font=\(m.defaultFontFamily) \(m.defaultFontSize) lang=\(m.defaultLanguage ?? "-")\n"
        out += "page=\(m.page.width)x\(m.page.height) margins=\(m.page.margins) rtl=\(m.rtlSection) titlePg=\(m.differentFirstPage)\n"
        out += "styles=\(m.styles.count) lists=\(m.lists.map { "\($0.id):\($0.levels.first.map { "\($0.format.rawValue) '\($0.text)' \($0.indent)/\($0.hanging)" } ?? "")" })\n"
        for (name, set) in [("header", m.headers), ("footer", m.footers)] {
            for (kind, blocks) in [("primary", set.primary), ("first", set.first), ("even", set.even)] {
                if let blocks { out += "\(name).\(kind): " + blocks.map(describe).joined(separator: " | ") + "\n" }
            }
        }
        for b in m.blocks { out += describe(b) + "\n" }
        return out
    }

    static func describe(_ b: DocBlock) -> String {
        switch b {
        case .paragraph(let p):
            var s = "P[\(p.styleId ?? "-")\(p.isRTL ? " rtl" : "") \(p.alignment.rawValue) ind=\(p.startIndent)/\(p.firstLineIndent) "
            s += "sp=\(p.spaceBefore)/\(p.spaceAfter) line=\(p.lineHeightMultiple)"
            if let l = p.list { s += " list=\(l.listId).\(l.level)" }
            if let sb = p.sectionBreak { s += " section=\(sb.rawValue)" }
            s += "] "
            s += p.runs.map { r -> String in
                var flags = ""
                if r.bold { flags += "b" }
                if r.italic { flags += "i" }
                if r.underline { flags += "u" }
                if let c = r.colorHex { flags += "#\(c)" }
                if let l = r.link { flags += "→\(l)" }
                if let a = r.anchor { flags += "⚓\(a)" }
                let font = "\(r.fontFamily ?? "?") \(r.fontSize.map { String($0) } ?? "?")"
                switch r.content {
                case .text(let t): return "«\(t)»(\(font)\(flags.isEmpty ? "" : " " + flags))"
                case .image(let i): return "[image \(i.fileExtension) \(i.widthPoints)x\(i.heightPoints)]"
                case .field(let f): return "{\(f.kind.rawValue)=\(f.result)}"
                case .note(let n): return "[\(n.kind.rawValue): \(n.blocks.map(describe).joined(separator: " "))]"
                }
            }.joined()
            return s
        case .table(let t):
            let cells = t.cells.map { c in "(\(c.row),\(c.column) \(c.rowSpan)x\(c.columnSpan)) " + c.paragraphs.map(\.plainText).joined(separator: "/") }
            return "TABLE \(t.numberOfColumns) cols widths=\(t.columnWidths) bordered=\(t.bordered) rtl=\(t.isRTL) style=\(t.styleId ?? "-"): " + cells.joined(separator: "; ")
        }
    }
}
