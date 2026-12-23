import Foundation

/// A fast scan over the tags of WordprocessingML parts for content `DocxReader` cannot keep.
/// Tags are matched by their conventional prefixes (w:, m:, v:, wps:, c:, dgm:, mc:), and
/// `mc:Fallback` branches are skipped because the reader uses the `mc:Choice` content.
struct DocxFeatureScanner {
    var comments = false
    var trackedChanges = false
    var textBoxes = false
    var equations = false
    var drawings = false
    /// Embedded or linked OLE objects (an Excel table, a Visio drawing …): only their picture is kept.
    var embeddedObjects = false

    private var fallbackDepth = 0
    private var shapeTypeDepth = 0
    /// VML shapes and DrawingML shapes being scanned: does the shape have a picture or text?
    private var vmlShapes: [Bool] = []
    private var dmlShapes: [Bool] = []

    static let trackedNames: Set<String> = ["w:ins", "w:del", "w:moveFrom", "w:moveTo", "w:cellIns", "w:cellDel",
                                            "w:cellMerge", "w:numberingChange", "w:tblGridChange"]
    static let vmlShapeNames: Set<String> = ["v:shape", "v:rect", "v:roundrect", "v:oval", "v:line", "v:polyline",
                                             "v:arc", "v:curve"]

    mutating func scan(_ data: Data) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            scan(bytes)
        }
        fallbackDepth = 0
        shapeTypeDepth = 0
        vmlShapes.removeAll()
        dmlShapes.removeAll()
    }

    static func contains(_ data: Data, _ needle: String) -> Bool {
        data.range(of: Data(needle.utf8)) != nil
    }

    private mutating func scan(_ b: UnsafeBufferPointer<UInt8>) {
        let n = b.count
        var i = 0
        func skip(past terminator: [UInt8], from start: Int) -> Int {
            var k = start
            while k + terminator.count <= n {
                if b[k] == terminator[0] {
                    var match = true
                    for t in 1..<terminator.count where b[k + t] != terminator[t] { match = false; break }
                    if match { return k + terminator.count }
                }
                k += 1
            }
            return n
        }
        while i < n {
            if b[i] != 0x3C { i += 1; continue }        // '<'
            i += 1
            guard i < n else { break }
            let first = b[i]
            if first == 0x21 {                           // '!': comment, CDATA, DOCTYPE
                if i + 2 < n, b[i + 1] == 0x2D, b[i + 2] == 0x2D { i = skip(past: [0x2D, 0x2D, 0x3E], from: i + 3) }
                else if i + 1 < n, b[i + 1] == 0x5B { i = skip(past: [0x5D, 0x5D, 0x3E], from: i + 1) }
                else { i = skip(past: [0x3E], from: i) }
                continue
            }
            if first == 0x3F { i = skip(past: [0x3F, 0x3E], from: i); continue }   // '?'
            var closing = false
            if first == 0x2F { closing = true; i += 1 }   // '/'
            let nameStart = i
            while i < n {
                let c = b[i]
                if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3E || c == 0x2F { break }
                i += 1
            }
            let nameEnd = i
            var quote: UInt8 = 0
            var selfClosing = false
            while i < n {
                let c = b[i]
                if quote != 0 {
                    if c == quote { quote = 0 }
                } else if c == 0x22 || c == 0x27 {
                    quote = c
                } else if c == 0x3E {
                    selfClosing = i > nameStart && b[i - 1] == 0x2F
                    break
                }
                i += 1
            }
            i += 1
            guard nameEnd > nameStart else { continue }
            let name = String(decoding: UnsafeBufferPointer(rebasing: b[nameStart..<nameEnd]), as: UTF8.self)
            handle(name, closing: closing, selfClosing: selfClosing)
        }
    }

    private mutating func handle(_ name: String, closing: Bool, selfClosing: Bool) {
        let opening = !closing
        if name == "mc:Fallback" {
            if opening && !selfClosing { fallbackDepth += 1 } else if closing && fallbackDepth > 0 { fallbackDepth -= 1 }
            return
        }
        guard fallbackDepth == 0 else { return }

        if name == "v:shapetype" {
            if opening && !selfClosing { shapeTypeDepth += 1 } else if closing && shapeTypeDepth > 0 { shapeTypeDepth -= 1 }
            return
        }
        guard shapeTypeDepth == 0 else { return }

        if opening {
            if name == "w:commentReference" || name == "w:commentRangeStart" { comments = true }
            if Self.trackedNames.contains(name) || name.hasSuffix("PrChange") { trackedChanges = true }
            if name == "w:txbxContent" { textBoxes = true }
            if name == "m:oMath" || name == "m:oMathPara" { equations = true }
            if name == "c:chart" || name == "dgm:relIds" || name == "wpc:wpc" || name == "cx:chart" { drawings = true }
            if name == "o:OLEObject" || name == "w:objectEmbed" || name == "w:objectLink" { embeddedObjects = true }
        }
        switch name {
        case "wps:wsp":
            if selfClosing { drawings = true }
            else if opening { dmlShapes.append(false) }
            else if let kept = dmlShapes.popLast(), !kept { drawings = true }
        case "wps:txbx", "a:blip":
            if opening, !dmlShapes.isEmpty { dmlShapes[dmlShapes.count - 1] = true }
        case "v:imagedata", "v:textbox":
            if opening, !vmlShapes.isEmpty { vmlShapes[vmlShapes.count - 1] = true }
        default:
            if Self.vmlShapeNames.contains(name) {
                if selfClosing { drawings = true }
                else if opening { vmlShapes.append(false) }
                else if let kept = vmlShapes.popLast(), !kept { drawings = true }
            }
        }
    }
}
