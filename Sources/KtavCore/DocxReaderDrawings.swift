import Foundation

/// Drawings (DrawingML and VML pictures, text boxes) and equations.
extension DocxReadSession {

    // MARK: Drawings and images

    func readDrawing(_ d: XNode, _ f: RunFormats, _ pb: ParagraphBuilder, link: LinkContext) {
        for container in d.children where container.ns == .wp && (container.name == "inline" || container.name == "anchor") {
            let extent = container.child(.wp, "extent")
            let width = XVal.points(extent?.attr(.none, "cx"), divisor: 12700) ?? 0
            let height = XVal.points(extent?.attr(.none, "cy"), divisor: 12700) ?? 0
            let docPr = container.child(.wp, "docPr")
            let alt = (docPr?.attr(.none, "descr")).flatMap { $0.isEmpty ? nil : $0 }
                ?? (docPr?.attr(.none, "title")).flatMap { $0.isEmpty ? nil : $0 }
            guard let data = container.child(.a, "graphic")?.child(.a, "graphicData") else { continue }

            // Pictures (also inside groups), but not those inside text boxes: the text box's own
            // paragraphs bring them.
            let pictures = data.descendants(.pic, "pic") { $0.is(.wps, "txbx") || $0.is(.w, "txbxContent") }
            // A single floating picture keeps its anchor (position and wrapping).
            let anchor = container.name == "anchor" && pictures.count <= 1 ? Self.anchorSnapshot(container) : nil
            if !pictures.isEmpty {
                for pic in pictures {
                    guard let blip = pic.firstDescendant(.a, "blip"), let rid = blip.attr(.r, "embed") else { continue }
                    var w = width, h = height
                    if pictures.count > 1 || width <= 0 || height <= 0,
                       let ext = pic.child(.pic, "spPr")?.child(.a, "xfrm")?.child(.a, "ext") {
                        w = XVal.points(ext.attr(.none, "cx"), divisor: 12700) ?? w
                        h = XVal.points(ext.attr(.none, "cy"), divisor: 12700) ?? h
                    }
                    if var img = image(rid, part: pb.story.part, width: w, height: h, alt: alt) {
                        img.crop = Self.crop(pic.child(.pic, "blipFill")?.child(.a, "srcRect"))
                        Self.applyTransform(pic.child(.pic, "spPr")?.child(.a, "xfrm"), to: &img)
                        img.anchor = anchor
                        emitRun(f.base.withContent(.image(img)), pb, link: link)
                    }
                }
            } else if data.firstDescendant(.wps, "txbx") == nil, let blip = data.firstDescendant(.a, "blip"),
                      let rid = blip.attr(.r, "embed"),
                      var img = image(rid, part: pb.story.part, width: width, height: height, alt: alt) {
                // A shape filled with a picture.
                img.crop = Self.crop(data.firstDescendant(.a, "blipFill")?.child(.a, "srcRect"))
                Self.applyTransform(data.firstDescendant(.wps, "spPr")?.child(.a, "xfrm"), to: &img)
                img.anchor = anchor
                emitRun(f.base.withContent(.image(img)), pb, link: link)
            }

            // Text boxes.
            for box in data.descendants(.wps, "txbx") {
                if let content = box.child(.w, "txbxContent") { readTextBox(content, pb) }
            }
        }
    }

    /// Rotation (`rot`, 60000ths of a degree, clockwise) and mirroring of a picture's `a:xfrm`.
    static func applyTransform(_ xfrm: XNode?, to img: inout DocImage) {
        guard let xfrm else { return }
        if let rot = XVal.double(xfrm.attr(.none, "rot")), rot.isFinite {
            var degrees = (rot / 60_000).truncatingRemainder(dividingBy: 360)
            if degrees < 0 { degrees += 360 }
            img.rotation = degrees
        }
        img.flipHorizontal = xfrm.attr(.none, "flipH").map(XVal.onOff) ?? false
        img.flipVertical = xfrm.attr(.none, "flipV").map(XVal.onOff) ?? false
    }

    /// `a:srcRect` (thousandths of a percent) → fractions; nil when nothing is cropped or the
    /// rectangle is degenerate.
    static func crop(_ rect: XNode?) -> DocImageCrop? {
        guard let rect else { return nil }
        func v(_ name: String) -> Double {
            guard let d = XVal.double(rect.attr(.none, name)) else { return 0 }
            return max(-1, min(0.999, d / 100_000))
        }
        let c = DocImageCrop(left: v("l"), top: v("t"), right: v("r"), bottom: v("b"))
        guard c != DocImageCrop(), c.left + c.right < 0.999, c.top + c.bottom < 0.999 else { return nil }
        return c
    }

    /// Children of `wp:anchor` between `wp:extent` and `wp:docPr` (effect extent and wrapping).
    static let anchorWrap: Set<String> = ["effectExtent", "wrapNone", "wrapSquare", "wrapTight", "wrapThrough", "wrapTopAndBottom"]
    /// Marks in `DocImageAnchor.xml` where the writer inserts the extent and the picture.
    static let anchorExtentMark = "<!--extent-->"
    static let anchorGraphicMark = "<!--graphic-->"

    /// A snapshot of a floating picture's anchor: the `wp:anchor` start tag, its positioning
    /// children, `<!--extent-->`, its wrapping children, `<!--graphic-->` and the end tag. Only
    /// `wp:`/`a:` content is kept; nil when the positioning cannot be kept (e.g. Word 2010
    /// percentage offsets without a fallback).
    static func anchorSnapshot(_ anchor: XNode) -> DocImageAnchor? {
        // Schema order: simplePos, positionH, positionV, (extent), effectExtent, one wrap element.
        var head = ""
        for name in ["simplePos", "positionH", "positionV"] {
            guard let c = anchor.children.first(where: { $0.is(.wp, name) }), let x = serialize(c, depth: 0) else { return nil }
            if name != "simplePos" && !c.children.contains(where: { $0.ns == .wp }) { return nil }
            head += x
        }
        var wrap = anchor.children.first(where: { $0.is(.wp, "effectExtent") }).flatMap { serialize($0, depth: 0) } ?? ""
        guard let w = anchor.children.first(where: { $0.ns == .wp && anchorWrap.contains($0.name) && $0.name != "effectExtent" }),
              let x = serialize(w, depth: 0) else { return nil }
        wrap += x
        let attrs = attributes(anchor)
        return DocImageAnchor(xml: "<wp:anchor\(attrs)>" + head + anchorExtentMark + wrap + anchorGraphicMark + "</wp:anchor>")
    }

    /// Unprefixed attributes, sorted by name (stable output).
    private static func attributes(_ n: XNode) -> String {
        n.attrs.filter { $0.ns == .none }.sorted { $0.name < $1.name }
            .map { " \($0.name)=\"\(DocxWriter.esc($0.value))\"" }.joined()
    }

    /// Serializes a `wp:`/`a:` element (other namespaces are dropped).
    private static func serialize(_ n: XNode, depth: Int) -> String? {
        guard depth < 16 else { return nil }
        let prefix: String
        switch n.ns {
        case .wp: prefix = "wp"
        case .a: prefix = "a"
        default: return nil
        }
        let name = "\(prefix):\(n.name)"
        var inner = ""
        for c in n.children { if let x = serialize(c, depth: depth + 1) { inner += x } }
        if n.children.isEmpty {
            inner = DocxWriter.esc(n.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let attrs = attributes(n)
        return inner.isEmpty ? "<\(name)\(attrs)/>" : "<\(name)\(attrs)>\(inner)</\(name)>"
    }

    func readTextBox(_ content: XNode, _ pb: ParagraphBuilder) {
        guard pb.depth + 1 < Self.maxDepth else { return }
        let story = Story(part: pb.story.part, allowNotes: pb.story.allowNotes)
        var none: [SectionMark]?
        readBlocks(content, story: story, table: nil, depth: pb.depth + 1, into: &pb.extraBlocks, sections: &none)
        flushBookmarks(into: &pb.extraBlocks)
    }

    func readVML(_ node: XNode, _ f: RunFormats, _ pb: ParagraphBuilder, link: LinkContext) {
        var stack: [XNode] = node.children.reversed()
        var visited = 0
        while let n = stack.popLast() {
            visited += 1
            if visited > 20_000 { break }
            guard n.ns == .v else {
                if n.is(.w, "txbxContent") { readTextBox(n, pb) }
                else if !n.is(.w, "p") && !n.is(.w, "tbl") { stack.append(contentsOf: n.children.reversed()) }
                continue
            }
            if n.name == "shapetype" { continue }
            if let data = n.child(.v, "imagedata"),
               let rid = data.attr(.r, "id") ?? data.attr(.o, "relid") ?? data.attr(.r, "pict") {
                let style = Self.cssStyle(n.attr(.none, "style") ?? "")
                let alt = n.attr(.none, "alt").flatMap { $0.isEmpty ? nil : $0 } ?? data.attr(.o, "title").flatMap { $0.isEmpty ? nil : $0 }
                if let img = image(rid, part: pb.story.part, width: style.width, height: style.height, alt: alt) {
                    emitRun(f.base.withContent(.image(img)), pb, link: link)
                }
            }
            if n.name == "imagedata" { continue }
            stack.append(contentsOf: n.children.reversed())
        }
    }

    /// Width and height (points) from a VML style attribute.
    static func cssStyle(_ style: String) -> (width: Double, height: Double) {
        var w = 0.0, h = 0.0
        for decl in style.split(separator: ";") {
            let parts = decl.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            guard key == "width" || key == "height" else { continue }
            let v = cssLength(parts[1].trimmingCharacters(in: .whitespaces))
            if key == "width" { w = v } else { h = v }
        }
        return (w, h)
    }

    static func cssLength(_ s: String) -> Double {
        let units: [(String, Double)] = [("pt", 1), ("in", 72), ("cm", 72 / 2.54), ("mm", 72 / 25.4), ("px", 0.75), ("pc", 12)]
        for (u, factor) in units where s.hasSuffix(u) {
            return max(0, min(100_000, (Double(s.dropLast(u.count)) ?? 0) * factor))
        }
        return max(0, min(100_000, (Double(s) ?? 0) * 0.75))
    }

    func image(_ rid: String, part: Part, width: Double, height: Double, alt: String?) -> DocImage? {
        guard let rel = part.rels[rid], !rel.isExternal else { return nil }
        let data: Data
        if let cached = imageCache[rel.target] {
            data = cached
        } else {
            guard let d = package.data(rel.target), !d.isEmpty else { return nil }
            imageCache[rel.target] = d
            data = d
        }
        let ext = Self.imageExtension(path: rel.target, data: data)
        var w = width, h = height
        if w <= 0 || h <= 0, let size = Self.pixelSize(data) {
            w = Double(size.width) * 0.75
            h = Double(size.height) * 0.75
        }
        if w <= 0 { w = 72 }
        if h <= 0 { h = 72 }
        var img = DocImage(data: data, fileExtension: ext, widthPoints: w, heightPoints: h)
        img.altText = alt
        return img
    }

    static func imageExtension(path: String, data: Data) -> String {
        let bytes = [UInt8](data.prefix(48))
        func starts(_ sig: [UInt8]) -> Bool { bytes.count >= sig.count && Array(bytes.prefix(sig.count)) == sig }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if starts([0xFF, 0xD8, 0xFF]) { return "jpeg" }
        if starts([0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if starts([0x42, 0x4D]) { return "bmp" }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return "tiff" }
        if bytes.count >= 44, bytes[40] == 0x20, bytes[41] == 0x45, bytes[42] == 0x4D, bytes[43] == 0x46 { return "emf" }
        if starts([0xD7, 0xCD, 0xC6, 0x9A]) || starts([0x01, 0x00, 0x09, 0x00]) || starts([0x02, 0x00, 0x09, 0x00]) { return "wmf" }
        let ext = (path.split(separator: ".").last.map(String.init) ?? "").lowercased()
        switch ext {
        case "jpg", "jpe", "jpeg", "jfif": return "jpeg"
        case "tif", "tiff": return "tiff"
        case "": return "png"
        default: return ext
        }
    }

    /// Pixel size of PNG and GIF images.
    static func pixelSize(_ data: Data) -> (width: Int, height: Int)? {
        let b = [UInt8](data.prefix(32))
        if b.count >= 24, b[0] == 0x89, b[1] == 0x50 {
            let w = Int(b[16]) << 24 | Int(b[17]) << 16 | Int(b[18]) << 8 | Int(b[19])
            let h = Int(b[20]) << 24 | Int(b[21]) << 16 | Int(b[22]) << 8 | Int(b[23])
            if w > 0, h > 0, w < 100_000, h < 100_000 { return (w, h) }
        }
        if b.count >= 10, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 {
            let w = Int(b[6]) | Int(b[7]) << 8, h = Int(b[8]) | Int(b[9]) << 8
            if w > 0, h > 0 { return (w, h) }
        }
        return nil
    }

    // MARK: Equations

    func readMath(_ node: XNode, _ pb: ParagraphBuilder, link: LinkContext) {
        let text = Self.mathText(node, depth: 0)
        guard !text.isEmpty else { return }
        var rPr = pb.baseRPr
        rPr.ascii = .name("Cambria Math")
        rPr.hAnsi = .name("Cambria Math")
        rPr.cs = .name("Cambria Math")
        rPr.rtl = false
        emitText(text, formats(rPr), pb, link: link)
    }

    /// Linear text of an Office Math element ("a/b", "x^2", "√x" …).
    static func mathText(_ n: XNode, depth: Int) -> String {
        guard depth < 40 else { return "" }
        func sub(_ name: String) -> String {
            n.child(.m, name).map { mathText($0, depth: depth + 1) } ?? ""
        }
        func wrap(_ s: String) -> String { s.count > 1 ? "(" + s + ")" : s }
        func joined() -> String {
            n.children.map { c -> String in
                if c.ns == .m { return mathText(c, depth: depth + 1) }
                return ""
            }.joined()
        }
        guard n.ns == .m else { return "" }
        switch n.name {
        case "t": return n.text
        case "f": return wrap(sub("num")) + "/" + wrap(sub("den"))
        case "sSup": return sub("e") + "^" + wrap(sub("sup"))
        case "sSub": return sub("e") + "_" + wrap(sub("sub"))
        case "sSubSup": return sub("e") + "_" + wrap(sub("sub")) + "^" + wrap(sub("sup"))
        case "sPre": return "_" + wrap(sub("sub")) + "^" + wrap(sub("sup")) + sub("e")
        case "rad":
            let deg = sub("deg")
            return (deg.isEmpty ? "" : "^" + wrap(deg)) + "√" + wrap(sub("e"))
        case "d":
            let pr = n.child(.m, "dPr")
            let beg = pr?.child(.m, "begChr")?.attr(.m, "val") ?? "("
            let end = pr?.child(.m, "endChr")?.attr(.m, "val") ?? ")"
            let sep = pr?.child(.m, "sepChr")?.attr(.m, "val") ?? "|"
            return beg + n.children(.m, "e").map { mathText($0, depth: depth + 1) }.joined(separator: sep) + end
        case "nary":
            let chr = n.child(.m, "naryPr")?.child(.m, "chr")?.attr(.m, "val") ?? "∫"
            let s = sub("sub"), p = sub("sup")
            return chr + (s.isEmpty ? "" : "_" + wrap(s)) + (p.isEmpty ? "" : "^" + wrap(p)) + sub("e")
        case "oMathPara":
            return n.children(.m, "oMath").map { mathText($0, depth: depth + 1) }.joined(separator: " ")
        default:
            if n.name.hasSuffix("Pr") { return "" }
            return joined()
        }
    }
}
