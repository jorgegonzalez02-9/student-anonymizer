import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Revela PDF e imágenes. Si traen dentro, cifrado, lo que se tapó, lo vuelve a poner tal cual era; si no
/// (por ejemplo, un PDF que ha escrito la IA), pone el nombre encima de cada código.
enum ScanReveal {
    struct Outcome {
        var count = 0
        /// Se ha vuelto a poner lo tapado desde el respaldo cifrado.
        var restored = false
        /// Trae respaldo, pero no se puede abrir con esta bóveda: hace falta la contraseña de entonces.
        var unreadable = false
        var foreign = false
    }

    static func reveal(_ src: URL, to dst: URL?, vault: Vault, replacer: CodeReplacer, otherPassword: String?) throws -> Outcome {
        let data = try Data(contentsOf: src, options: .mappedIfSafe)
        let pdf = src.pathExtension.lowercased() == "pdf"
        let found: (header: String, token: String)?
        if pdf { found = (try? PDFFile.open(data)).flatMap { CoverBackup.find(in: $0) } } else { found = ImageFile.open(data).flatMap { CoverBackup.find(in: $0) } }
        let backup = found.flatMap { CoverBackup.open($0, vault: vault, otherPassword: otherPassword) }
        var out = Outcome()
        out.unreadable = found != nil && backup == nil
        out.foreign = found.map { !vault.ownsBackup(header: $0.header) } ?? false
        out.restored = backup != nil
        guard let dst else { return out }
        // Con un respaldo ajeno que no se puede leer no se pone ningún nombre: podrían ser de otros alumnos.
        let names = out.unreadable || out.foreign ? nil : replacer
        if out.unreadable {
            try FileManager.default.copyItem(at: src, to: dst)
            return out
        }
        out.count = pdf ? try revealPDF(data, dst, backup, names) : try revealImage(data, src.pathExtension, dst, backup, names)
        return out
    }

    // MARK: - PDF

    private static func revealPDF(_ data: Data, _ dst: URL, _ backup: CoverBackup?, _ replacer: CodeReplacer?) throws -> Int {
        let pdf = try PDFFile.open(data)
        let current = Interactive.take(from: pdf)
        let drawn = try PDFFile.redrawn(pdf)
        guard let ctx = CGContext(dst as CFURL, mediaBox: nil, nil) else { throw AnonError.invalidFile(tr("no se ha podido guardar el PDF")) }
        var count = 0
        for i in 0..<pdf.pageCount {
            try autoreleasepool {
                guard let page = pdf.page(at: i), let shown = drawn.page(at: i) else { throw AnonError.invalidFile(tr("una página no se ha podido leer")) }
                var box = CGRect(origin: .zero, size: PDFFile.size(page))
                if let bp = backup?.pages.first(where: { $0.number == i }), let img = PDFFile.image(page, scale: 200 / 72, maxSide: 2400),
                   let restored = ScanCover.paste(bp.patches, onto: img), let small = ImageFile.compact(restored) {
                    // Tal como era: lo que había debajo de cada recuadro y el texto de antes.
                    ctx.beginPage(mediaBox: &box)
                    for l in bp.lines ?? [] { ScanCover.drawInvisible(l.text, CGRect(x: l.x, y: l.y, width: l.w, height: l.h), box.size, ctx) }
                    ctx.draw(small, in: box)
                    ctx.endPage()
                    count += bp.patches.count
                    return
                }
                guard let replacer else { return PDFFile.draw(page, in: ctx) }
                let probe = page.pageRef.map(PageProbe.init)
                let text = PDFFile.text(shown)
                var layers = [ScanCover.Layer(text: text, recognized: false)]
                var marks: [ScanCover.Mark] = []
                func collect(_ k: Int) {
                    let t = layers[k].text
                    for m in replacer.matches(in: t.text) {
                        let r = NSRange(m.range, in: t.text)
                        layers[k].swaps.append((r, m.replacement))
                        for (n, b) in (t.boxes(for: r) ?? []).enumerated() where !marks.contains(where: { $0.rect.intersects(b) }) {
                            marks.append(ScanCover.Mark(rect: b, label: n == 0 ? m.replacement : ""))
                        }
                    }
                }
                collect(0)
                // Escaneos, o los PDF que tapó la app sin guardar el respaldo: los códigos están dibujados.
                let raster = probe?.images == true || !text.text.contains(where: \.isLetter)
                var img: CGImage?
                if raster, let i = PDFFile.image(page, scale: 200 / 72, maxSide: 2400) {
                    img = i
                    if let t = DocumentScanner.recognize(i), !t.text.isEmpty {
                        layers.append(ScanCover.Layer(text: t, recognized: true))
                        collect(layers.count - 1)
                    }
                }
                count += marks.filter { !$0.label.isEmpty }.count
                guard !marks.isEmpty else { return PDFFile.draw(page, in: ctx) }
                ctx.beginPage(mediaBox: &box)
                if let img, let ink = Raster(img) {
                    // En un PDF tapado por la app, el código va en un recuadro más grande: el nombre lo tapa entero.
                    marks = marks.map { ScanCover.Mark(rect: ink.box(around: $0.rect), label: $0.label, loose: true) }
                }
                if let img, let painted = ScanCover.draw(img, marks), let small = ImageFile.compact(painted) {
                    ScanCover.drawText(ScanCover.layers(layers, garbled: false), [], nil, box.size, ctx)
                    ctx.draw(small, in: box)
                } else {
                    // Un PDF de texto sigue siendo texto: el nombre se escribe encima del código.
                    page.draw(with: .cropBox, to: ctx)
                    for m in marks where !m.label.isEmpty { overlay(m, box.size, ctx) }
                }
                ctx.endPage()
            }
        }
        ctx.closePDF()
        var inter = backup?.interactive ?? current
        if backup?.interactive == nil, let replacer {
            for k in inter.fields.indices {
                inter.fields[k].value = replacer.replace(in: inter.fields[k].value).0
                inter.fields[k].options = inter.fields[k].options.map { replacer.replace(in: $0).0 }
            }
            inter.outline = inter.relabeled { _, l in replacer.replace(in: l).0 }
        }
        try inter.restore(into: dst)
        return count
    }

    /// El nombre en un recuadro blanco, como texto de verdad.
    private static func overlay(_ m: ScanCover.Mark, _ size: CGSize, _ ctx: CGContext) {
        let r = CGRect(x: m.rect.minX * size.width, y: m.rect.minY * size.height, width: m.rect.width * size.width, height: m.rect.height * size.height)
            .insetBy(dx: -1, dy: -1)
        ctx.saveGState()
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(r)
        var fontSize = max(4, r.height * 0.75)
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: m.label, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        // Si el nombre es más largo que el código, la letra se hace más pequeña.
        if width > r.width, width > 0 {
            fontSize = max(3, fontSize * r.width / width)
            line = CTLineCreateWithAttributedString(NSAttributedString(string: m.label, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)]))
        }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: r.minX, y: r.midY - fontSize * 0.35)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Los píxeles de una página en gris, para encontrar el recuadro blanco en el que va un código.
    private struct Raster {
        let w: Int, h: Int
        let px: [UInt8]

        init?(_ img: CGImage) {
            w = img.width
            h = img.height
            var data = [UInt8](repeating: 255, count: w * h)
            let (ww, hh) = (w, h)
            let ok = data.withUnsafeMutableBytes { b -> Bool in
                guard let c = CGContext(data: b.baseAddress, width: ww, height: hh, bitsPerComponent: 8, bytesPerRow: ww,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                c.draw(img, in: CGRect(x: 0, y: 0, width: ww, height: hh))
                return true
            }
            guard ok else { return nil }
            px = data
        }

        /// El recuadro gris en el que la app escribió el código, si lo hay alrededor; si no, el propio código.
        func box(around r: CGRect) -> CGRect {
            let x0 = Int(r.minX * CGFloat(w)), x1 = Int(r.maxX * CGFloat(w)), y0 = Int((1 - r.maxY) * CGFloat(h)), y1 = Int((1 - r.minY) * CGFloat(h))
            guard x0 >= 0, y0 >= 0, x1 < w, y1 < h, x1 > x0, y1 > y0 else { return r }
            let cy = (y0 + y1) / 2, height = y1 - y0
            // El borde es gris; las letras, negras (sus bordes suavizados son trazos cortos).
            func gray(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && (95...215).contains(px[y * w + x]) }
            func vertical(_ x: Int) -> Int {
                var up = 0, down = 0
                while up < h, gray(x, cy - up) || gray(x - 1, cy - up) || gray(x + 1, cy - up) { up += 1 }
                while down < h, gray(x, cy + down) || gray(x - 1, cy + down) || gray(x + 1, cy + down) { down += 1 }
                return up + down
            }
            let reach = (x1 - x0) * 2 + 20
            guard let left = stride(from: x0 + (x1 - x0) / 3, through: max(0, x0 - reach), by: -1).first(where: { vertical($0) > height * 6 / 5 }),
                  let right = stride(from: x1 - (x1 - x0) / 3, through: min(w - 1, x1 + reach), by: 1).first(where: { vertical($0) > height * 6 / 5 }),
                  right - left > (x1 - x0) / 2 else { return r }
            func horizontal(_ y: Int) -> Bool { (left...right).filter { gray($0, y) || gray($0, y - 1) || gray($0, y + 1) }.count > (right - left) * 4 / 5 }
            guard let top = stride(from: y0 + height / 3, through: max(0, y0 - height * 2), by: -1).first(where: horizontal),
                  let bottom = stride(from: y1 - height / 3, through: min(h - 1, y1 + height * 2), by: 1).first(where: horizontal) else { return r }
            let (a, b, c, d) = (max(0, left - 3), min(w - 1, right + 3), max(0, top - 3), min(h - 1, bottom + 3))
            return CGRect(x: CGFloat(a) / CGFloat(w), y: 1 - CGFloat(d + 1) / CGFloat(h), width: CGFloat(b - a + 1) / CGFloat(w), height: CGFloat(d - c + 1) / CGFloat(h))
        }
    }

    // MARK: - Imágenes

    private static func revealImage(_ data: Data, _ ext: String, _ dst: URL, _ backup: CoverBackup?, _ replacer: CodeReplacer?) throws -> Int {
        var count = 0
        try ImageFile.rewrite(data, ext: ext, to: dst) { k, img in
            if let bp = backup?.pages.first(where: { $0.number == k }) {
                count += bp.patches.count
                return ScanCover.paste(bp.patches, onto: img) ?? img
            }
            guard let replacer, let t = DocumentScanner.recognize(img) else { return img }
            var marks: [ScanCover.Mark] = []
            for m in replacer.matches(in: t.text) {
                for (n, b) in (t.boxes(for: NSRange(m.range, in: t.text)) ?? []).enumerated() { marks.append(ScanCover.Mark(rect: b, label: n == 0 ? m.replacement : "")) }
            }
            count += marks.filter { !$0.label.isEmpty }.count
            return marks.isEmpty ? img : ScanCover.draw(img, marks) ?? img
        }
        return count
    }
}
