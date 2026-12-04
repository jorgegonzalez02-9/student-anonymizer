import Foundation

/// Edita un .xlsx directamente en su XML interno, de modo que se conservan formatos,
/// colores, anchos de columna, fórmulas y demás hojas.
public final class XLSXDocument: TabularDocument, @unchecked Sendable {
    public let fileExtension: String
    public private(set) var sheets: [SheetGrid] = []

    private final class SheetPart {
        let path: String
        let doc: XMLDocument
        let sheetData: XMLElement
        let prefix: String
        var rows: [Int: XMLElement] = [:]
        var cells: [CellKey: XMLElement] = [:]
        var dirty = false
        var sheetElement: XMLElement?

        init(path: String, doc: XMLDocument, sheetData: XMLElement) {
            self.path = path
            self.doc = doc
            self.sheetData = sheetData
            prefix = XML.prefix(of: sheetData)
        }
    }

    private let root: URL
    private var parts: [SheetPart] = []
    private var sharedDoc: XMLDocument?
    private var sharedPath: String?
    private let workbookDoc: XMLDocument
    private let workbookPath: String
    private let workbookRelsDoc: XMLDocument?
    private let workbookRelsPath: String
    private let contentTypesDoc: XMLDocument?
    public private(set) var date1904 = false
    /// Avisos sobre partes que no se han podido revisar.
    public private(set) var warnings: [String] = []
    private var sanitized = false

    public init(url: URL) throws {
        fileExtension = url.pathExtension.lowercased()
        root = try Shell.tempDir()
        let tmp = root
        var ok = false
        defer { if !ok { try? FileManager.default.removeItem(at: tmp) } }
        do {
            try Shell.unzip(url, to: root)
        } catch {
            throw AnonError.invalidFile(tr("No se pudo abrir «%@» como Excel. ¿Está dañado o protegido con contraseña?", url.lastPathComponent))
        }

        // Localizar el libro a partir de _rels/.rels
        var wbPath = "xl/workbook.xml"
        if let rootRels = try? XML.load(root.appendingPathComponent("_rels/.rels")), let rr = rootRels.rootElement() {
            for rel in XML.children(rr, "Relationship") where (XML.attr(rel, "Type") ?? "").hasSuffix("/officeDocument") {
                if let t = XML.attr(rel, "Target") { wbPath = Self.resolve(base: "", target: t) }
            }
        }
        workbookPath = wbPath
        guard let wb = try? XML.load(root.appendingPathComponent(wbPath)), let wbRoot = wb.rootElement() else {
            throw AnonError.invalidFile(tr("El archivo no parece un libro de Excel válido."))
        }
        workbookDoc = wb
        let wbDir = (wbPath as NSString).deletingLastPathComponent
        workbookRelsPath = (wbDir.isEmpty ? "" : wbDir + "/") + "_rels/" + (wbPath as NSString).lastPathComponent + ".rels"
        workbookRelsDoc = try? XML.load(root.appendingPathComponent(workbookRelsPath))
        contentTypesDoc = try? XML.load(root.appendingPathComponent("[Content_Types].xml"))

        var rels: [String: (type: String, path: String)] = [:]
        if let rr = workbookRelsDoc?.rootElement() {
            for rel in XML.children(rr, "Relationship") {
                guard let id = XML.attr(rel, "Id"), let t = XML.attr(rel, "Target") else { continue }
                if XML.attr(rel, "TargetMode") == "External" { continue }
                rels[id] = (XML.attr(rel, "Type") ?? "", Self.resolve(base: wbDir, target: t))
            }
        }

        // Cadenas compartidas
        var shared: [String] = []
        if let ss = rels.values.first(where: { $0.type.hasSuffix("/sharedStrings") }),
           let doc = try? XML.load(root.appendingPathComponent(ss.path)), let sr = doc.rootElement() {
            sharedDoc = doc
            sharedPath = ss.path
            shared = XML.children(sr, "si").map { XML.richText($0) }
        }

        // Hojas
        for sheetEl in XML.descendants(wbRoot, "sheet") {
            let name = XML.attr(sheetEl, "name") ?? "Hoja"
            guard let rid = XML.relID(sheetEl), let rel = rels[rid], rel.type.hasSuffix("/worksheet"),
                  let doc = try? XML.load(root.appendingPathComponent(rel.path)),
                  let sr = doc.rootElement(),
                  let sheetData = XML.child(sr, "sheetData")
            else { continue }
            let part = SheetPart(path: rel.path, doc: doc, sheetData: sheetData)
            var grid = SheetGrid(name: name)
            var nextRow = 0
            for rowEl in XML.children(sheetData, "row") {
                let r = (XML.attr(rowEl, "r").flatMap(Int.init) ?? nextRow + 1) - 1
                nextRow = r + 1
                part.rows[r] = rowEl
                var nextCol = 0
                for c in XML.children(rowEl, "c") {
                    let col = XML.attr(c, "r").flatMap(parseCellRef)?.col ?? nextCol
                    nextCol = col + 1
                    let key = CellKey(row: r, col: col)
                    part.cells[key] = c
                    grid.set(key, Self.cellInfo(c, shared: shared))
                }
            }
            part.sheetElement = sheetEl
            parts.append(part)
            sheets.append(grid)
        }
        if sheets.isEmpty { throw AnonError.invalidFile(tr("No se encontró ninguna hoja de cálculo en el archivo.")) }
        date1904 = XML.child(wbRoot, "workbookPr").flatMap { XML.attr($0, "date1904") }.map { ["1", "true"].contains($0) } ?? false
        ok = true
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private static func resolve(base: String, target: String) -> String {
        var comps: [String] = target.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for c in target.split(separator: "/").map(String.init) {
            if c == ".." { if !comps.isEmpty { comps.removeLast() } } else if c != "." && !c.isEmpty { comps.append(c) }
        }
        return comps.joined(separator: "/")
    }

    private static func cellInfo(_ c: XMLElement, shared: [String]) -> CellInfo? {
        let t = XML.attr(c, "t") ?? "n"
        let hasFormula = XML.child(c, "f") != nil
        let v = XML.child(c, "v")?.stringValue
        switch t {
        case "s":
            guard let v, let i = Int(v.trimmingCharacters(in: .whitespaces)), shared.indices.contains(i) else { return nil }
            return CellInfo(text: shared[i], isText: true, hasFormula: hasFormula)
        case "inlineStr":
            guard let isEl = XML.child(c, "is") else { return nil }
            return CellInfo(text: XML.richText(isEl), isText: true, hasFormula: hasFormula)
        case "str":
            return CellInfo(text: v ?? "", isText: true, hasFormula: hasFormula)
        case "b":
            guard let v else { return nil }
            return CellInfo(text: v == "1" ? "VERDADERO" : "FALSO", isText: false, hasFormula: hasFormula)
        default:
            guard let v else { return hasFormula ? CellInfo(text: "", isText: false, hasFormula: true) : nil }
            return CellInfo(text: v, isText: false, hasFormula: hasFormula)
        }
    }

    // MARK: - Edición

    public func setCell(sheet: Int, row: Int, col: Int, value: String?) {
        let part = parts[sheet]
        let key = CellKey(row: row, col: col)
        if let value {
            let c = part.cells[key] ?? createCell(part, key)
            c.setChildren(nil)
            for a in ["t", "cm", "vm"] { c.removeAttribute(forName: a) }
            c.addAttribute(XML.attribute("t", "inlineStr"))
            let isEl = XMLElement(name: part.prefix + "is")
            let tEl = XMLElement(name: part.prefix + "t", stringValue: value)
            tEl.addAttribute(XML.attribute("xml:space", "preserve"))
            isEl.addChild(tEl)
            c.addChild(isEl)
            sheets[sheet].set(key, CellInfo(text: value, isText: true, hasFormula: false))
        } else {
            if let c = part.cells[key] {
                c.setChildren(nil)
                for a in ["t", "cm", "vm"] { c.removeAttribute(forName: a) }
            }
            sheets[sheet].set(key, nil)
        }
        part.dirty = true
    }

    public func clearCachedValue(sheet: Int, row: Int, col: Int) {
        let part = parts[sheet]
        let key = CellKey(row: row, col: col)
        guard let c = part.cells[key] else { return }
        XML.child(c, "v")?.detach()
        c.removeAttribute(forName: "t")
        sheets[sheet].set(key, CellInfo(text: "", isText: false, hasFormula: true))
        part.dirty = true
    }

    private func createCell(_ part: SheetPart, _ key: CellKey) -> XMLElement {
        let rowEl: XMLElement
        if let existing = part.rows[key.row] {
            rowEl = existing
        } else {
            rowEl = XMLElement(name: part.prefix + "row")
            rowEl.addAttribute(XML.attribute("r", String(key.row + 1)))
            let rowsList = XML.children(part.sheetData, "row")
            if let after = rowsList.first(where: { (XML.attr($0, "r").flatMap(Int.init) ?? 0) > key.row + 1 }) {
                part.sheetData.insertChild(rowEl, at: after.index)
            } else {
                part.sheetData.addChild(rowEl)
            }
            part.rows[key.row] = rowEl
        }
        // «spans» es solo una pista de optimización; se quita para no dejarla incoherente.
        rowEl.removeAttribute(forName: "spans")

        let c = XMLElement(name: part.prefix + "c")
        c.addAttribute(XML.attribute("r", cellName(key.row, key.col)))
        let cellsList = XML.children(rowEl, "c")
        if let after = cellsList.first(where: { (XML.attr($0, "r").flatMap(parseCellRef)?.col ?? -1) > key.col }) {
            rowEl.insertChild(c, at: after.index)
        } else {
            rowEl.addChild(c)
        }
        part.cells[key] = c
        return c
    }

    // MARK: - Partes internas

    /// Cambia el valor calculado de una fórmula sin tocar la fórmula.
    public func setCachedText(sheet: Int, row: Int, col: Int, value: String) {
        let part = parts[sheet]
        let key = CellKey(row: row, col: col)
        guard let c = part.cells[key] else { return }
        XML.child(c, "v")?.detach()
        let v = XMLElement(name: part.prefix + "v", stringValue: value)
        c.addChild(v)
        XML.setAttr(c, "t", "str")
        sheets[sheet].set(key, CellInfo(text: value, isText: true, hasFormula: true))
        part.dirty = true
    }

    /// Limpia todo lo que no son celdas: nombres de hojas, fórmulas, comentarios, enlaces, listas
    /// desplegables, encabezados, gráficos, tablas dinámicas y propiedades del archivo.
    /// Hay que llamarlo después de cambiar las celdas. Devuelve el número de cambios.
    @discardableResult
    public func sanitize(redactor: Redactor, hidePII: Bool) throws -> Int {
        sanitized = true
        var total = 0

        // 1 y 2. Nombres de hojas y columnas de tablas.
        var rewriter = FormulaRewriter(redactor: redactor)
        total += try renameSheets(&rewriter) { redactor.at(tr("nombre de la hoja")).replace(in: $0).0 }
        let map = rewriter.sheets

        // 3. Hojas: fórmulas, enlaces, listas desplegables, encabezados y pies.
        for (si, part) in parts.enumerated() {
            _ = redactor.at(tr("Hoja «%@», fórmulas y encabezados", map[sheets[si].name] ?? sheets[si].name))
            for c in part.cells.values {
                guard let f = XML.child(c, "f"), let old = f.stringValue, !old.isEmpty else { continue }
                let new = rewriter.rewrite(old)
                if new != old { f.stringValue = new; total += 1; part.dirty = true }
            }
            let n = OOXML.redactPart(part.doc.rootElement()!, redactor: redactor, formulas: rewriter, skip: ["sheetData"])
            if n > 0 { total += n; part.dirty = true }
        }

        // 4. Libro (nombres definidos) y resto de partes.
        let wb = workbookDoc.rootElement()!
        for d in XML.descendants(wb, "definedName") {
            let old = d.stringValue ?? ""
            let new = rewriter.rewrite(old)
            if new != old { d.stringValue = new; total += 1 }
            for name in ["comment", "description", "help", "statusBar", "customMenu"] {
                if let v = XML.attr(d, name) { XML.setAttr(d, name, redactor.replace(in: v).0) }
            }
        }
        let done = Set(parts.map(\.path) + [workbookPath, sharedPath].compactMap { $0 })
        var pivots = false
        for rel in OOXML.files(in: root) where rel.hasPrefix("xl/") && !done.contains(rel) && !OOXML.isTechnical(rel) {
            guard rel.hasSuffix(".xml") || rel.hasSuffix(".vml") else { continue }
            let u = root.appendingPathComponent(rel)
            if rel.contains("/pivotCache/pivotCacheRecords") { continue }
            guard let doc = try? XML.load(u), let r = doc.rootElement() else {
                if rel.hasSuffix(".xml") { warnings.append(tr("No se pudo leer una parte del documento (%@).", rel)) }
                continue
            }
            if r.localName == "pivotCacheDefinition" {
                // La tabla dinámica guarda una copia de los datos: se borra y Excel la rehace al abrir.
                pivots = true
                for (i, s) in XML.descendants(r, "s").enumerated() where XML.attr(s, "v") != nil { XML.setAttr(s, "v", "v\(i + 1)") }
                for a in r.attributes ?? [] where a.localName == "id" && (a.name ?? "").contains(":") { r.removeAttribute(forName: a.name!) }
                XML.setAttr(r, "refreshOnLoad", "1")
                XML.setAttr(r, "saveData", "0")
                if XML.attr(r, "refreshedBy") != nil { XML.setAttr(r, "refreshedBy", OOXML.author) }
                for field in XML.descendants(r, "cacheField") {
                    if let v = XML.attr(field, "name") { XML.setAttr(field, "name", rewriter.columns[v] ?? redactor.quiet(v).text) }
                }
                for path in related(to: rel, type: "/pivotCacheRecords") { try removePart(path, from: rel) }
            }
            let place = rel.lowercased().contains("comment") ? tr("comentarios") : rel.contains("/charts/") ? tr("gráfico")
                : rel.contains("/drawings/") ? tr("cuadros de texto") : rel.contains("pivot") ? tr("tabla dinámica") : (rel as NSString).lastPathComponent
            _ = redactor.at(place)
            // Los nombres de columna de las tablas ya se han tratado.
            total += OOXML.redactPart(r, redactor: redactor, formulas: rewriter)
            try XML.data(doc).write(to: u)
        }
        if pivots { warnings.append(tr("Contiene tablas dinámicas: se han vaciado y Excel las rehará al abrir el archivo.")) }

        // 5. Propiedades, miniatura y enlaces.
        let pack = try OOXML.sanitizePackage(root, redactor: redactor, hidePII: hidePII, sheets: map)
        total += pack.replacements
        warnings += pack.warnings
        for p in parts { p.dirty = true }
        return total
    }

    /// Pone los nombres reales en hojas, tablas, fórmulas y comentarios.
    public func reveal(with r: CodeReplacer) throws -> Int {
        sanitized = true
        var rewriter = FormulaRewriter(sheets: [:], revealing: r)
        var total = try renameSheets(&rewriter) { r.replace(in: $0).0 }
        let done = Set(parts.map(\.path) + [workbookPath, sharedPath].compactMap { $0 })
        for part in parts {
            for c in part.cells.values {
                guard let f = XML.child(c, "f"), let old = f.stringValue, !old.isEmpty else { continue }
                let new = rewriter.rewrite(old)
                if new != old { f.stringValue = new; total += 1; part.dirty = true }
            }
            let n = OOXML.revealPart(part.doc.rootElement()!, replacer: r, formulas: rewriter, skip: ["sheetData"])
            if n > 0 { total += n; part.dirty = true }
        }
        for d in XML.descendants(workbookDoc.rootElement()!, "definedName") {
            let old = d.stringValue ?? ""
            let new = rewriter.rewrite(old)
            if new != old { d.stringValue = new }
        }
        for rel in OOXML.files(in: root) where rel.hasPrefix("xl/") && rel.hasSuffix(".xml") && !done.contains(rel)
            && !OOXML.isTechnical(rel) && !rel.contains("pivotCache") {
            let u = root.appendingPathComponent(rel)
            guard let doc = try? XML.load(u), let e = doc.rootElement() else { continue }
            let n = OOXML.revealPart(e, replacer: r, formulas: rewriter)
            if n > 0 { total += n; try XML.data(doc).write(to: u) }
        }
        return total + (try OOXML.revealMedia(root, vault: r.vault, otherPassword: r.otherPassword))
    }

    /// Cambia los nombres de las hojas y hace que los encabezados de las tablas coincidan con sus celdas.
    private func renameSheets(_ rewriter: inout FormulaRewriter, _ transform: (String) -> String) throws -> Int {
        var total = 0
        var used = Set<String>()
        let container = XML.child(workbookDoc.rootElement()!, "sheets")
        for el in container.map({ XML.children($0, "sheet") }) ?? [] {
            let old = XML.attr(el, "name") ?? ""
            var new = transform(old)
            if new != old {
                for ch in ["[", "]", ":", "*", "?", "/", "\\"] { new = new.replacingOccurrences(of: ch, with: "") }
                new = String(new.prefix(31)).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                if new.isEmpty { new = old }
            }
            var candidate = new
            var i = 2
            while used.contains(candidate.lowercased()) { candidate = String(new.prefix(26)) + " (\(i))"; i += 1 }
            used.insert(candidate.lowercased())
            if candidate != old {
                XML.setAttr(el, "name", candidate)
                total += 1
            }
            rewriter.sheets[old] = candidate
        }
        for (si, part) in parts.enumerated() {
            for path in related(to: part.path, type: "/table") {
                let u = root.appendingPathComponent(path)
                guard let doc = try? XML.load(u), let t = doc.rootElement(),
                      let start = (XML.attr(t, "ref") ?? "").split(separator: ":").first.flatMap({ parseCellRef(String($0)) }),
                      XML.attr(t, "headerRowCount") != "0" else { continue }
                var names = Set<String>()
                for (i, col) in XML.descendants(t, "tableColumn").enumerated() {
                    let old = XML.attr(col, "name") ?? ""
                    let cell = sheets[si].text(start.row, start.col + i)
                    guard !cell.isEmpty, !old.contains("_x00") else { continue }
                    var new = cell
                    var k = 2
                    while names.contains(new.lowercased()) { new = cell + String(k); k += 1 }
                    names.insert(new.lowercased())
                    if new != cell { setCell(sheet: si, row: start.row, col: start.col + i, value: new) }
                    if new != old {
                        XML.setAttr(col, "name", new)
                        rewriter.columns[old] = new
                        total += 1
                    }
                }
                try XML.data(doc).write(to: u)
            }
        }
        return total
    }

    /// Partes relacionadas con otra (tablas de una hoja, registros de una tabla dinámica…).
    private func related(to path: String, type: String) -> [String] {
        let dir = (path as NSString).deletingLastPathComponent
        let relsPath = dir + "/_rels/" + (path as NSString).lastPathComponent + ".rels"
        guard let doc = try? XML.load(root.appendingPathComponent(relsPath)), let r = doc.rootElement() else { return [] }
        return XML.children(r, "Relationship").filter { (XML.attr($0, "Type") ?? "").hasSuffix(type) && XML.attr($0, "TargetMode") != "External" }
            .compactMap { XML.attr($0, "Target") }.map { Self.resolve(base: dir, target: $0) }
    }

    private func removePart(_ target: String, from path: String) throws {
        let dir = (path as NSString).deletingLastPathComponent
        let relsURL = root.appendingPathComponent(dir + "/_rels/" + (path as NSString).lastPathComponent + ".rels")
        if let doc = try? XML.load(relsURL), let r = doc.rootElement() {
            for rel in XML.children(r, "Relationship") where Self.resolve(base: dir, target: XML.attr(rel, "Target") ?? "") == target { rel.detach() }
            try XML.data(doc).write(to: relsURL)
        }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(target))
        if let ct = contentTypesDoc, let ctr = ct.rootElement() {
            for o in XML.children(ctr, "Override") where XML.attr(o, "PartName") == "/" + target { o.detach() }
            try XML.data(ct).write(to: root.appendingPathComponent("[Content_Types].xml"))
        }
    }

    // MARK: - Guardar

    public func write(to url: URL) throws {
        let anyDirty = sanitized || parts.contains { $0.dirty }
        for (i, part) in parts.enumerated() where part.dirty {
            updateDimension(part, grid: sheets[i])
            try XML.data(part.doc).write(to: root.appendingPathComponent(part.path))
        }
        if anyDirty {
            try cleanSharedStrings()
            try removeCalcChain()
            if let calcPr = workbookDoc.rootElement().flatMap({ XML.descendants($0, "calcPr").first }) {
                calcPr.removeAttribute(forName: "fullCalcOnLoad")
                calcPr.addAttribute(XML.attribute("fullCalcOnLoad", "1"))
            }
            try XML.data(workbookDoc).write(to: root.appendingPathComponent(workbookPath))
        }

        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("anon-out-\(UUID().uuidString).\(fileExtension)")
        defer { try? fm.removeItem(at: tmp) }
        try Shell.zipDirectory(root, to: tmp)
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
    }

    private func updateDimension(_ part: SheetPart, grid: SheetGrid) {
        guard let sr = part.doc.rootElement(), let dim = XML.child(sr, "dimension"),
              grid.rowCount > 0, grid.colCount > 0 else { return }
        dim.removeAttribute(forName: "ref")
        dim.addAttribute(XML.attribute("ref", "A1:\(cellName(grid.rowCount - 1, grid.colCount - 1))"))
    }

    /// Vacía las cadenas que ya no usa ninguna celda, para que los nombres originales
    /// no queden escondidos dentro del archivo.
    private func cleanSharedStrings() throws {
        guard let doc = sharedDoc, let path = sharedPath, let sr = doc.rootElement() else { return }
        var used = Set<Int>()
        for part in parts {
            for c in part.cells.values where XML.attr(c, "t") == "s" {
                if let v = XML.child(c, "v")?.stringValue, let i = Int(v.trimmingCharacters(in: .whitespaces)) {
                    used.insert(i)
                }
            }
        }
        let pfx = XML.prefix(of: sr)
        for (i, si) in XML.children(sr, "si").enumerated() where !used.contains(i) {
            si.setChildren([XMLElement(name: pfx + "t")])
        }
        try XML.data(doc).write(to: root.appendingPathComponent(path))
    }

    /// calcChain.xml es una caché de fórmulas; si cambian celdas, Excel la regenera.
    private func removeCalcChain() throws {
        guard let relsDoc = workbookRelsDoc, let rr = relsDoc.rootElement() else { return }
        let wbDir = (workbookPath as NSString).deletingLastPathComponent
        for rel in XML.children(rr, "Relationship") where (XML.attr(rel, "Type") ?? "").hasSuffix("/calcChain") {
            let path = Self.resolve(base: wbDir, target: XML.attr(rel, "Target") ?? "")
            try? FileManager.default.removeItem(at: root.appendingPathComponent(path))
            rel.detach()
            if let ct = contentTypesDoc, let ctr = ct.rootElement() {
                for o in XML.children(ctr, "Override") where XML.attr(o, "PartName") == "/" + path {
                    o.detach()
                }
                try XML.data(ct).write(to: root.appendingPathComponent("[Content_Types].xml"))
            }
            try XML.data(relsDoc).write(to: root.appendingPathComponent(workbookRelsPath))
        }
    }
}
