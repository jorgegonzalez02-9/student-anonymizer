import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import Vision

/// Lee el texto de PDF e imágenes (con el reconocimiento de texto de macOS, sin internet).
public enum DocumentScanner {
    public struct Page: Sendable {
        /// Texto dibujado en la página, o algo que va aparte: el contenido de un campo de formulario, una de
        /// sus opciones o un marcador.
        enum Kind: Hashable, Sendable {
            case text
            case field(String)
            case option(String, Int)
            case bookmark(Int)
        }

        var kind = Kind.text
        /// Página del PDF o imagen del archivo, empezando en 0.
        public let number: Int
        public let place: String
        /// Leído de la imagen, no del texto del PDF.
        public let recognized: Bool
        /// Puede traer erratas de lectura (también el texto que un escáner guardó en el PDF).
        var fuzzy = false
        let placed: PlacedText
        public var text: String { placed.text }
    }

    public struct Result: Sendable {
        public var pages: [Page] = []
        /// Número de páginas o imágenes.
        public var count = 0
        /// No se ha podido leer entero (PDF con contraseña, demasiadas páginas escaneadas…).
        public var incomplete: String?
        /// Lleva algo más que texto a la vista: imágenes (debajo de algo dibujado encima puede haber cualquier cosa),
        /// partes recortadas, capas, texto tapado… Solo se copian los píxeles y el texto que se ve.
        var hidden = false
        /// Textos que no se ven (descripciones alternativas).
        var hiddenTexts: [String] = []
        /// Páginas cuyo texto está mal codificado: solo vale lo leído de la imagen.
        var garbled = Set<Int>()
        /// Cosas que no pasan a la copia y conviene saber.
        var warnings: [String] = []
        public var usedOCR: Bool { pages.contains(where: \.recognized) }
    }

    public static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]
    static let maxOCRPages = 300
    static let maxFrames = 60
    /// Con más trazos curvos que estos, puede haber letras convertidas en dibujo.
    static let manyCurves = 300

    private static let lock = NSLock()
    private static var cache: [String: Result] = [:]

    /// Olvida los textos leídos (al bloquear la bóveda).
    public static func clearCache() { lock.withLock { cache = [:] } }

    public static func read(_ url: URL, progress: (String) throws -> Void = { _ in }) throws -> Result {
        try read(try Data(contentsOf: url, options: .mappedIfSafe), pdf: url.pathExtension.lowercased() == "pdf", progress: progress)
    }

    /// `upright`: aplica el giro que la foto lleva anotado.
    static func read(_ data: Data, pdf: Bool, upright: Bool = true, progress: (String) throws -> Void = { _ in }) throws -> Result {
        // Por contenido: el mismo archivo no se vuelve a leer aunque cambie de sitio.
        let key = (pdf ? "p" : upright ? "i" : "r") + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let hit = lock.withLock({ cache[key] }) { return hit }
        let r = pdf ? try readPDF(data, progress) : try readImage(data, upright, progress)
        // Lo que no se ha podido leer entero se vuelve a intentar la próxima vez.
        if r.incomplete == nil { lock.withLock { cache[key] = r } }
        return r
    }

    private static func readPDF(_ data: Data, _ progress: (String) throws -> Void) throws -> Result {
        var res = Result()
        let pdf: PDFDocument, drawn: PDFDocument
        // Con capas, al redibujar saldrían también las ocultas: solo se lee lo que se ve.
        let layers: Bool
        let interactive: Interactive
        do {
            pdf = try PDFFile.open(data)
            // Los campos y los enlaces se leen aparte y no se dibujan: en la copia se vuelven a poner encima.
            interactive = Interactive.take(from: pdf)
            layers = PDFFile.hasLayers(pdf)
            drawn = layers ? pdf : try PDFFile.redrawn(pdf)
        } catch {
            res.incomplete = error.localizedDescription
            return res
        }
        res.count = pdf.pageCount
        res.hidden = layers
        if PDFFile.hasAttachments(pdf) { res.warnings.append(tr("Llevaba archivos adjuntos dentro: no se copian.")) }
        var ocr = 0
        var comments = 0
        for i in 0..<pdf.pageCount {
            let place = tr("página %d", i + 1)
            try progress(place)
            autoreleasepool {
                guard let page = pdf.page(at: i), let shown = drawn.page(at: i), let ref = page.pageRef else {
                    res.incomplete = tr("una página no se ha podido leer")
                    return
                }
                let probe = PageProbe(ref)
                let crop = page.bounds(for: .cropBox), media = page.bounds(for: .mediaBox)
                let notes = Set(page.annotations.compactMap(\.type)).subtracting(["Link", "Popup", "Widget"])
                // Lo que queda fuera del recorte sigue dentro del archivo.
                if !crop.insetBy(dx: -1, dy: -1).contains(media) || probe.images || probe.extras || probe.curves > manyCurves || !notes.isEmpty { res.hidden = true }
                res.hiddenTexts += probe.hiddenTexts

                let text = layers ? PlacedText() : PDFFile.text(shown)
                let bad = PDFFile.looksGarbled(text.text)
                if bad { res.garbled.insert(i) }
                if !text.text.isEmpty { res.pages.append(Page(number: i, place: place, recognized: false, fuzzy: probe.images, placed: text)) }
                // Palabras que no se ven: tapadas con un rectángulo, del color del fondo…
                let words = text.words.filter { $0.range.length >= 3 }
                if !words.isEmpty, let small = PDFFile.image(page, scale: 1, maxSide: 1200), let ink = InkMap(small), words.contains(where: { !ink.shows($0.box) }) { res.hidden = true }
                comments += page.annotations.filter { !["FreeText", "Widget", "Link"].contains($0.type ?? "") && !($0.contents ?? "").isEmpty }.count
                // Escaneos, fotos, dibujos, sellos o notas a mano: el texto del PDF no lo dice todo.
                let drawn = !notes.subtracting(["FreeText"]).isEmpty
                guard layers || bad || probe.images || drawn || probe.curves > manyCurves || text.text.filter(\.isLetter).count < 40 else { return }
                guard ocr < maxOCRPages else {
                    res.incomplete = tr("tiene demasiadas páginas escaneadas")
                    return
                }
                ocr += 1
                guard let img = PDFFile.image(page, scale: 200 / 72, maxSide: 2400), let t = recognize(img) else {
                    res.incomplete = tr("una página no se ha podido leer")
                    return
                }
                if !t.text.isEmpty { res.pages.append(Page(number: i, place: place, recognized: true, fuzzy: true, placed: t)) }
            }
        }
        if comments > 0 { res.warnings.append(tr("Llevaba comentarios (%d): no se copian.", comments)) }
        for f in interactive.fields where f.kind == .text || f.kind == .choice {
            let place = tr("página %d", f.page + 1) + ", " + tr("campo «%@»", f.name)
            if !f.value.isEmpty { res.pages.append(Page(kind: .field(f.id), number: f.page, place: place, recognized: false, placed: PlacedText(text: f.value, words: []))) }
            for (k, o) in f.options.enumerated() where !o.isEmpty {
                res.pages.append(Page(kind: .option(f.id, k), number: f.page, place: place, recognized: false, placed: PlacedText(text: o, words: [])))
            }
        }
        for (k, l) in interactive.labels.enumerated() where !l.isEmpty {
            res.pages.append(Page(kind: .bookmark(k), number: -1, place: tr("marcadores"), recognized: false, placed: PlacedText(text: l, words: [])))
        }
        return res
    }

    private static func readImage(_ data: Data, _ upright: Bool, _ progress: (String) throws -> Void) throws -> Result {
        var res = Result()
        guard let src = ImageFile.open(data) else {
            res.incomplete = tr("no se puede abrir")
            return res
        }
        let list = ImageFile.indices(src)
        res.count = list.count
        if list.count > maxFrames { res.incomplete = tr("contiene demasiadas imágenes") }
        for (k, i) in list.prefix(maxFrames).enumerated() {
            let place = list.count > 1 ? tr("imagen %d", k + 1) : tr("imagen")
            try progress(place)
            autoreleasepool {
                guard let img = ImageFile.frame(src, i, maxSide: 4000, upright: upright) else {
                    res.incomplete = tr("no se puede leer")
                    return
                }
                // Iconos y adornos: no cabe texto.
                if min(img.width, img.height) < 12 { return }
                guard let t = recognize(img) else {
                    res.incomplete = tr("no se puede leer")
                    return
                }
                if !t.text.isEmpty { res.pages.append(Page(number: k, place: place, recognized: true, fuzzy: true, placed: t)) }
            }
        }
        return res
    }

    /// Texto de una imagen, con la caja de cada palabra. Entiende también las páginas giradas.
    static func recognize(_ image: CGImage) -> PlacedText? {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        if let supported = try? req.supportedRecognitionLanguages() {
            let use = ["es-ES", "en-US"].filter { supported.contains($0) }
            if !use.isEmpty { req.recognitionLanguages = use }
        }
        do {
            try VNImageRequestHandler(cgImage: onWhite(image)).perform([req])
        } catch {
            return nil
        }
        var out = PlacedText()
        for o in byRows(req.results ?? [], CGFloat(image.width), CGFloat(image.height)) {
            guard let c = o.topCandidates(1).first else { continue }
            let ns = c.string as NSString
            let words = spaced.matches(in: c.string, range: NSRange(location: 0, length: ns.length)).map { m -> PlacedText.Word in
                let box = Range(m.range, in: c.string).flatMap { try? c.boundingBox(for: $0) }?.boundingBox
                // Sin caja propia, la del renglón entero: tapar de más es lo seguro.
                return .init(range: m.range, box: box.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? o.boundingBox)
            }
            out.add(line: c.string, words: words)
        }
        return out
    }

    /// Por filas, de arriba abajo y en el sentido de la lectura: así una tabla no sale por columnas.
    /// Vale para páginas torcidas o giradas.
    private static func byRows(_ list: [VNRecognizedTextObservation], _ w: CGFloat, _ h: CGFloat) -> [VNRecognizedTextObservation] {
        guard list.count > 2 else { return list }
        struct Item { let o: VNRecognizedTextObservation; let x: CGFloat; let y: CGFloat; let width: CGFloat; let height: CGFloat; let dx: CGFloat; let dy: CGFloat }
        let items = list.map { o -> Item in
            func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: p.y * h) }
            let a = px(o.topLeft), b = px(o.topRight), c = px(o.bottomLeft), d = px(o.bottomRight)
            return Item(o: o, x: (a.x + b.x + c.x + d.x) / 4, y: (a.y + b.y + c.y + d.y) / 4, width: hypot(b.x - a.x, b.y - a.y), height: hypot(a.x - c.x, a.y - c.y),
                        dx: b.x - a.x, dy: b.y - a.y)
        }
        let height = max(4, items.map(\.height).sorted()[items.count / 2])
        // Hacia dónde se lee: de frente, de lado o del revés.
        let turn = (atan2(items.map(\.dy).reduce(0, +), items.map(\.dx).reduce(0, +)) / (.pi / 2)).rounded() * (.pi / 2)
        func along(_ i: Item, _ t: CGFloat) -> CGFloat { i.x * cos(t) + i.y * sin(t) }
        func down(_ i: Item, _ t: CGFloat) -> CGFloat { i.x * sin(t) - i.y * cos(t) }
        // Inclinación: la que junta más textos en las mismas filas.
        func score(_ t: CGFloat) -> Int {
            let bin = height * 0.35
            return [0, bin / 2].map { offset -> Int in
                var count: [Int: Int] = [:]
                for i in items { count[Int(((down(i, t) + offset) / bin).rounded(.down)), default: 0] += 1 }
                return count.values.reduce(0) { $0 + $1 * $1 }
            }.max()!
        }
        var angle = turn
        var best = Double(score(turn)) * 1.25
        for step in stride(from: 0.25, through: 6, by: 0.25) {
            for t in [turn + step * .pi / 180, turn - step * .pi / 180] where Double(score(t)) > best {
                best = Double(score(t))
                angle = t
            }
        }
        var rows: [[Item]] = []
        var level: CGFloat = 0
        for i in items.sorted(by: { down($0, angle) < down($1, angle) }) {
            let d = down(i, angle)
            if !rows.isEmpty, d - level < 0.55 * height {
                rows[rows.count - 1].append(i)
                level += (d - level) / CGFloat(rows[rows.count - 1].count)
            } else {
                rows.append([i])
                level = d
            }
        }
        // Texto a dos columnas: por filas se mezclarían.
        let side = abs(cos(turn)) > 0.5 ? w : h
        let pairs = rows.filter { $0.count == 2 && $0.allSatisfy { $0.width > side * 0.28 } }.count
        if pairs >= 4, pairs * 2 >= rows.count { return list }
        return rows.flatMap { $0.sorted { along($0, angle) < along($1, angle) } }.map(\.o)
    }

    private static let spaced = try! NSRegularExpression(pattern: "\\S+")

    /// Letras negras sobre fondo transparente no se leen: se pone fondo blanco.
    private static func onWhite(_ img: CGImage) -> CGImage {
        guard ![.none, .noneSkipLast, .noneSkipFirst].contains(img.alphaInfo), let c = ImageFile.canvas(img.width, img.height, opaque: true) else { return img }
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return c.makeImage() ?? img
    }
}
