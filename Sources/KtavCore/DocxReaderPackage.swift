import Foundation

/// An Open Packaging Conventions view of a .docx ZIP archive: parts, relationships and
/// path resolution.
struct DocxPackage {
    struct Relationship {
        var id: String
        /// Full relationship type URI.
        var type: String
        /// Resolved part path inside the package (internal) or the raw target (external).
        var target: String
        var isExternal: Bool

        /// The last path component of the type, e.g. "officeDocument", "image", "header".
        var kind: String {
            type.split(separator: "/").last.map(String.init) ?? type
        }
    }

    let zip: ZipReader
    private let lowercasedNames: [String: String]

    init?(data: Data) {
        guard let zip = ZipReader(data: data) else { return nil }
        self.init(zip: zip)
    }

    init(zip: ZipReader) {
        self.zip = zip
        var lower: [String: String] = [:]
        // Case-insensitive, and tolerant of archivers that store "word\document.xml".
        for name in zip.names.sorted() {
            let key = name.replacingOccurrences(of: "\\", with: "/").lowercased()
            if lower[key] == nil { lower[key] = name }   // names that differ only by case: always the same one
        }
        lowercasedNames = lower
    }

    /// The entry name for a part path (part names are case-insensitive in OPC).
    func entryName(_ path: String) -> String? {
        var p = path
        while p.hasPrefix("/") { p.removeFirst() }
        if zip.contains(p) { return p }
        if let n = lowercasedNames[p.lowercased()] { return n }
        if let decoded = p.removingPercentEncoding, decoded != p {
            if zip.contains(decoded) { return decoded }
            if let n = lowercasedNames[decoded.lowercased()] { return n }
        }
        return nil
    }

    func data(_ path: String) -> Data? {
        guard let name = entryName(path) else { return nil }
        return zip.contents(of: name)
    }

    func contains(_ path: String) -> Bool { entryName(path) != nil }

    /// Parses an XML part; nil when it is missing or malformed.
    func xml(_ path: String) -> XNode? {
        guard let d = data(path) else { return nil }
        return XMLDOMBuilder.parse(d)
    }

    /// The relationships of a part ("" = the package itself), keyed by id.
    func relationships(of partPath: String) -> [String: Relationship] {
        let relsPath: String
        let dir = Self.directory(of: partPath)
        if partPath.isEmpty {
            relsPath = "_rels/.rels"
        } else {
            let file = partPath.split(separator: "/").last.map(String.init) ?? partPath
            relsPath = (dir.isEmpty ? "" : dir + "/") + "_rels/" + file + ".rels"
        }
        guard let root = xml(relsPath) else { return [:] }
        var out: [String: Relationship] = [:]
        for rel in root.children where rel.name == "Relationship" {
            guard let id = rel.attr(.none, "Id"), let type = rel.attr(.none, "Type"),
                  let target = rel.attr(.none, "Target") else { continue }
            let external = rel.attr(.none, "TargetMode")?.lowercased() == "external"
            let resolved = external ? target : Self.resolve(target, baseDirectory: dir)
            if out[id] == nil {
                out[id] = Relationship(id: id, type: type, target: resolved, isExternal: external)
            }
        }
        return out
    }

    /// The first internal relationship of a kind ("styles", "numbering", …).
    static func first(_ rels: [String: Relationship], kind: String) -> Relationship? {
        rels.values.filter { !$0.isExternal && $0.kind == kind }.sorted { $0.id < $1.id }.first
    }

    static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// Resolves a relationship target against the source part's directory.
    static func resolve(_ target: String, baseDirectory: String) -> String {
        var t = target.replacingOccurrences(of: "\\", with: "/")
        if let hash = t.firstIndex(of: "#") { t = String(t[..<hash]) }
        var components: [Substring]
        if t.hasPrefix("/") {
            components = []
        } else {
            components = baseDirectory.split(separator: "/")
        }
        for part in t.split(separator: "/") {
            switch part {
            case ".", "": continue
            case "..": if !components.isEmpty { components.removeLast() }
            default: components.append(part)
            }
        }
        return components.joined(separator: "/")
    }
}
