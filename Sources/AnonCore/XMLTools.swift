import Foundation

enum XML {
    static func load(_ url: URL) throws -> XMLDocument {
        try XMLDocument(contentsOf: url, options: [.nodePreserveWhitespace, .nodeLoadExternalEntitiesNever])
    }

    static func data(_ doc: XMLDocument) -> Data {
        doc.xmlData(options: [.nodeCompactEmptyElement])
    }

    static func children(_ e: XMLElement) -> [XMLElement] {
        (e.children ?? []).compactMap { $0 as? XMLElement }
    }

    static func children(_ e: XMLElement, _ local: String) -> [XMLElement] {
        children(e).filter { $0.localName == local }
    }

    static func child(_ e: XMLElement, _ local: String) -> XMLElement? {
        (e.children ?? []).lazy.compactMap { $0 as? XMLElement }.first { $0.localName == local }
    }

    static func descendants(_ e: XMLElement, _ local: String) -> [XMLElement] {
        var out: [XMLElement] = []
        for c in children(e) {
            if c.localName == local { out.append(c) }
            out += descendants(c, local)
        }
        return out
    }

    static func attr(_ e: XMLElement, _ name: String) -> String? {
        e.attribute(forName: name)?.stringValue
    }

    static func attribute(_ name: String, _ value: String) -> XMLNode {
        // swiftlint:disable:next force_cast
        XMLNode.attribute(withName: name, stringValue: value) as! XMLNode
    }

    static func setAttr(_ e: XMLElement, _ name: String, _ value: String) {
        e.removeAttribute(forName: name)
        e.addAttribute(attribute(name, value))
    }

    /// Identificador de relación (r:id), sea cual sea el prefijo.
    static func relID(_ e: XMLElement) -> String? {
        e.attributes?.first { $0.localName == "id" && ($0.name ?? "").contains(":") }?.stringValue
    }

    static func prefix(of e: XMLElement) -> String {
        guard let n = e.name, let i = n.firstIndex(of: ":") else { return "" }
        return String(n[...i])
    }

    /// Texto de un <si> o <is>: une todos los <t>, ignorando la guía fonética (<rPh>).
    static func richText(_ e: XMLElement) -> String {
        var s = ""
        for c in children(e) {
            switch c.localName {
            case "t": s += c.stringValue ?? ""
            case "rPh", "phoneticPr": continue
            default: s += richText(c)
            }
        }
        return s
    }

    /// Todo lo que se puede leer en un XML: el texto (por párrafos) y los atributos.
    static func everything(_ root: XMLElement) -> [String] {
        var out: [String] = []
        func walk(_ e: XMLElement) {
            for a in e.attributes ?? [] { if let v = a.stringValue, v.count > 2 { out.append(v) } }
            let kids = children(e)
            if kids.isEmpty {
                if let v = e.stringValue, !v.isEmpty { out.append(v) }
            } else {
                if ["p", "si", "is", "text", "comment"].contains(e.localName ?? "") { out.append(e.stringValue ?? "") }
                kids.forEach(walk)
            }
        }
        walk(root)
        return out
    }
}

enum Shell {
    static func run(_ exe: String, _ args: [String], cwd: URL? = nil) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        p.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        p.standardError = err
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw AnonError.toolFailed(String(decoding: errData, as: UTF8.self))
        }
    }

    static func unzip(_ src: URL, to dst: URL) throws {
        try run("/usr/bin/ditto", ["-x", "-k", src.path, dst.path])
    }

    /// Comprime la carpeta como documento de Office, con [Content_Types].xml en primer lugar.
    static func zipDirectory(_ dir: URL, to out: URL) throws {
        var files = OOXML.files(in: dir).filter { !$0.hasSuffix(".DS_Store") }
        files.sort { a, b in
            if a == "[Content_Types].xml" { return true }
            if b == "[Content_Types].xml" { return false }
            return a < b
        }
        try run("/usr/bin/zip", ["-q", "-X", "-D", "-nw", out.path, "--"] + files, cwd: dir)
    }

    /// Carpeta temporal privada para descomprimir.
    static func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("anon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }

    /// Quita los atributos extendidos (origen de la descarga, comentarios de Finder…).
    static func stripExtendedAttributes(_ url: URL) {
        let size = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return }
        var buf = [CChar](repeating: 0, count: size)
        guard listxattr(url.path, &buf, size, XATTR_NOFOLLOW) > 0 else { return }
        for name in buf.split(separator: 0) {
            var n = Array(name)
            n.append(0)
            removexattr(url.path, n, XATTR_NOFOLLOW)
        }
    }
}
