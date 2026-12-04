import CoreGraphics
import Foundation
import PDFKit

/// Lectura y dibujo de PDF tal como se ven: páginas derechas, recortadas y con sus anotaciones.
enum PDFFile {
    static func open(_ data: Data) throws -> PDFDocument {
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw AnonError.invalidFile(tr("no se puede abrir")) }
        guard !pdf.isLocked else { throw AnonError.invalidFile(tr("está protegido con contraseña")) }
        return pdf
    }

    static func size(_ p: PDFPage) -> CGSize {
        let s = p.bounds(for: .cropBox).applying(p.transform(for: .cropBox)).standardized.size
        return CGSize(width: max(1, s.width), height: max(1, s.height))
    }

    static func image(_ p: PDFPage, scale: CGFloat, maxSide: CGFloat = 3000) -> CGImage? {
        let s = size(p)
        let k = min(scale, maxSide / max(s.width, s.height))
        guard let c = ImageFile.canvas(max(1, Int((s.width * k).rounded())), max(1, Int((s.height * k).rounded())), opaque: true) else { return nil }
        c.interpolationQuality = .high
        c.scaleBy(x: CGFloat(c.width) / s.width, y: CGFloat(c.height) / s.height)
        p.draw(with: .cropBox, to: c)
        return c.makeImage()
    }

    /// El mismo documento, dibujado de nuevo: sin propiedades, marcadores, adjuntos, enlaces ni comentarios ocultos.
    static func redrawn(_ pdf: PDFDocument) throws -> PDFDocument {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let c = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw AnonError.invalidFile(tr("no se puede leer"))
        }
        for i in 0..<pdf.pageCount {
            guard let p = pdf.page(at: i) else { throw AnonError.invalidFile(tr("no se puede leer")) }
            autoreleasepool { draw(p, in: c) }
        }
        c.closePDF()
        guard let out = PDFDocument(data: data as Data), out.pageCount == pdf.pageCount else { throw AnonError.invalidFile(tr("no se puede leer")) }
        return out
    }

    static func draw(_ p: PDFPage, in c: CGContext) {
        var box = CGRect(origin: .zero, size: size(p))
        c.beginPage(mediaBox: &box)
        p.draw(with: .cropBox, to: c)
        c.endPage()
    }

    /// Capas que se pueden ocultar.
    static func hasLayers(_ pdf: PDFDocument) -> Bool {
        guard let cat = pdf.documentRef?.catalog else { return false }
        var d: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(cat, "OCProperties", &d)
    }

    /// Texto de una página ya dibujada de nuevo, con la caja de cada palabra.
    static func text(_ p: PDFPage) -> PlacedText {
        let s = p.string ?? ""
        let ns = s as NSString
        let b = p.bounds(for: .mediaBox)
        guard b.width > 0, b.height > 0 else { return PlacedText(text: s, words: []) }
        let words = wordPattern.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m -> PlacedText.Word in
            guard let sel = p.selection(for: m.range) else { return .init(range: m.range, box: .zero) }
            let r = sel.bounds(for: p)
            return .init(range: m.range, box: r.isNull || r.isInfinite ? .zero
                         : CGRect(x: (r.minX - b.minX) / b.width, y: (r.minY - b.minY) / b.height, width: r.width / b.width, height: r.height / b.height))
        }
        return PlacedText(text: s, words: words)
    }

    private static let wordPattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}\\p{N}]+|[^\\s\\p{L}\\p{M}\\p{N}]+")

    /// Archivos adjuntos dentro del PDF.
    static func hasAttachments(_ pdf: PDFDocument) -> Bool {
        guard let cat = pdf.documentRef?.catalog else { return false }
        var names: CGPDFDictionaryRef?, files: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(cat, "Names", &names) && names.map { CGPDFDictionaryGetDictionary($0, "EmbeddedFiles", &files) } == true
    }

    /// Texto mal codificado: se ve bien, pero al leerlo salen letras que no son.
    static func looksGarbled(_ s: String) -> Bool {
        var letters = 0, vowels = 0, odd = 0, total = 0, accents = 0
        var afterAccent = false
        for u in s.unicodeScalars {
            let accent = [0xB4, 0xA8, 0x2DC].contains(u.value)
            if afterAccent, u.properties.isAlphabetic { accents += 1 }
            afterAccent = accent
            if u.properties.isWhitespace || accent { continue }
            total += 1
            switch u.value {
            case 0xE000...0xF8FF, 0xFFFD, 0..<32, 0x80..<0xA0: odd += 1
            default:
                if u.properties.isAlphabetic {
                    letters += 1
                    if let f = Tokenizer.fold(String(u)).first, "aeiou".contains(f) { vowels += 1 }
                }
            }
        }
        // Tildes separadas de su letra.
        if accents >= 2 { return true }
        guard total >= 30 else { return false }
        return odd * 20 > total || (letters >= 30 && vowels * 100 < letters * 22)
    }
}

/// Una página en gris y pequeña, para saber si una palabra se ve o está tapada por algo (o es del color del fondo).
struct InkMap {
    private let w: Int
    private let h: Int
    private let px: [UInt8]

    init?(_ img: CGImage, maxSide: CGFloat = 1200) {
        let k = min(1, maxSide / CGFloat(max(img.width, img.height)))
        w = max(1, Int(CGFloat(img.width) * k))
        h = max(1, Int(CGFloat(img.height) * k))
        var data = [UInt8](repeating: 255, count: w * h)
        let (ww, hh) = (w, h)
        let ok = data.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: ww, height: hh, bitsPerComponent: 8, bytesPerRow: ww,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(img, in: CGRect(x: 0, y: 0, width: ww, height: hh))
            return true
        }
        guard ok else { return nil }
        px = data
    }

    /// Hay contraste dentro de la caja. Si no cabe en la página, no se ve.
    func shows(_ box: CGRect, contrast: UInt8 = 30) -> Bool {
        // La primera fila de la memoria es la de arriba.
        let x0 = max(0, Int(box.minX * CGFloat(w))), x1 = min(w - 1, Int((box.maxX * CGFloat(w)).rounded(.up)))
        let y0 = max(0, Int((1 - box.maxY) * CGFloat(h))), y1 = min(h - 1, Int(((1 - box.minY) * CGFloat(h)).rounded(.up)))
        guard x0 <= x1, y0 <= y1 else { return false }
        var lo: UInt8 = 255, hi: UInt8 = 0
        for y in y0...y1 {
            for x in x0...x1 {
                let v = px[y * w + x]
                lo = min(lo, v)
                hi = max(hi, v)
            }
        }
        return hi - lo >= contrast
    }
}

/// Mira lo que lleva una página por dentro, sin dibujarla.
final class PageProbe {
    /// Lleva imágenes, se vean o no: debajo de algo dibujado encima podría haber cualquier cosa.
    private(set) var images = false
    /// Trazos curvos: muchos pueden ser letras convertidas en dibujo.
    private(set) var curves = 0
    /// Lleva otros datos: metadatos de un dibujo o piezas que no se usan.
    private(set) var extras = false
    /// Textos alternativos, que no se ven.
    private(set) var hiddenTexts: [String] = []
    private var visited = Set<Int>()
    /// Piezas que se dibujan en algún momento.
    private var drawn = Set<Int>()
    private var forms = Set<Int>()
    private let content: CGPDFContentStreamRef

    init(_ page: CGPDFPage) {
        content = CGPDFContentStreamCreateWithPage(page)
        scan(content)
        if let d = page.dictionary { resources(of: d, depth: 0) }
        if !forms.isSubset(of: drawn) { extras = true }
    }

    deinit { CGPDFContentStreamRelease(content) }

    private func scan(_ stream: CGPDFContentStreamRef) {
        let s = CGPDFScannerCreate(stream, Self.table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(s)
        CGPDFScannerRelease(s)
    }

    private static func key(_ s: CGPDFStreamRef) -> Int { unsafeBitCast(s, to: Int.self) }

    /// Todo lo que la página puede usar, aunque no lo use: al copiarla viaja con ella.
    private func resources(of d: CGPDFDictionaryRef, depth: Int) {
        var res: CGPDFDictionaryRef?
        var node: CGPDFDictionaryRef? = d
        // En una página, los recursos pueden estar en sus antecesores.
        var up = 0
        while let n = node, up < 30 {
            if CGPDFDictionaryGetDictionary(n, "Resources", &res) { break }
            var parent: CGPDFDictionaryRef?
            node = CGPDFDictionaryGetDictionary(n, "Parent", &parent) ? parent : nil
            up += 1
        }
        guard let res, depth < 12 else { return }
        for kind in ["XObject", "Pattern"] {
            var group: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(res, kind, &group), let group else { continue }
            CGPDFDictionaryApplyBlock(group, { _, object, _ in
                var stream: CGPDFStreamRef?
                if CGPDFObjectGetValue(object, .stream, &stream), let stream { self.visit(stream, pattern: kind == "Pattern", depth: depth) }
                return true
            }, nil)
        }
    }

    private func visit(_ stream: CGPDFStreamRef, pattern: Bool, depth: Int) {
        guard visited.insert(Self.key(stream)).inserted, let d = CGPDFStreamGetDictionary(stream) else { return }
        var meta: CGPDFObjectRef?
        if CGPDFDictionaryGetObject(d, "Metadata", &meta) || CGPDFDictionaryGetObject(d, "PieceInfo", &meta) { extras = true }
        var sub: UnsafePointer<CChar>?
        let name = CGPDFDictionaryGetName(d, "Subtype", &sub) ? sub.map { String(cString: $0) } : nil
        if name == "Image" {
            images = true
        } else if name == "Form" || pattern {
            if !pattern { forms.insert(Self.key(stream)) }
            var inner: CGPDFDictionaryRef?
            _ = CGPDFDictionaryGetDictionary(d, "Resources", &inner)
            let nested = CGPDFContentStreamCreateWithStream(stream, inner ?? d, content)
            scan(nested)
            CGPDFContentStreamRelease(nested)
            resources(of: d, depth: depth + 1)
        }
    }

    private static func me(_ info: UnsafeMutableRawPointer?) -> PageProbe { Unmanaged<PageProbe>.fromOpaque(info!).takeUnretainedValue() }

    private static func draws(_ s: CGPDFScannerRef, _ info: UnsafeMutableRawPointer?) {
        var name: UnsafePointer<CChar>?
        var stream: CGPDFStreamRef?
        guard CGPDFScannerPopName(s, &name), let name, let o = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "XObject", name),
              CGPDFObjectGetValue(o, .stream, &stream), let stream else { return }
        me(info).drawn.insert(key(stream))
    }

    private static func marked(_ s: CGPDFScannerRef, _ info: UnsafeMutableRawPointer?) {
        var obj: CGPDFObjectRef?
        guard CGPDFScannerPopObject(s, &obj), let obj else { return }
        var d: CGPDFDictionaryRef?
        var name: UnsafePointer<CChar>?
        if CGPDFObjectGetValue(obj, .name, &name), let name {
            guard let r = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Properties", name) else { return }
            _ = CGPDFObjectGetValue(r, .dictionary, &d)
        } else {
            _ = CGPDFObjectGetValue(obj, .dictionary, &d)
        }
        guard let d else { return }
        for key in ["ActualText", "Alt", "E"] {
            var str: CGPDFStringRef?
            if CGPDFDictionaryGetString(d, key, &str), let str, let t = CGPDFStringCopyTextString(str) as String?, !t.isEmpty { me(info).hiddenTexts.append(t) }
        }
    }

    private static let table: CGPDFOperatorTableRef = {
        let t = CGPDFOperatorTableCreate()!
        for op in ["c", "v", "y"] { CGPDFOperatorTableSetCallback(t, op) { _, i in PageProbe.me(i).curves += 1 } }
        CGPDFOperatorTableSetCallback(t, "EI") { _, i in PageProbe.me(i).images = true }
        CGPDFOperatorTableSetCallback(t, "Do") { s, i in PageProbe.draws(s, i) }
        for op in ["BDC", "DP"] { CGPDFOperatorTableSetCallback(t, op) { s, i in PageProbe.marked(s, i) } }
        return t
    }()
}
