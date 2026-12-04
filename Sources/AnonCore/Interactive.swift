import AppKit
import CoreGraphics
import Foundation
import PDFKit

/// Lo que se puede tocar en un PDF: enlaces, campos de formulario y marcadores. Se quita antes de convertir
/// las páginas en imágenes y se vuelve a poner encima, con los nombres ya cambiados.
struct Interactive: Codable, Equatable {
    /// En proporción a la página tal como se ve (de 0 a 1), con el origen abajo a la izquierda.
    struct Box: Codable, Equatable {
        var x: Double, y: Double, w: Double, h: Double
        var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    }

    struct Link: Codable, Equatable {
        var page: Int
        var box: Box
        var url: String?
        /// Enlace a otra página del mismo documento.
        var target: Int?
        var point: [Double]?
    }

    struct Field: Codable, Equatable {
        enum Kind: String, Codable { case text, check, radio, choice }
        /// «página-orden»: así se reconoce el mismo campo al analizar y al tapar.
        var id: String
        var page: Int
        var box: Box
        var kind: Kind
        var name: String
        var value: String
        var options: [String]
        var on: Bool
        var export: String
        var multiline: Bool
        var list: Bool
        var readOnly: Bool
        var fontSize: Double
        var maxLength: Int
        var align: Int
    }

    struct Bookmark: Codable, Equatable {
        var label: String
        var page: Int?
        var point: [Double]?
        var children: [Bookmark]
    }

    var links: [Link] = []
    var fields: [Field] = []
    var outline: [Bookmark] = []

    var isEmpty: Bool { links.isEmpty && fields.isEmpty && outline.isEmpty }

    /// Todos los títulos de los marcadores, en orden.
    var labels: [String] {
        func walk(_ b: [Bookmark]) -> [String] { b.flatMap { [$0.label] + walk($0.children) } }
        return walk(outline)
    }

    func relabeled(_ new: (Int, String) -> String) -> [Bookmark] {
        var k = 0
        func walk(_ list: [Bookmark]) -> [Bookmark] {
            list.map { b in
                var c = b
                c.label = new(k, b.label)
                k += 1
                c.children = walk(b.children)
                return c
            }
        }
        return walk(outline)
    }

    // MARK: - Leer y quitar

    private static func box(_ r: CGRect, _ p: PDFPage) -> Box {
        let s = PDFFile.size(p)
        let d = r.applying(p.transform(for: .cropBox)).standardized
        return Box(x: d.minX / s.width, y: d.minY / s.height, w: d.width / s.width, h: d.height / s.height)
    }

    private static func point(_ pt: CGPoint, _ p: PDFPage) -> [Double] {
        let s = PDFFile.size(p)
        let d = pt.applying(p.transform(for: .cropBox))
        return [min(1, max(0, d.x / s.width)), min(1, max(0, d.y / s.height))]
    }

    /// Recoge enlaces, campos y marcadores, y los quita de las páginas para que no se dibujen.
    /// Los botones y las firmas se quedan: se dibujan como parte de la página.
    static func take(from pdf: PDFDocument) -> Interactive {
        var out = Interactive()
        for i in 0..<pdf.pageCount {
            guard let p = pdf.page(at: i) else { continue }
            var k = 0
            for a in p.annotations {
                switch a.type ?? "" {
                case "Link":
                    let url = a.url ?? (a.action as? PDFActionURL)?.url
                    let dest = a.destination ?? (a.action as? PDFActionGoTo)?.destination
                    let target = dest?.page.flatMap { pdf.index(for: $0) }
                    out.links.append(Link(page: i, box: box(a.bounds, p), url: url?.absoluteString, target: target,
                                          point: dest.flatMap { d in d.page.map { point(d.point, $0) } }))
                    p.removeAnnotation(a)
                case "Widget":
                    let kind: Field.Kind
                    switch a.widgetFieldType {
                    case .text: kind = .text
                    case .choice: kind = .choice
                    case .button where a.widgetControlType == .checkBoxControl: kind = .check
                    case .button where a.widgetControlType == .radioButtonControl: kind = .radio
                    default: continue
                    }
                    out.fields.append(Field(id: "\(i)-\(k)", page: i, box: box(a.bounds, p), kind: kind, name: a.fieldName ?? "",
                                            value: kind == .text || kind == .choice ? a.widgetStringValue ?? "" : "", options: a.choices ?? [],
                                            on: a.buttonWidgetState == .onState, export: a.buttonWidgetStateString, multiline: a.isMultiline,
                                            list: a.isListChoice, readOnly: a.isReadOnly, fontSize: Double(a.font?.pointSize ?? 0),
                                            maxLength: a.maximumLength, align: a.alignment.rawValue))
                    k += 1
                    p.removeAnnotation(a)
                default: break
                }
            }
        }
        func walk(_ o: PDFOutline) -> [Bookmark] {
            (0..<o.numberOfChildren).compactMap { o.child(at: $0) }.map { c in
                let dest = c.destination ?? (c.action as? PDFActionGoTo)?.destination
                return Bookmark(label: c.label ?? "", page: dest?.page.flatMap { pdf.index(for: $0) },
                                point: dest.flatMap { d in d.page.map { point(d.point, $0) } }, children: walk(c))
            }
        }
        if let root = pdf.outlineRoot { out.outline = walk(root) }
        return out
    }

    // MARK: - Volver a ponerlos

    /// Los pone en el PDF ya escrito, cuyas páginas tienen el tamaño con que se ven.
    func restore(into url: URL) throws {
        guard !isEmpty else { return }
        guard let pdf = PDFDocument(data: try Data(contentsOf: url)) else { throw AnonError.invalidFile(tr("no se ha podido guardar el PDF")) }
        func rect(_ b: Box, _ p: PDFPage) -> CGRect {
            let m = p.bounds(for: .mediaBox)
            return CGRect(x: m.minX + b.x * m.width, y: m.minY + b.y * m.height, width: b.w * m.width, height: b.h * m.height)
        }
        func destination(_ page: Int?, _ pt: [Double]?) -> PDFDestination? {
            guard let page, let p = pdf.page(at: page) else { return nil }
            let m = p.bounds(for: .mediaBox)
            let at = pt.map { CGPoint(x: m.minX + $0[0] * m.width, y: m.minY + $0[1] * m.height) } ?? CGPoint(x: m.minX, y: m.maxY)
            return PDFDestination(page: p, at: at)
        }
        for l in links {
            guard let p = pdf.page(at: l.page) else { continue }
            let a = PDFAnnotation(bounds: rect(l.box, p), forType: .link, withProperties: nil)
            if let u = l.url.flatMap(URL.init(string:)) { a.url = u } else if let d = destination(l.target, l.point) { a.destination = d } else { continue }
            a.border = nil
            p.addAnnotation(a)
        }
        for f in fields {
            guard let p = pdf.page(at: f.page) else { continue }
            let a = PDFAnnotation(bounds: rect(f.box, p), forType: .widget, withProperties: nil)
            // Primero el tipo: al cambiarlo, PDFKit le pone otro nombre.
            switch f.kind {
            case .text: a.widgetFieldType = .text
            case .choice: a.widgetFieldType = .choice
            case .check, .radio:
                a.widgetFieldType = .button
                a.widgetControlType = f.kind == .check ? .checkBoxControl : .radioButtonControl
            }
            a.fieldName = f.name
            a.isReadOnly = f.readOnly
            if f.fontSize > 0 { a.font = NSFont.systemFont(ofSize: f.fontSize) }
            switch f.kind {
            case .text:
                a.isMultiline = f.multiline
                if f.maxLength > 0 { a.maximumLength = f.maxLength }
                a.alignment = NSTextAlignment(rawValue: f.align) ?? .left
                a.widgetStringValue = f.value
            case .choice:
                a.isListChoice = f.list
                a.choices = f.options
                a.widgetStringValue = f.value
            case .check, .radio:
                if !f.export.isEmpty { a.buttonWidgetStateString = f.export }
                a.buttonWidgetState = f.on ? .onState : .offState
            }
            p.addAnnotation(a)
        }
        if !outline.isEmpty {
            let root = PDFOutline()
            func add(_ list: [Bookmark], to parent: PDFOutline) {
                for b in list {
                    let o = PDFOutline()
                    o.label = b.label
                    o.destination = destination(b.page, b.point)
                    parent.insertChild(o, at: parent.numberOfChildren)
                    add(b.children, to: o)
                }
            }
            add(outline, to: root)
            pdf.outlineRoot = root
        }
        guard pdf.write(to: url) else { throw AnonError.invalidFile(tr("no se ha podido guardar el PDF")) }
    }
}

/// Lo que se tapa en un PDF o una imagen, para poder revelarlo después. Va cifrado dentro del propio archivo,
/// como la columna de respaldo de Excel: con la contraseña se recupera aunque se pierda la bóveda.
struct CoverBackup: Codable {
    struct Patch: Codable {
        /// En proporción a la página o imagen (de 0 a 1), con el origen abajo a la izquierda.
        var x: Double, y: Double, w: Double, h: Double
        /// Lo que había debajo del recuadro.
        var image: Data
    }

    struct Line: Codable {
        var text: String
        var x: Double, y: Double, w: Double, h: Double
    }

    struct Page: Codable {
        var number: Int
        var patches: [Patch] = []
        /// El texto que llevaba la página por debajo (solo en los PDF).
        var lines: [Line]?
    }

    var pages: [Page] = []
    /// Enlaces, campos y marcadores tal como eran.
    var interactive: Interactive?

    var isEmpty: Bool { pages.isEmpty && interactive == nil }

    static let namespace = "urn:anonimizador-alumnos:1"

    func sealed(_ s: BackupSealer) throws -> (header: String, token: String) {
        let packed = try (try JSONEncoder().encode(self) as NSData).compressed(using: .zlib) as Data
        return (s.header, try s.seal(packed))
    }

    static func open(_ found: (header: String, token: String), vault: Vault, otherPassword: String?) -> CoverBackup? {
        guard let packed = vault.openBackup(found.token, header: found.header, otherPassword: otherPassword),
              let json = try? (packed as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder().decode(CoverBackup.self, from: json)
    }

    // MARK: Dentro del PDF (metadatos XMP)

    static func xmp(_ s: (header: String, token: String)) -> Data {
        Data("""
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:anon="\(namespace)"><anon:cabecera>\(s.header)</anon:cabecera><anon:respaldo>\(s.token)</anon:respaldo>\
        </rdf:Description></rdf:RDF></x:xmpmeta><?xpacket end="w"?>
        """.utf8)
    }

    static func find(in pdf: PDFDocument) -> (header: String, token: String)? {
        guard let cat = pdf.documentRef?.catalog else { return nil }
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(cat, "Metadata", &stream), let stream, let data = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard text.contains(namespace) else { return nil }
        func value(_ name: String) -> String? {
            guard let r = text.range(of: "(?<=:\(name)>)[^<]*", options: .regularExpression) else { return nil }
            return String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let h = value("cabecera"), let t = value("respaldo"), Vault.isBackupHeader(h) else { return nil }
        return (h, t)
    }

    // MARK: Dentro de una imagen

    static func metadata(_ s: (header: String, token: String)) -> CGImageMetadata {
        let m = CGImageMetadataCreateMutable()
        CGImageMetadataRegisterNamespaceForPrefix(m, namespace as CFString, "anon" as CFString, nil)
        CGImageMetadataSetValueWithPath(m, nil, "anon:cabecera" as CFString, s.header as CFString)
        CGImageMetadataSetValueWithPath(m, nil, "anon:respaldo" as CFString, s.token as CFString)
        return m
    }

    static func find(in image: CGImageSource) -> (header: String, token: String)? {
        var h: String?, t: String?
        for i in 0..<max(1, CGImageSourceGetCount(image)) {
            guard let m = CGImageSourceCopyMetadataAtIndex(image, i, nil), let tags = CGImageMetadataCopyTags(m) as? [CGImageMetadataTag] else { continue }
            for tag in tags where (CGImageMetadataTagCopyNamespace(tag) as String?) == namespace {
                let v = CGImageMetadataTagCopyValue(tag) as? String
                switch CGImageMetadataTagCopyName(tag) as String? {
                case "cabecera": h = v
                case "respaldo": t = v
                default: break
                }
            }
            if let h, let t, Vault.isBackupHeader(h) { return (h, t) }
        }
        return nil
    }
}
