import Foundation

/// Reescribe fórmulas: nombres de hojas, columnas de tabla y textos entre comillas.
struct FormulaRewriter {
    var sheets: [String: String] = [:]
    var columns: [String: String] = [:]
    /// Para textos entre comillas dentro de la fórmula.
    let literal: (String) -> String
    /// Para referencias a otros libros u hojas desconocidas.
    let reference: (String) -> String

    init(sheets: [String: String] = [:], redactor: Redactor) {
        self.sheets = sheets
        literal = { redactor.replace(in: $0).0 }
        // Unos corchetes de más romperían la fórmula.
        reference = { redactor.quiet($0, brackets: false).text }
    }

    /// En una referencia a una columna de tabla, estos signos van con un apóstrofo delante.
    private static func escaped(_ column: String) -> String {
        column.map { "[]#'".contains($0) ? "'\($0)" : String($0) }.joined()
    }

    init(sheets: [String: String], revealing r: CodeReplacer) {
        self.sheets = sheets
        literal = { r.replace(in: $0).0 }
        reference = { $0 }
    }

    func rewrite(_ f: String) -> String {
        guard !f.isEmpty else { return f }
        let c = Array(f)
        var out = ""
        var i = 0
        func quoted(_ q: Character) -> String {
            var s = ""
            i += 1
            while i < c.count {
                if c[i] == q {
                    if i + 1 < c.count, c[i + 1] == q { s.append(q); i += 2; continue }
                    break
                }
                s.append(c[i])
                i += 1
            }
            i += 1
            return s
        }
        while i < c.count {
            let ch = c[i]
            if ch == "\"" {
                let s = literal(quoted("\""))
                out += "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            } else if ch == "'" {
                let s = quoted("'")
                out += "'" + sheetRef(s).replacingOccurrences(of: "'", with: "''") + "'"
            } else if ch == "[" {
                var s = ""
                i += 1
                while i < c.count, c[i] != "]", c[i] != "[" { s.append(c[i]); i += 1 }
                out += "[" + (columns[s.trimmingCharacters(in: .whitespaces)].map(Self.escaped) ?? s)
            } else if ch.isLetter || ch == "_" || ch == "\\" {
                var s = ""
                while i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "_" || c[i] == "." || c[i] == "\\" { s.append(c[i]); i += 1 }
                if i < c.count, c[i] == "!", let n = sheets[s], n != s {
                    out += "'" + n.replacingOccurrences(of: "'", with: "''") + "'"
                } else {
                    out += s
                }
            } else {
                out.append(ch)
                i += 1
            }
        }
        return out
    }

    /// «Hoja», «Hoja1:Hoja3» o «[Libro.xlsx]Hoja».
    private func sheetRef(_ s: String) -> String {
        if let n = sheets[s] { return n }
        let parts = s.components(separatedBy: ":")
        if parts.count == 2, sheets[parts[0]] != nil || sheets[parts[1]] != nil {
            return (sheets[parts[0]] ?? parts[0]) + ":" + (sheets[parts[1]] ?? parts[1])
        }
        return reference(s)
    }
}

/// Limpieza común de los documentos de Office (Excel, Word y PowerPoint): todo lo que no es el
/// contenido principal pero puede llevar nombres o datos personales.
enum OOXML {
    static let author = "Autor"

    /// Partes técnicas donde un nombre propio sería una coincidencia («Georgia» es también una letra).
    private static let technical = ["styles.xml", "stylesWithEffects.xml", "fontTable.xml", "webSettings.xml", "numbering.xml",
                                    "presProps.xml", "viewProps.xml", "tableStyles.xml", "metadata.xml"]

    /// Atributos que pueden llevar texto escrito por una persona.
    private static let textAttributes: Set<String> = ["display", "tooltip", "title", "descr", "prompt", "promptTitle", "error",
                                                      "errorTitle", "comment", "caption", "altText", "description", "subject",
                                                      "keywords", "category"]
    private static let authorAttributes: Set<String> = ["author", "displayName", "initials", "userId", "providerId", "userName"]
    private static let formulaElements: Set<String> = ["f", "formula", "formula1", "formula2", "definedName",
                                                       "calculatedColumnFormula", "totalsRowFormula"]
    private static let headerElements: Set<String> = ["oddHeader", "oddFooter", "evenHeader", "evenFooter", "firstHeader", "firstFooter"]
    /// Códigos de los encabezados de Excel («&L», «&12», «&"Arial,Negrita"»): van pegados al texto.
    private static let headerCode = try! NSRegularExpression(pattern: "&(?:\"[^\"]*\"|K[0-9A-Fa-f]{2}[0-9A-Fa-f+-][0-9A-Fa-f]{3}|[0-9]+|.)")

    private static func redactHeader(_ text: String, _ redactor: Redactor) -> (String, Int) {
        let ns = text as NSString
        var out = "", pos = 0, total = 0
        func plain(_ r: NSRange) {
            let (s, n) = redactor.replace(in: ns.substring(with: r))
            out += s
            total += n
        }
        for m in headerCode.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            plain(NSRange(location: pos, length: m.range.location - pos))
            out += ns.substring(with: m.range)
            pos = m.range.location + m.range.length
        }
        plain(NSRange(location: pos, length: ns.length - pos))
        return (out, total)
    }

    private static let runContainers: Set<String> = ["p", "si", "is", "text"]

    static func files(in dir: URL) -> [String] {
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let base = dir.standardizedFileURL.path
        var out: [String] = []
        for case let u as URL in en {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let p = u.standardizedFileURL.path
            if p.hasPrefix(base + "/") { out.append(String(p.dropFirst(base.count + 1))) }
        }
        return out.sorted()
    }

    static func isTechnical(_ rel: String) -> Bool {
        let name = (rel as NSString).lastPathComponent
        return technical.contains(name) || rel.contains("/theme/") || rel == "[Content_Types].xml" || rel.hasPrefix("customUI/")
    }

    struct Result {
        var replacements = 0
        var warnings: [String] = []
    }

    /// Limpia propiedades, miniaturas y enlaces externos.
    /// Con `preview` solo se busca: no se vuelven a escribir las imágenes.
    static func sanitizePackage(_ dir: URL, redactor: Redactor, hidePII: Bool, sheets: [String: String] = [:], preview: Bool = false) throws -> Result {
        var res = Result()
        let fm = FileManager.default

        // Miniatura: es una foto de la primera página, con los nombres a la vista.
        let rootRels = dir.appendingPathComponent("_rels/.rels")
        if let doc = try? XML.load(rootRels), let r = doc.rootElement() {
            var changed = false
            for rel in XML.children(r, "Relationship") where (XML.attr(rel, "Type") ?? "").hasSuffix("/thumbnail") {
                var t = XML.attr(rel, "Target") ?? ""
                while t.hasPrefix("/") { t.removeFirst() }
                if !t.isEmpty, !t.contains("..") { try? fm.removeItem(at: dir.appendingPathComponent(t)) }
                rel.detach()
                changed = true
            }
            if changed { try XML.data(doc).write(to: rootRels) }
        }

        for rel in files(in: dir) {
            let url = dir.appendingPathComponent(rel)
            if rel.hasPrefix("docProps/"), rel.hasSuffix(".xml") {
                guard let doc = try? XML.load(url), let root = doc.rootElement() else { continue }
                for e in ["creator", "lastModifiedBy", "Manager", "Company"].flatMap({ XML.descendants(root, $0) }) {
                    e.stringValue = ""
                }
                for e in leaves(root) {
                    guard let v = e.stringValue, !v.isEmpty else { continue }
                    if let mapped = sheets[v], mapped != v { e.stringValue = mapped; res.replacements += 1; continue }
                    if rel.hasSuffix("app.xml"), e.localName != "lpstr" { continue }
                    let (s, n) = redactor.at(tr("propiedades del archivo")).replace(in: v)
                    if n > 0 { e.stringValue = s; res.replacements += n }
                }
                try XML.data(doc).write(to: url)
            } else if rel.hasSuffix(".rels") {
                guard let doc = try? XML.load(url), let root = doc.rootElement() else { continue }
                var changed = false
                for r in XML.children(root, "Relationship")
                where XML.attr(r, "TargetMode") == "External" && (XML.attr(r, "Type") ?? "").hasSuffix("/hyperlink") {
                    let target = XML.attr(r, "Target") ?? ""
                    let decoded = target.removingPercentEncoding ?? target
                    let personal = decoded.lowercased().hasPrefix("mailto:") || decoded.lowercased().hasPrefix("tel:")
                    if (hidePII && personal) || !redactor.at(tr("enlace")).matches(in: decoded).isEmpty {
                        XML.setAttr(r, "Target", "about:blank")
                        res.replacements += 1
                        changed = true
                    }
                }
                if changed { try XML.data(doc).write(to: url) }
            }
        }
        let media = try coverMedia(dir, redactor: redactor, preview: preview)
        res.replacements += media.replacements
        res.warnings += media.warnings + opaqueParts(dir)
        return res
    }

    /// Imágenes incrustadas: tapa los nombres que se lean en ellas y quita los datos ocultos de las fotos.
    private static func coverMedia(_ dir: URL, redactor: Redactor, preview: Bool) throws -> Result {
        var res = Result()
        var read = 0, covered = 0, unread = 0
        for rel in files(in: dir) where rel.contains("/media/") {
            let u = dir.appendingPathComponent(rel)
            let ext = u.pathExtension.lowercased()
            let place = tr("imagen incrustada %@", (rel as NSString).lastPathComponent)
            if ext == "svg", let doc = try? XML.load(u), let root = doc.rootElement() {
                let n = redactPart(root, redactor: redactor.at(place), formulas: nil)
                if n > 0 { try XML.data(doc).write(to: u) }
                res.replacements += n
                continue
            }
            guard DocumentScanner.imageExtensions.contains(ext), ImageFile.outputExtension(ext) == ext, ImageFile.outputType(ext) != nil,
                  let data = try? Data(contentsOf: u), ImageFile.open(data) != nil, let scan = try? DocumentScanner.read(data, pdf: false, upright: false), scan.incomplete == nil else {
                unread += 1
                continue
            }
            let plan = ScanCover.plan(scan, redactor, name: place)
            if !preview {
                let tmp = u.deletingLastPathComponent().appendingPathComponent("anon-" + UUID().uuidString + "." + ext)
                try ScanCover.writeImage(data, ext: ext, to: tmp, plan: plan, upright: false, checker: redactor, sealer: redactor.sealer)
                _ = try FileManager.default.replaceItemAt(u, withItemAt: tmp)
            }
            read += 1
            if plan.count > 0 { covered += 1 }
            res.replacements += plan.count
        }
        if read > 0 {
            res.warnings.append(tr("Imágenes incrustadas: %d, con nombres tapados en %d. La letra manuscrita o borrosa puede escaparse: échales un vistazo.", read, covered))
        }
        if unread > 0 { res.warnings.append(tr("Contiene imágenes, vídeos o sonidos que no se han podido revisar (%d).", unread)) }
        return res
    }

    /// Al revelar: vuelve a poner lo que se tapó en las imágenes incrustadas, si viaja cifrado dentro de ellas.
    static func revealMedia(_ dir: URL, vault: Vault, otherPassword: String?) throws -> Int {
        var n = 0
        for rel in files(in: dir) where rel.contains("/media/") && DocumentScanner.imageExtensions.contains((rel as NSString).pathExtension.lowercased()) {
            let u = dir.appendingPathComponent(rel)
            guard let data = try? Data(contentsOf: u), let src = ImageFile.open(data), let found = CoverBackup.find(in: src),
                  let backup = CoverBackup.open(found, vault: vault, otherPassword: otherPassword) else { continue }
            let tmp = u.deletingLastPathComponent().appendingPathComponent("anon-" + UUID().uuidString + "." + u.pathExtension)
            try ImageFile.rewrite(data, ext: u.pathExtension, to: tmp) { k, img in
                backup.pages.first { $0.number == k }.flatMap { ScanCover.paste($0.patches, onto: img) } ?? img
            }
            _ = try FileManager.default.replaceItemAt(u, withItemAt: tmp)
            n += backup.pages.reduce(0) { $0 + $1.patches.count }
        }
        return n
    }

    /// Partes que la app no puede leer por dentro.
    static func opaqueParts(_ dir: URL) -> [String] {
        let list = files(in: dir)
        var out: [String] = []
        if list.contains(where: { $0.hasSuffix("vbaProject.bin") }) { out.append(tr("Contiene macros, que no se han revisado.")) }
        if list.contains(where: { $0.contains("/embeddings/") && $0.hasSuffix(".bin") }) {
            out.append(tr("Contiene objetos incrustados que no se han podido revisar."))
        }
        return out
    }

    static func leaves(_ e: XMLElement) -> [XMLElement] {
        let kids = XML.children(e)
        return kids.isEmpty ? [e] : kids.flatMap(leaves)
    }

    /// Sustituye en una parte cualquiera: párrafos, textos sueltos, fórmulas, autores y atributos.
    static func redactPart(_ root: XMLElement, redactor: Redactor, formulas: FormulaRewriter?, skip: Set<String> = []) -> Int {
        var total = 0
        func walk(_ e: XMLElement, inRuns: Bool) {
            let local = e.localName ?? ""
            if skip.contains(local) { return }
            total += redactAttributes(e, redactor, formulas)
            if formulas != nil, formulaElements.contains(local), XML.children(e).isEmpty {
                let old = e.stringValue ?? ""
                let new = formulas!.rewrite(old)
                if new != old { e.stringValue = new; total += 1 }
                return
            }
            if headerElements.contains(local), XML.children(e).isEmpty {
                let (s, n) = redactHeader(e.stringValue ?? "", redactor)
                if n > 0 { e.stringValue = s; total += n }
                return
            }
            if local == "author", XML.children(e).isEmpty, !(e.stringValue ?? "").isEmpty {
                e.stringValue = author
                return
            }
            var runs = inRuns
            if runContainers.contains(local) {
                let nodes = runNodes(of: e)
                if nodes.contains(where: { $0.element != nil }) {
                    total += applyAcrossRuns(nodes, redactor)
                    runs = true
                }
            }
            let kids = XML.children(e)
            if kids.isEmpty {
                if inRuns && (local == "t" || local == "delText") { return }
                guard let v = e.stringValue, v.count > 2 else { return }
                let (s, n) = redactor.replace(in: v)
                if n > 0 { e.stringValue = s; total += n }
            } else {
                for k in kids { walk(k, inRuns: runs) }
            }
        }
        walk(root, inRuns: false)
        return total
    }

    static func revealPart(_ root: XMLElement, replacer: CodeReplacer, formulas: FormulaRewriter?, skip: Set<String> = []) -> Int {
        var n = 0
        func walk(_ e: XMLElement) {
            let local = e.localName ?? ""
            if skip.contains(local) { return }
            for a in e.attributes ?? [] {
                guard let l = a.localName, let v = a.stringValue else { continue }
                if l == "location", let formulas {
                    let s = formulas.rewrite(v)
                    if s != v { a.stringValue = s; n += 1 }
                } else if l == "sheet", let m = formulas?.sheets[v], m != v {
                    a.stringValue = m
                    n += 1
                } else if textAttributes.contains(l) {
                    let (s, c) = replacer.replace(in: v)
                    if c > 0 { a.stringValue = s; n += c }
                }
            }
            if formulaElements.contains(local), XML.children(e).isEmpty, let formulas {
                let old = e.stringValue ?? "", new = formulas.rewrite(old)
                if new != old { e.stringValue = new; n += 1 }
                return
            }
            if runContainers.contains(local) { n += applyAcrossRuns(runNodes(of: e), replacer) }
            let kids = XML.children(e)
            if kids.isEmpty, local != "t", local != "delText" {
                let (s, c) = replacer.replace(in: e.stringValue ?? "")
                if c > 0 { e.stringValue = s; n += c }
            }
            kids.forEach(walk)
        }
        walk(root)
        return n
    }

    private static func redactAttributes(_ e: XMLElement, _ redactor: Redactor, _ formulas: FormulaRewriter?) -> Int {
        var n = 0
        for a in e.attributes ?? [] {
            guard let local = a.localName, let v = a.stringValue, !v.isEmpty else { continue }
            if authorAttributes.contains(local) || (local == "name" && e.localName == "cmAuthor") {
                // «displayName» en una tabla de Excel es su identificador, no una persona.
                if local == "displayName" && e.localName == "table" { continue }
                if ["comment", "ins", "del", "person", "cmAuthor", "author", "moveFrom", "moveTo", "rPrChange", "pPrChange",
                    "people", "threadedComment", "cm"].contains(e.localName ?? "") || local == "userId" || local == "author" {
                    a.stringValue = local == "initials" ? "A" : author
                    n += 1
                }
            } else if textAttributes.contains(local) || (local == "name" && ["docPr", "cNvPr"].contains(e.localName ?? ""))
                        || (local == "val" && ["alias", "tag", "docVar"].contains(e.localName ?? ""))
                        || (local == "string" && e.localName == "textpath") {
                let (s, c) = redactor.replace(in: v)
                if c > 0 { a.stringValue = s; n += c }
            } else if local == "location", let formulas {
                let s = formulas.rewrite(v)
                if s != v { a.stringValue = s; n += 1 }
            } else if local == "sheet", let formulas, let m = formulas.sheets[v], m != v {
                a.stringValue = m
                n += 1
            }
        }
        return n
    }

    // MARK: - Texto repartido en fragmentos

    struct RunNode {
        /// Nil para tabuladores y saltos, que cuentan como separador pero no se tocan.
        let element: XMLElement?
        var scalars: [Unicode.Scalar]
    }

    /// Fragmentos de texto de un párrafo, sin entrar en párrafos anidados (cuadros de texto).
    static func runNodes(of container: XMLElement) -> [RunNode] {
        var out: [RunNode] = []
        func walk(_ e: XMLElement) {
            for c in XML.children(e) {
                let local = c.localName ?? ""
                if runContainers.contains(local) || local == "rPh" { continue }
                switch local {
                case "t", "delText": out.append(RunNode(element: c, scalars: Array((c.stringValue ?? "").unicodeScalars)))
                case "tab", "br", "cr", "ptab": if e.localName != "tabs" { out.append(RunNode(element: nil, scalars: [" "])) }
                case "noBreakHyphen": out.append(RunNode(element: nil, scalars: ["-"]))
                default: walk(c)
                }
            }
        }
        walk(container)
        return out
    }

    /// Textos de una parte, por párrafos y en orden. Sirve para comparar: la sustitución no cambia cuántos hay.
    static func paragraphs(_ root: XMLElement) -> [String] {
        var out: [String] = []
        func walk(_ e: XMLElement, inRuns: Bool) {
            var runs = inRuns
            if runContainers.contains(e.localName ?? "") {
                let nodes = runNodes(of: e)
                if nodes.contains(where: { $0.element != nil }) {
                    out.append(text(of: nodes))
                    runs = true
                }
            }
            let kids = XML.children(e)
            if kids.isEmpty {
                if !(runs && ["t", "delText"].contains(e.localName ?? "")), !["instrText", "f", "formatCode"].contains(e.localName ?? "") { out.append(e.stringValue ?? "") }
            } else {
                kids.forEach { walk($0, inRuns: runs) }
            }
        }
        walk(root, inRuns: false)
        return out
    }

    static func text(of nodes: [RunNode]) -> String {
        var v = String.UnicodeScalarView()
        for n in nodes { v.append(contentsOf: n.scalars) }
        return String(v)
    }

    @discardableResult
    static func applyAcrossRuns(_ original: [RunNode], _ replacer: TextReplacer) -> Int {
        var nodes = original
        let full = text(of: nodes)
        let matches = replacer.matches(in: full)
        guard !matches.isEmpty else { return 0 }
        let u = full.unicodeScalars
        var touched = Set<Int>()
        // De la última a la primera: lo anterior a cada coincidencia sigue intacto.
        for (range, replacement) in matches.reversed() {
            let s = u.distance(from: u.startIndex, to: range.lowerBound)
            let e = u.distance(from: u.startIndex, to: range.upperBound)
            var start = 0
            var placed = false
            for j in nodes.indices {
                let count = nodes[j].scalars.count
                let nodeStart = start
                start += count
                if nodeStart >= e { break }
                if nodeStart + count <= s || nodes[j].element == nil { continue }
                let ls = max(s - nodeStart, 0), le = min(e - nodeStart, count)
                nodes[j].scalars.replaceSubrange(ls..<le, with: placed ? [] : Array(replacement.unicodeScalars))
                placed = true
                touched.insert(j)
            }
        }
        for j in touched {
            guard let el = nodes[j].element else { continue }
            var v = String.UnicodeScalarView()
            v.append(contentsOf: nodes[j].scalars)
            el.stringValue = String(v)
            // En Word, sin xml:space="preserve" se pierden los espacios del principio y el final.
            if (el.name ?? "").hasPrefix("w:"), el.attribute(forName: "xml:space") == nil {
                el.addAttribute(XML.attribute("xml:space", "preserve"))
            }
        }
        return matches.count
    }
}
