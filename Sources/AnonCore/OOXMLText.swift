import Foundation

/// Sustituye texto dentro de documentos de Word (.docx) y PowerPoint (.pptx) sin perder el formato.
enum OOXMLText {
    struct Result {
        var count = 0
        var warnings: [String] = []
    }

    static func unpack(_ src: URL) throws -> URL {
        let tmp = try Shell.tempDir()
        do {
            try Shell.unzip(src, to: tmp)
            guard FileManager.default.fileExists(atPath: tmp.appendingPathComponent("[Content_Types].xml").path) else {
                throw AnonError.invalidFile("")
            }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw AnonError.invalidFile(tr("No se pudo abrir el documento (¿está dañado o protegido con contraseña?)."))
        }
        return tmp
    }

    static func isContent(_ rel: String) -> Bool {
        (rel.hasPrefix("word/") || rel.hasPrefix("ppt/") || rel.hasPrefix("customXml/"))
            && (rel.hasSuffix(".xml") || rel.hasSuffix(".vml")) && !OOXML.isTechnical(rel)
    }

    /// Anonimiza. Con `dst` nil solo analiza.
    static func redact(src: URL, dst: URL?, redactor: Redactor, policy: RedactionPolicy) throws -> Result {
        let tmp = try unpack(src)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var res = Result()
        let formulas = FormulaRewriter(redactor: redactor)
        for rel in OOXML.files(in: tmp) {
            let u = tmp.appendingPathComponent(rel)
            if rel.contains("/embeddings/"), ["xlsx", "xlsm"].contains(u.pathExtension.lowercased()) {
                // Los gráficos llevan dentro una hoja de cálculo completa.
                let doc = try XLSXDocument(url: u)
                res.count += try Anonymizer.redactAll(doc, redactor: redactor, policy: policy, place: tr("gráfico incrustado"))
                if dst != nil { try doc.write(to: u) }
                continue
            }
            guard isContent(rel) else { continue }
            guard let doc = try? XML.load(u), let root = doc.rootElement() else {
                if rel.hasSuffix(".vml") { continue }
                throw AnonError.invalidFile(tr("No se pudo leer una parte del documento (%@).", rel))
            }
            _ = redactor.at(placeName(rel))
            let n = OOXML.redactPart(root, redactor: redactor, formulas: rel.contains("/charts/") ? formulas : nil)
            if n > 0 {
                res.count += n
                if dst != nil { try XML.data(doc).write(to: u) }
            }
        }
        let pack = try OOXML.sanitizePackage(tmp, redactor: redactor, hidePII: policy.hidePII, preview: dst == nil)
        res.count += pack.replacements
        res.warnings = pack.warnings
        if let dst { try Shell.zipDirectory(tmp, to: dst) }
        return res
    }

    /// Revela códigos.
    static func reveal(src: URL, dst: URL?, replacer: CodeReplacer) throws -> Int {
        let tmp = try unpack(src)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var total = 0
        for rel in OOXML.files(in: tmp) {
            let u = tmp.appendingPathComponent(rel)
            guard isContent(rel) || (rel.hasPrefix("docProps/") && rel.hasSuffix(".xml")),
                  let doc = try? XML.load(u), let root = doc.rootElement() else { continue }
            let n = OOXML.revealPart(root, replacer: replacer,
                                     formulas: rel.contains("/charts/") ? FormulaRewriter(sheets: [:], revealing: replacer) : nil)
            if n > 0 {
                total += n
                if dst != nil { try XML.data(doc).write(to: u) }
            }
        }
        if dst != nil { total += try OOXML.revealMedia(tmp, vault: replacer.vault, otherPassword: replacer.otherPassword) }
        if let dst { try Shell.zipDirectory(tmp, to: dst) }
        return total
    }

    static func placeName(_ rel: String) -> String {
        let f = ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
        let number = f.filter(\.isNumber)
        if rel.hasPrefix("ppt/slides/") { return tr("diapositiva %@", number) }
        if rel.hasPrefix("ppt/notesSlides/") { return tr("notas de la diapositiva %@", number) }
        if f.hasPrefix("header") { return tr("encabezado") }
        if f.hasPrefix("footer") { return tr("pie de página") }
        if f.lowercased().contains("comment") { return tr("comentarios") }
        if f.hasPrefix("footnotes") || f.hasPrefix("endnotes") { return tr("notas al pie") }
        return f == "document" ? tr("documento") : f
    }
}
