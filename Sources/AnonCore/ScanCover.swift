import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit

/// Un recuadro dibujado a mano para tapar lo que la app no ve (por ejemplo, un nombre escrito a mano).
public struct CoverBox: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// En proporción a la página (de 0 a 1), con el origen abajo a la izquierda.
    public var rect: CGRect
    /// Lo que se escribe encima: nada, una máscara o el código de un alumno.
    public var label: String

    public init(rect: CGRect, label: String = "") {
        id = UUID()
        self.rect = rect
        self.label = label
    }
}

/// Tapa nombres en PDF e imágenes. A la copia solo pasan los píxeles ya tapados y el texto ya
/// sustituido: debajo del recuadro no queda nada.
enum ScanCover {
    struct Mark {
        let rect: CGRect
        let label: String
        /// Recuadro sin texto detrás (dibujado a mano o añadido al comprobar).
        var loose = false
    }

    struct Layer {
        let text: PlacedText
        let recognized: Bool
        var swaps: [(range: NSRange, label: String)] = []
    }

    /// Lo que hay que tapar, página a página.
    struct Plan {
        var marks: [Int: [Mark]] = [:]
        var layers: [Int: [Layer]] = [:]
        /// Páginas con algún nombre que no se ha podido situar: se comprueban enteras.
        var check = Set<Int>()
        /// Hay nombres en textos que no se ven.
        var hidden = false
        /// Nombres y datos que se tapan.
        var count = 0
        /// «página 2: María López, 612 34 56 78».
        var places: [String] = []
        /// Se ha encontrado algo, aunque la decisión sea dejarlo.
        var found = false
        /// Contenido de los campos, sus opciones y los marcadores, ya cambiado.
        var texts: [DocumentScanner.Page.Kind: String] = [:]
        /// Hay algo que tapar dibujado en las páginas (no solo en los campos o los marcadores).
        var pagesCovered: Bool { !marks.isEmpty }
    }

    /// `name`: cómo llamar a una imagen que va dentro de otro documento.
    static func plan(_ res: DocumentScanner.Result, _ redactor: Redactor, name: String? = nil) -> Plan {
        var plan = Plan()
        var lines: [String: [String]] = [:]
        var order: [String] = []
        for p in res.pages {
            let place = name.map { res.count > 1 ? $0 + ", " + p.place : $0 } ?? p.place
            let before = redactor.findings.count
            let m = redactor.at(place).matches(in: p.text, recognized: p.fuzzy)
            if p.kind != .text {
                var t = p.text
                for x in m.reversed() { t.replaceSubrange(x.range, with: x.replacement) }
                plan.texts[p.kind] = t
            }
            var layer = Layer(text: p.placed, recognized: p.recognized)
            for x in m where p.kind == .text {
                let r = NSRange(x.range, in: p.text)
                layer.swaps.append((r, x.replacement))
                if let boxes = p.placed.boxes(for: r) {
                    for (k, b) in boxes.enumerated() {
                        // El mismo nombre leído dos veces (del texto del PDF y de la imagen): un solo recuadro.
                        if let j = plan.marks[p.number]?.firstIndex(where: { Self.same($0.rect, b) }) {
                            let m = plan.marks[p.number]![j]
                            plan.marks[p.number]![j] = Mark(rect: m.rect.union(b), label: m.label.isEmpty ? (k == 0 ? x.replacement : "") : m.label, loose: m.loose)
                        } else {
                            plan.marks[p.number, default: []].append(Mark(rect: b, label: k == 0 ? x.replacement : ""))
                        }
                    }
                } else {
                    plan.check.insert(p.number)
                }
            }
            if p.kind == .text { plan.layers[p.number, default: []].append(layer) }
            plan.count += m.count
            let words = m.map { String(p.text[$0.range]) } + redactor.findings[before...].map(\.word)
            guard !words.isEmpty else { continue }
            plan.found = true
            if lines[place] == nil { order.append(place) }
            for w in words.map({ $0.replacingOccurrences(of: "\n", with: " ") }) where !lines[place, default: []].contains(w) { lines[place, default: []].append(w) }
        }
        plan.places = order.map { $0 + ": " + lines[$0]!.prefix(5).joined(separator: ", ") + (lines[$0]!.count > 5 ? "…" : "") }
        plan.hidden = res.hiddenTexts.contains { !redactor.leftovers(in: $0).isEmpty || !redactor.quiet($0).clean }
        return plan
    }

    /// Dos cajas que son la misma cosa: se solapan en más de la mitad de la pequeña.
    static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull else { return false }
        return i.width * i.height > 0.5 * min(a.width * a.height, b.width * b.height)
    }

    // MARK: - PDF

    static func writePDF(_ data: Data, to dst: URL, result res: DocumentScanner.Result, plan: Plan, manual: [Int: [CoverBox]] = [:],
                         checker: Redactor, sealer: BackupSealer? = nil, progress: (String) throws -> Void = { _ in }) throws {
        let pdf = try PDFFile.open(data)
        // Enlaces, campos y marcadores no se dibujan: se ponen encima al final, con los nombres cambiados.
        let original = Interactive.take(from: pdf)
        guard let ctx = CGContext(dst as CFURL, mediaBox: nil, nil) else { throw AnonError.invalidFile(tr("no se ha podido guardar el PDF")) }
        let manualCount = manual.values.reduce(0) { $0 + $1.count }
        // Si hay algo que tapar o algo escondido, se convierte el documento entero: las páginas comparten recursos por dentro.
        let flat = plan.pagesCovered || plan.hidden || res.hidden || manualCount > 0 || !plan.check.isEmpty
        var backup = CoverBackup()
        var covered: [Int: [CGRect]] = [:]
        do {
            for i in 0..<pdf.pageCount {
                try progress(tr("página %d", i + 1))
                try autoreleasepool {
                    guard let page = pdf.page(at: i) else { throw AnonError.invalidFile(tr("una página no se ha podido leer")) }
                    guard flat else { return PDFFile.draw(page, in: ctx) }
                    guard let img = PDFFile.image(page, scale: 200 / 72, maxSide: 2400) else { throw AnonError.invalidFile(tr("una página no se ha podido leer")) }
                    var marks = (plan.marks[i] ?? []) + (manual[i] ?? []).map { Mark(rect: $0.rect, label: $0.label, loose: true) }
                    let shown = try cover(img, &marks, whole: plan.check.contains(i), checker)
                    covered[i] = marks.map(\.rect)
                    guard let small = ImageFile.compact(shown) else { throw AnonError.invalidFile(tr("no se ha podido guardar el PDF")) }
                    var box = CGRect(origin: .zero, size: PDFFile.size(page))
                    ctx.beginPage(mediaBox: &box)
                    // El texto va debajo de la imagen: no se ve, pero se puede buscar y la IA lo lee.
                    let text = layers(plan.layers[i] ?? [], garbled: res.garbled.contains(i))
                    drawText(text, marks, InkMap(img), box.size, ctx)
                    ctx.draw(small, in: box)
                    ctx.endPage()
                    if sealer != nil, !marks.isEmpty {
                        backup.pages.append(.init(number: i, patches: patches(img, marks), lines: text.flatMap { l in
                            l.text.lines.map { line in
                                CoverBackup.Line(text: (l.text.text as NSString).substring(with: line.range), x: line.box.minX, y: line.box.minY, w: line.box.width, h: line.box.height)
                            }
                        }))
                    }
                }
            }
        } catch {
            ctx.closePDF()
            throw error
        }
        let shown = redacted(original, plan, covered, checker)
        if let sealer, !backup.pages.isEmpty || shown != original {
            backup.interactive = original
            ctx.addDocumentMetadata(CoverBackup.xmp(try backup.sealed(sealer)) as CFData)
        }
        ctx.closePDF()
        try shown.restore(into: dst)
        try verifyText(dst, checker)
    }

    /// Enlaces, campos y marcadores tal como pasan a la copia.
    static func redacted(_ inter: Interactive, _ plan: Plan, _ covered: [Int: [CGRect]], _ checker: Redactor) -> Interactive {
        var out = inter
        out.fields = inter.fields.enumerated().map { k, f in
            var g = f
            g.value = plan.texts[.field(f.id)] ?? f.value
            g.options = f.options.enumerated().map { plan.texts[.option(f.id, $0)] ?? $1 }
            // El nombre del campo no se ve, pero viaja con él.
            let q = checker.quiet(f.name)
            if q.changed || !q.clean { g.name = "campo\(k + 1)" }
            return g
        }
        out.links = inter.links.filter { l in
            if let u = l.url {
                let d = u.removingPercentEncoding ?? u
                let scheme = d.lowercased()
                if scheme.hasPrefix("mailto:") || scheme.hasPrefix("tel:") || scheme.hasPrefix("sms:") { return false }
                let q = checker.quiet(d)
                if q.changed || !q.clean { return false }
            }
            // Un enlace encima de algo tapado llevaba a esa persona.
            return !(covered[l.page] ?? []).contains { $0.intersects(l.box.rect) }
        }
        out.outline = inter.relabeled { k, label in plan.texts[.bookmark(k)] ?? label }
        return out
    }

    /// Última comprobación sobre el PDF ya escrito: el texto, los campos y los marcadores.
    private static func verifyText(_ url: URL, _ checker: Redactor) throws {
        guard let out = PDFDocument(url: url) else { throw AnonError.invalidFile(tr("no se ha podido guardar el PDF")) }
        for i in 0..<out.pageCount {
            guard let p = out.page(at: i) else { continue }
            let texts = [p.string ?? ""] + p.annotations.flatMap { [$0.widgetStringValue ?? "", $0.fieldName ?? ""] + ($0.choices ?? []) }
            if texts.contains(where: { !checker.leftovers(in: $0).isEmpty }) {
                throw AnonError.invalidFile(tr("la verificación final ha encontrado nombres en: %@", tr("página %d", i + 1)))
            }
        }
        if Interactive.take(from: out).labels.contains(where: { !checker.leftovers(in: $0).isEmpty }) {
            throw AnonError.invalidFile(tr("la verificación final ha encontrado nombres en: %@", tr("marcadores")))
        }
    }

    /// Texto que se conserva: el del PDF, y lo leído de las imágenes que no esté ya en él.
    static func layers(_ all: [Layer], garbled: Bool) -> [Layer] {
        let own = garbled ? [] : all.filter { !$0.recognized }
        let boxes = own.flatMap { $0.text.words.map(\.box) }.filter { $0.width > 0 }
        return own + all.filter(\.recognized).map { l in
            guard !boxes.isEmpty else { return l }
            // Quita los renglones repetidos.
            var out = Layer(text: PlacedText(), recognized: true)
            let ns = l.text.text as NSString
            for line in l.text.lines {
                let words = l.text.words.filter { NSLocationInRange($0.range.location, line.range) }
                let repeated = words.filter { w in boxes.contains { $0.insetBy(dx: -0.002, dy: -0.002).contains(CGPoint(x: w.box.midX, y: w.box.midY)) } }.count
                if repeated * 2 >= words.count { continue }
                let base = (out.text.text as NSString).length + (out.text.text.isEmpty ? 0 : 1)
                var t = out.text
                t.add(line: ns.substring(with: line.range), words: words.map { .init(range: NSRange(location: $0.range.location - line.range.location, length: $0.range.length), box: $0.box) })
                var swaps = out.swaps
                for s in l.swaps {
                    let x = NSIntersectionRange(s.range, line.range)
                    if x.length > 0 { swaps.append((NSRange(location: base + x.location - line.range.location, length: x.length), s.range.location >= line.range.location ? s.label : "")) }
                }
                out = Layer(text: t, recognized: true, swaps: swaps)
            }
            return out
        }
    }

    static func drawText(_ layers: [Layer], _ marks: [Mark], _ ink: InkMap?, _ size: CGSize, _ ctx: CGContext) {
        let loose = marks.filter(\.loose)
        for l in layers {
            let ns = l.text.text as NSString
            var swaps = l.swaps
            // Palabras que quedan debajo de cualquier recuadro, fuera de la página o que no se ven, y no se han sustituido ya.
            for w in l.text.words where (isGone(w.box, marks) || (!l.recognized && ink?.shows(w.box, contrast: w.range.length >= 3 ? 30 : 10) == false)) && !swaps.contains(where: { NSIntersectionRange($0.range, w.range).length > 0 }) {
                swaps.append((w.range, ""))
            }
            swaps.sort { $0.range.location < $1.range.location }
            for line in l.text.lines {
                var out = ""
                var pos = line.range.location
                let end = line.range.location + line.range.length
                for s in swaps {
                    let x = NSIntersectionRange(s.range, line.range)
                    guard x.length > 0, x.location >= pos else { continue }
                    out += ns.substring(with: NSRange(location: pos, length: x.location - pos))
                    // Un nombre partido en dos renglones deja el código en el primero.
                    if s.range.location >= line.range.location { out += s.label }
                    pos = x.location + x.length
                }
                if pos < end { out += ns.substring(with: NSRange(location: pos, length: end - pos)) }
                drawInvisible(out, line.box, size, ctx)
            }
        }
        for m in loose where !m.label.isEmpty { drawInvisible(m.label, m.rect, size, ctx) }
    }

    private static func isGone(_ box: CGRect, _ marks: [Mark]) -> Bool {
        let c = CGPoint(x: box.midX, y: box.midY)
        return !CGRect(x: 0, y: 0, width: 1, height: 1).contains(c) || marks.contains { $0.rect.contains(c) }
    }

    static func drawInvisible(_ text: String, _ r: CGRect, _ size: CGSize, _ ctx: CGContext) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let box = CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)
        guard !t.isEmpty, box.width > 0.1, box.height > 0.1 else { return }
        let upright = t.count > 2 && box.height > box.width * 2
        let (long, short) = upright ? (box.height, box.width) : (box.width, box.height)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, max(1, short * 0.8), nil)]))
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        guard w > 0 else { return }
        ctx.saveGState()
        ctx.setTextDrawingMode(.invisible)
        if upright {
            ctx.translateBy(x: box.minX + short * 0.2, y: box.maxY)
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: box.minX, y: box.minY + short * 0.2)
        }
        ctx.scaleBy(x: min(20, max(0.05, long / w)), y: 1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - Imágenes

    static func writeImage(_ data: Data, ext: String, to dst: URL, plan: Plan, manual: [Int: [CoverBox]] = [:], upright: Bool = true,
                           checker: Redactor, sealer: BackupSealer? = nil) throws {
        var backup = CoverBackup()
        try ImageFile.rewrite(data, ext: ext, to: dst, upright: upright, edit: { k, img in
            var marks = (plan.marks[k] ?? []) + (manual[k] ?? []).map { Mark(rect: $0.rect, label: $0.label, loose: true) }
            let out = try cover(img, &marks, whole: plan.check.contains(k), checker)
            if sealer != nil, !marks.isEmpty { backup.pages.append(.init(number: k, patches: patches(img, marks))) }
            return out
        }, metadata: {
            guard let sealer, !backup.isEmpty else { return nil }
            return CoverBackup.metadata(try backup.sealed(sealer))
        })
    }

    /// Lo que había debajo de cada recuadro, para volver a ponerlo al revelar.
    static func patches(_ img: CGImage, _ marks: [Mark]) -> [CoverBackup.Patch] {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        return marks.compactMap { m in
            // Un poco más que lo pintado, por el borde suavizado.
            let r = painted(m, w, h).insetBy(dx: -1, dy: -1).integral.intersection(bounds)
            guard !r.isNull, r.width > 0, r.height > 0,
                  let part = img.cropping(to: CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)), let data = ImageFile.encode(part) else { return nil }
            return CoverBackup.Patch(x: r.minX / w, y: r.minY / h, w: r.width / w, h: r.height / h, image: data)
        }
    }

    /// Vuelve a poner lo que había debajo de los recuadros.
    static func paste(_ patches: [CoverBackup.Patch], onto img: CGImage) -> CGImage? {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        guard let c = ImageFile.canvas(img.width, img.height, opaque: [.none, .noneSkipLast, .noneSkipFirst].contains(img.alphaInfo)) else { return nil }
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        for p in patches {
            guard let s = CGImageSourceCreateWithData(p.image as CFData, nil), let part = CGImageSourceCreateImageAtIndex(s, 0, nil) else { continue }
            c.draw(part, in: CGRect(x: p.x * w, y: p.y * h, width: p.w * w, height: p.h * h))
        }
        return c.makeImage()
    }

    // MARK: - Tapar y comprobar

    /// Tapa y vuelve a leer lo tapado. Si algo asoma, lo tapa también; si no hay manera, falla.
    static func cover(_ image: CGImage, _ marks: inout [Mark], whole: Bool, _ checker: Redactor) throws -> CGImage {
        guard var out = draw(image, marks) else { throw AnonError.invalidFile(tr("no se puede leer")) }
        var pending = marks.map(\.rect)
        var all = whole
        for _ in 0..<4 {
            if pending.isEmpty && !all { return out }
            let extra = visible(out, around: all ? nil : pending, checker)
            if extra.isEmpty { return out }
            marks += extra
            guard let again = draw(image, marks) else { throw AnonError.invalidFile(tr("no se puede leer")) }
            out = again
            pending = extra.map(\.rect)
            all = false
        }
        throw AnonError.invalidFile(tr("no se ha podido tapar del todo un nombre"))
    }

    /// Nombres que todavía se leen en las franjas donde se ha tapado algo.
    private static func visible(_ img: CGImage, around rects: [CGRect]?, _ checker: Redactor) -> [Mark] {
        var bands = [CGRect(x: 0, y: 0, width: 1, height: 1)]
        if let rects {
            bands = []
            for r in rects.sorted(by: { $0.minY < $1.minY }) {
                // Con margen para que los renglones vecinos salgan enteros.
                let m = max(r.height, 0.012)
                let b = CGRect(x: 0, y: max(0, r.minY - m), width: 1, height: min(1, r.maxY + m) - max(0, r.minY - m))
                if let last = bands.last, last.maxY >= b.minY { bands[bands.count - 1] = last.union(b) } else { bands.append(b) }
            }
        }
        var out: [Mark] = []
        for b in bands {
            let h = CGFloat(img.height)
            let px = CGRect(x: 0, y: ((1 - b.maxY) * h).rounded(.down), width: CGFloat(img.width), height: (b.height * h).rounded(.up))
                .intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
            guard px.height >= 8, let part = img.cropping(to: px), let t = DocumentScanner.recognize(part) else { continue }
            let y0 = 1 - px.maxY / h, k = px.height / h
            for s in checker.leftovers(in: t.text) {
                for r in t.boxes(for: NSRange(s.range, in: t.text)) ?? [] {
                    out.append(Mark(rect: CGRect(x: r.minX, y: y0 + r.minY * k, width: r.width, height: r.height * k), label: s.replacement, loose: true))
                }
            }
        }
        return out
    }

    static func draw(_ image: CGImage, _ marks: [Mark]) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let opaque = [.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo)
        guard let c = ImageFile.canvas(image.width, image.height, opaque: opaque) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for m in marks { draw(m, c, w, h) }
        return c.makeImage()
    }

    /// Lo que se pinta de un recuadro, en píxeles: un poco más que el texto, por las tildes y los rabillos de las letras.
    static func painted(_ m: Mark, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        let raw = CGRect(x: m.rect.minX * w, y: m.rect.minY * h, width: m.rect.width * w, height: m.rect.height * h)
        let pad = m.loose ? 0 : min(raw.width, raw.height) * 0.18 + 1
        return raw.insetBy(dx: -pad, dy: -pad).integral
    }

    private static func draw(_ m: Mark, _ c: CGContext, _ w: CGFloat, _ h: CGFloat) {
        let r = painted(m, w, h)
        c.saveGState()
        c.clip(to: r)
        // Una mano sin etiqueta se tapa en negro; lo demás, en blanco con su código.
        let blank = m.label.isEmpty && m.loose
        c.setFillColor(gray: blank ? 0 : 1, alpha: 1)
        c.fill(r)
        if !blank {
            c.setStrokeColor(gray: 0.6, alpha: 1)
            c.setLineWidth(max(1, min(r.width, r.height) * 0.04))
            c.stroke(r)
        }
        if !m.label.isEmpty {
            let upright = r.height > r.width * 2
            let (long, short) = upright ? (r.height, r.width) : (r.width, r.height)
            var size = min(short * 0.72, 160)
            func line(_ s: CGFloat) -> (CTLine, CGFloat) {
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: m.label, attributes: [
                    .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, s, nil),
                    .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
                ]))
                return (l, CTLineGetTypographicBounds(l, nil, nil, nil))
            }
            var (l, width) = line(size)
            // Si no cabe, primero se estrecha y después se hace más pequeño.
            let room = long * 0.94
            if width * 0.6 > room {
                size *= room / (width * 0.6)
                (l, width) = line(max(1, size))
            }
            let sx = min(1, room / max(1, width))
            c.translateBy(x: r.midX, y: r.midY)
            if upright { c.rotate(by: -.pi / 2) }
            c.scaleBy(x: sx, y: 1)
            c.textMatrix = .identity
            c.textPosition = CGPoint(x: -width / 2, y: -size * 0.35)
            CTLineDraw(l, c)
        }
        c.restoreGState()
    }
}
