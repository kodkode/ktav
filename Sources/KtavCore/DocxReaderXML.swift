import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The XML namespaces the .docx reader understands. Transitional and strict URIs map to the
/// same case, so the reader matches elements by meaning rather than by prefix.
enum XNS: UInt8 {
    case none           // attribute without a prefix
    case other          // a namespace the reader does not know
    case w, r, wp, a, pic, v, o, w10, mc, m, wps, wpg, wpc, c, dgm, xml
    case pkgRel, cp, dc, extProps, customProps, vt
    case w14, w15, wp14, a14

    static let byURI: [String: XNS] = [
        "http://schemas.openxmlformats.org/wordprocessingml/2006/main": .w,
        "http://purl.oclc.org/ooxml/wordprocessingml/main": .w,
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships": .r,
        "http://purl.oclc.org/ooxml/officeDocument/relationships": .r,
        "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing": .wp,
        "http://purl.oclc.org/ooxml/drawingml/wordprocessingDrawing": .wp,
        "http://schemas.openxmlformats.org/drawingml/2006/main": .a,
        "http://purl.oclc.org/ooxml/drawingml/main": .a,
        "http://schemas.openxmlformats.org/drawingml/2006/picture": .pic,
        "http://purl.oclc.org/ooxml/drawingml/picture": .pic,
        "urn:schemas-microsoft-com:vml": .v,
        "urn:schemas-microsoft-com:office:office": .o,
        "urn:schemas-microsoft-com:office:word": .w10,
        "http://schemas.openxmlformats.org/markup-compatibility/2006": .mc,
        "http://schemas.openxmlformats.org/officeDocument/2006/math": .m,
        "http://purl.oclc.org/ooxml/officeDocument/math": .m,
        "http://schemas.microsoft.com/office/word/2010/wordprocessingShape": .wps,
        "http://schemas.microsoft.com/office/word/2010/wordprocessingGroup": .wpg,
        "http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas": .wpc,
        "http://schemas.openxmlformats.org/drawingml/2006/chart": .c,
        "http://purl.oclc.org/ooxml/drawingml/chart": .c,
        "http://schemas.openxmlformats.org/drawingml/2006/diagram": .dgm,
        "http://purl.oclc.org/ooxml/drawingml/diagram": .dgm,
        "http://www.w3.org/XML/1998/namespace": .xml,
        "http://schemas.openxmlformats.org/package/2006/relationships": .pkgRel,
        "http://schemas.openxmlformats.org/package/2006/metadata/core-properties": .cp,
        "http://purl.org/dc/elements/1.1/": .dc,
        "http://schemas.openxmlformats.org/officeDocument/2006/extended-properties": .extProps,
        "http://purl.oclc.org/ooxml/officeDocument/extendedProperties": .extProps,
        "http://schemas.openxmlformats.org/officeDocument/2006/custom-properties": .customProps,
        "http://purl.oclc.org/ooxml/officeDocument/customProperties": .customProps,
        "http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes": .vt,
        "http://purl.oclc.org/ooxml/officeDocument/docPropsVTypes": .vt,
        "http://schemas.microsoft.com/office/word/2010/wordml": .w14,
        "http://schemas.microsoft.com/office/word/2012/wordml": .w15,
        "http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing": .wp14,
        "http://schemas.microsoft.com/office/drawing/2010/main": .a14,
    ]

    /// Conventional prefixes, used only when a document forgets to declare one.
    static let wellKnownPrefixes: [String: XNS] = [
        "w": .w, "r": .r, "wp": .wp, "a": .a, "pic": .pic, "v": .v, "o": .o, "w10": .w10, "mc": .mc,
        "m": .m, "wps": .wps, "wpg": .wpg, "wpc": .wpc, "c": .c, "dgm": .dgm, "xml": .xml,
        "w14": .w14, "w15": .w15, "wp14": .wp14, "a14": .a14, "dc": .dc, "cp": .cp, "vt": .vt,
    ]

    init(uri: String?) {
        guard let uri, !uri.isEmpty else { self = .none; return }
        self = XNS.byURI[uri] ?? .other
    }

    /// Content in this namespace can be read, so an `mc:Choice` requiring it is taken. Not
    /// `wp14`: Word requires it for a floating picture's position in percent
    /// (`wp14:pctPosHOffset`), which only the `mc:Fallback`'s plain offset can replace.
    var isUnderstood: Bool {
        switch self {
        case .w, .r, .wp, .a, .pic, .v, .o, .w10, .mc, .m, .wps, .wpg, .w14, .w15, .a14: return true
        default: return false
        }
    }
}

struct XAttr {
    let ns: XNS
    let name: String
    let value: String
}

/// A lightweight DOM node. Character data of an element is collected in `text` (only the
/// element's own text, not its descendants').
final class XNode {
    let ns: XNS
    let name: String
    var attrs: [XAttr]
    var children: [XNode] = []
    var text = ""
    /// For `mc:Choice`: every namespace listed in `Requires` is understood.
    var understood = false

    init(ns: XNS, name: String, attrs: [XAttr]) {
        self.ns = ns; self.name = name; self.attrs = attrs
    }

    @inline(__always) func `is`(_ ns: XNS, _ name: String) -> Bool { self.ns == ns && self.name == name }

    /// The element as WordprocessingML text with the `w:` prefix, for properties kept verbatim
    /// (`DocSection.extraXML`, `DocTable.positionXML`). Attributes are written as `w:` attributes
    /// (sorted, so the output is stable); children and attributes in other namespaces (such as
    /// relationship ids, which would point nowhere in the saved file) are dropped. nil when the
    /// element is not a `w:` element.
    func wordprocessingXML(depth: Int = 0) -> String? {
        guard ns == .w, depth < 16 else { return nil }
        var seen = Set<String>()
        var attributes = ""
        for a in attrs.sorted(by: { $0.name < $1.name }) where (a.ns == .w || a.ns == .none) && seen.insert(a.name).inserted {
            attributes += " w:\(a.name)=\"\(DocxWriter.esc(a.value))\""
        }
        var inner = ""
        for c in children { if let x = c.wordprocessingXML(depth: depth + 1) { inner += x } }
        return inner.isEmpty ? "<w:\(name)\(attributes)/>" : "<w:\(name)\(attributes)>\(inner)</w:\(name)>"
    }

    func attr(_ ns: XNS, _ name: String) -> String? {
        for a in attrs where a.name == name && a.ns == ns { return a.value }
        return nil
    }

    /// A `w:` attribute (or an unqualified one, which some non-conforming writers produce).
    @inline(__always) func w(_ name: String) -> String? { attr(.w, name) ?? attr(.none, name) }

    /// `w:val`.
    var val: String? { w("val") }

    func child(_ ns: XNS, _ name: String) -> XNode? {
        for c in children where c.name == name && c.ns == ns { return c }
        return nil
    }

    func children(_ ns: XNS, _ name: String) -> [XNode] {
        children.filter { $0.name == name && $0.ns == ns }
    }

    /// First descendant (depth-first, document order) matching, searched iteratively.
    func firstDescendant(_ ns: XNS, _ name: String, maxNodes: Int = 200_000) -> XNode? {
        var stack: [XNode] = children.reversed()
        var visited = 0
        while let n = stack.popLast() {
            if n.ns == ns && n.name == name { return n }
            visited += 1
            if visited > maxNodes { return nil }
            stack.append(contentsOf: n.children.reversed())
        }
        return nil
    }

    /// All descendants matching, in document order. Does not descend into matches, nor into
    /// subtrees for which `skip` returns true.
    func descendants(_ ns: XNS, _ name: String, maxNodes: Int = 200_000, skip: (XNode) -> Bool = { _ in false }) -> [XNode] {
        var out: [XNode] = []
        var stack: [XNode] = children.reversed()
        var visited = 0
        while let n = stack.popLast() {
            visited += 1
            if visited > maxNodes { break }
            if n.ns == ns && n.name == name { out.append(n); continue }
            if skip(n) { continue }
            stack.append(contentsOf: n.children.reversed())
        }
        return out
    }

    /// Concatenated text of this node and its descendants.
    var allText: String {
        var out = text
        var stack: [XNode] = children.reversed()
        var visited = 0
        while let n = stack.popLast() {
            visited += 1
            if visited > 500_000 { break }
            out += n.text
            stack.append(contentsOf: n.children.reversed())
        }
        return out
    }
}

/// Builds an `XNode` tree with Foundation's `XMLParser`.
///
/// * Elements are matched by namespace URI; attribute prefixes are resolved through the
///   namespace declarations in scope (with the conventional prefixes as a fallback).
/// * `mc:AlternateContent` is resolved while parsing: it is replaced by the content of the first
///   `mc:Choice` whose required namespaces are understood, else by `mc:Fallback`.
/// * A document type declaration is refused (packages must not have one): no entity is ever
///   defined, so none can expand to something huge or point outside the file.
/// * Elements nested deeper than `maxDepth` are skipped, so later recursive walks are bounded.
final class XMLDOMBuilder: NSObject, XMLParserDelegate {
    static let maxDepth = 160

    private var stack: [XNode] = []
    private(set) var root: XNode?
    private var prefixes: [String: [String]] = [:]
    private var skipDepth = 0
    private(set) var failed = false

    static func parse(_ data: Data) -> XNode? {
        let data = sanitized(data)
        guard !hasDocumentType(data) else { return nil }
        let builder = XMLDOMBuilder()
        // Streamed input: libxml2 refuses a single chunk larger than ~10 MB (big documents'
        // document.xml), but parses any size when the data arrives as a stream.
        let parser = XMLParser(stream: InputStream(data: data))
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        let ok = parser.parse()
        guard ok, !builder.failed, let root = builder.root else { return nil }
        return root
    }

    /// A document type declaration (`<!DOCTYPE …>`) before the root element. `data` is what the
    /// parser gets: UTF-8 (see `sanitized`).
    static func hasDocumentType(_ data: Data) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            let b = raw.bindMemory(to: UInt8.self), n = raw.count
            func find(_ s: StaticString, from start: Int) -> Int? {
                let count = s.utf8CodeUnitCount
                var k = start
                while k + count <= n {
                    if memcmp(b.baseAddress! + k, s.utf8Start, count) == 0 { return k + count }
                    k += 1
                }
                return nil
            }
            var i = 0
            while i < n {
                guard b[i] == 0x3C else { i += 1; continue }                    // '<'
                guard i + 1 < n else { return false }
                if b[i + 1] == 0x3F {                                           // "<?…?>"
                    guard let end = find("?>", from: i + 2) else { return false }
                    i = end
                } else if b[i + 1] == 0x21 {                                    // "<!--…-->", else a declaration
                    guard i + 3 < n, b[i + 2] == 0x2D, b[i + 3] == 0x2D else { return true }
                    guard let end = find("-->", from: i + 4) else { return false }
                    i = end
                } else {
                    return false                                                // the root element
                }
            }
            return false
        }
    }

    /// XML bytes that are safe to hand to `XMLParser`: always UTF-8 without a misleading encoding
    /// declaration. UTF-16 and declared Latin encodings are converted, invalid UTF-8 sequences are
    /// replaced. (FoundationXML on Linux traps when libxml2 passes it invalid UTF-8, which happens
    /// when a part lies about its encoding.)
    static func sanitized(_ data: Data) -> Data {
        let head = [UInt8](data.prefix(4))
        if head.count >= 2 && ((head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF)) {
            guard let s = String(data: data, encoding: .utf16) else { return Data() }
            return Data(withoutDeclaration(s).utf8)
        }
        if head.contains(0) {
            // UTF-16 without a byte order mark ("<" and a zero byte). No other XML has zero bytes
            // here that `XMLParser` should be left to guess about (UTF-32).
            let encoding: String.Encoding? = head.count == 4 && head[1] == 0 && head[2] != 0 ? .utf16LittleEndian
                : head.count == 4 && head[0] == 0 && head[1] != 0 ? .utf16BigEndian : nil
            guard let encoding, let s = String(data: data, encoding: encoding) else { return Data() }
            return Data(withoutDeclaration(s).utf8)
        }
        let declared = declaredEncoding(data)
        let isUTF8Declared = declared == nil || declared == "utf-8" || declared == "utf8"
        if isUTF8Declared && isValidUTF8(data) { return data }
        var text: String?
        switch declared {
        case "iso-8859-1"?, "latin1"?, "iso_8859-1"?: text = String(data: data, encoding: .isoLatin1)
        case "windows-1252"?, "cp1252"?: text = String(data: data, encoding: .windowsCP1252)
        case "us-ascii"?, "ascii"?: text = String(data: data, encoding: .ascii)
        default: break
        }
        let decoded = text ?? String(decoding: data, as: UTF8.self)
        return Data(withoutDeclaration(decoded).utf8)
    }

    /// The `encoding` of the XML declaration, lower-cased.
    private static func declaredEncoding(_ data: Data) -> String? {
        var bytes = [UInt8](data.prefix(256))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        guard bytes.starts(with: Array("<?xml".utf8)), let end = bytes.firstIndex(of: 0x3E) else { return nil }
        let decl = String(decoding: bytes[..<end], as: UTF8.self).lowercased()
        guard let r = decl.range(of: "encoding") else { return nil }
        var rest = decl[r.upperBound...].drop { $0 == " " || $0 == "=" }
        guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }
        rest = rest.dropFirst()
        return String(rest.prefix { $0 != quote })
    }

    private static func withoutDeclaration(_ s: String) -> String {
        var t = Substring(s)
        if t.first == "\u{FEFF}" { t = t.dropFirst() }
        if t.hasPrefix("<?xml"), let end = t.range(of: "?>") { t = t[end.upperBound...] }
        return String(t)
    }

    static func isValidUTF8(_ data: Data) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            let b = raw.bindMemory(to: UInt8.self)
            let n = b.count
            var i = 0
            while i < n {
                let c = b[i]
                if c < 0x80 { i += 1; continue }
                let len: Int
                let minValue: UInt32
                var value: UInt32
                switch c {
                case 0xC2...0xDF: len = 2; value = UInt32(c & 0x1F); minValue = 0x80
                case 0xE0...0xEF: len = 3; value = UInt32(c & 0x0F); minValue = 0x800
                case 0xF0...0xF4: len = 4; value = UInt32(c & 0x07); minValue = 0x10000
                default: return false
                }
                guard i + len <= n else { return false }
                for k in 1..<len {
                    let cc = b[i + k]
                    guard cc & 0xC0 == 0x80 else { return false }
                    value = value << 6 | UInt32(cc & 0x3F)
                }
                if value < minValue || value > 0x10FFFF || (0xD800...0xDFFF).contains(value) { return false }
                i += len
            }
            return true
        }
    }

    private func namespace(forPrefix prefix: String) -> XNS {
        if prefix == "xml" { return .xml }
        if let uri = prefixes[prefix]?.last { return XNS(uri: uri) }
        return XNS.wellKnownPrefixes[prefix] ?? .other
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        prefixes[prefix, default: []].append(namespaceURI)
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        if var list = prefixes[prefix], !list.isEmpty {
            list.removeLast()
            prefixes[prefix] = list
        }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if skipDepth > 0 || stack.count >= Self.maxDepth {
            skipDepth += 1
            return
        }
        // Element namespace and local name.
        var local = elementName
        var ns: XNS
        if let uri = namespaceURI, !uri.isEmpty {
            ns = XNS(uri: uri)
            if let colon = local.lastIndex(of: ":") { local = String(local[local.index(after: colon)...]) }
        } else if let colon = (qName ?? elementName).firstIndex(of: ":") {
            let q = qName ?? elementName
            ns = namespace(forPrefix: String(q[..<colon]))
            local = String(q[q.index(after: colon)...])
        } else {
            ns = prefixes[""]?.last.map { XNS(uri: $0) } ?? .none
        }

        var attrs: [XAttr] = []
        if !attributeDict.isEmpty {
            attrs.reserveCapacity(attributeDict.count)
            for (key, value) in attributeDict {
                if let colon = key.firstIndex(of: ":") {
                    let prefix = String(key[..<colon])
                    if prefix == "xmlns" { continue }
                    attrs.append(XAttr(ns: namespace(forPrefix: prefix), name: String(key[key.index(after: colon)...]), value: value))
                } else {
                    if key == "xmlns" { continue }
                    attrs.append(XAttr(ns: .none, name: key, value: value))
                }
            }
        }
        let node = XNode(ns: ns, name: local, attrs: attrs)
        if ns == .mc && local == "Choice" {
            let requires = node.attr(.none, "Requires") ?? ""
            let list = requires.split(separator: " ")
            node.understood = !list.isEmpty && list.allSatisfy { namespace(forPrefix: String($0)).isUnderstood }
        }
        if let parent = stack.last {
            parent.children.append(node)
        } else if root == nil {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if skipDepth > 0 { skipDepth -= 1; return }
        guard let node = stack.popLast() else { return }
        if node.ns == .mc && node.name == "AlternateContent", let parent = stack.last {
            // Replace the AlternateContent element with the chosen branch's content.
            if parent.children.last === node { parent.children.removeLast() }
            let chosen = node.children.first { $0.is(.mc, "Choice") && $0.understood }
                ?? node.children.first { $0.is(.mc, "Fallback") }
            if let chosen { parent.children.append(contentsOf: chosen.children) }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if skipDepth == 0, let node = stack.last { node.text += string }
    }

    func parser(_ parser: XMLParser, foundIgnorableWhitespace whitespaceString: String) {
        if skipDepth == 0, let node = stack.last { node.text += whitespaceString }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if skipDepth == 0, let node = stack.last { node.text += String(decoding: CDATABlock, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        failed = true
    }
}

// MARK: - Value parsing helpers

enum XVal {
    /// OOXML on/off value (`w:b`, `w:b w:val="0"`, "true", "on" …). A missing value means on.
    static func bool(_ node: XNode?) -> Bool? {
        guard let node else { return nil }
        guard let v = node.val else { return true }
        return onOff(v)
    }

    static func onOff(_ v: String) -> Bool {
        switch v.lowercased() {
        case "0", "false", "off", "none": return false
        default: return true
        }
    }

    /// An integer within Word's `ST_DecimalNumber` range (32-bit), so later arithmetic on it
    /// (list counters, page numbers) cannot overflow.
    static func int(_ s: String?) -> Int? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if let i = Int(s) { return max(Int(Int32.min), min(Int(Int32.max), i)) }
        if let d = Double(s), d.isFinite, abs(d) < 1e9 { return Int(d.rounded()) }
        return nil
    }

    static func double(_ s: String?) -> Double? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty,
              let d = Double(s), d.isFinite else { return nil }
        return d
    }

    /// A length in points. Plain numbers are in `1/divisor` points (twips: 20, half-points: 2,
    /// eighths: 8, EMU: 12700); universal measures ("1in", "2.5cm", "12pt") are converted.
    static func points(_ s: String?, divisor: Double) -> Double? {
        guard var s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let units: [(String, Double)] = [("mm", 72.0 / 25.4), ("cm", 72.0 / 2.54), ("in", 72), ("pt", 1),
                                         ("pc", 12), ("pi", 12)]
        for (suffix, factor) in units where s.hasSuffix(suffix) {
            s.removeLast(suffix.count)
            guard let d = Double(s), d.isFinite else { return nil }
            return clamp(d * factor)
        }
        guard let d = Double(s), d.isFinite else { return nil }
        return clamp(d / divisor)
    }

    static func twips(_ s: String?) -> Double? { points(s, divisor: 20) }

    private static func clamp(_ v: Double) -> Double { max(-100_000, min(100_000, v)) }

    /// "RRGGBB" for a color value; nil for "auto", empty or invalid values.
    static func hex(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), s.count == 6,
              s.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return s.uppercased()
    }
}
