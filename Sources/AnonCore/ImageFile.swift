import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Lee y escribe imágenes pasando solo los píxeles. Así se quedan fuera la ubicación, el autor, la
/// fecha, el modelo de móvil, la miniatura, el vídeo de las fotos en movimiento y cualquier otro dato oculto.
enum ImageFile {
    /// Formatos que macOS lee pero no escribe.
    static func outputExtension(_ ext: String) -> String { ext.lowercased() == "webp" ? "png" : ext }

    static func outputType(_ ext: String) -> UTType? {
        switch ext.lowercased() {
        case "heif": return .heic
        case "webp": return .png
        default:
            let writable = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
            return UTType(filenameExtension: ext).flatMap { writable.contains($0.identifier) ? $0 : nil }
        }
    }

    static func open(_ data: Data) -> CGImageSource? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(s) > 0, type(s) != .pdf else { return nil }
        return s
    }

    private static func type(_ s: CGImageSource) -> UTType? { (CGImageSourceGetType(s) as String?).flatMap { UTType($0) } }

    /// Imágenes que contiene: varias en un GIF animado o en un TIFF de varias páginas.
    static func indices(_ s: CGImageSource) -> [Int] {
        let n = CGImageSourceGetCount(s)
        if let t = type(s), [UTType.gif, .tiff, .png].contains(t) { return Array(0..<n) }
        return [min(CGImageSourceGetPrimaryImageIndex(s), n - 1)]
    }

    /// La imagen en un lienzo nuevo y derecha (con el giro de la foto ya aplicado). Office no hace caso de ese
    /// giro: en sus imágenes incrustadas se deja como está.
    static func frame(_ s: CGImageSource, _ i: Int, maxSide: Int = 30_000, upright: Bool = true) -> CGImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                     kCGImageSourceCreateThumbnailWithTransform: upright]
        guard let img = CGImageSourceCreateThumbnailAtIndex(s, i, opts as CFDictionary) else { return nil }
        let opaque = [.none, .noneSkipLast, .noneSkipFirst].contains(img.alphaInfo)
        guard let c = canvas(img.width, img.height, opaque: opaque) else { return nil }
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return c.makeImage()
    }

    static func canvas(_ w: Int, _ h: Int, opaque: Bool) -> CGContext? {
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue) else { return nil }
        if opaque {
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        return c
    }

    /// Vuelve a escribir la imagen; `edit` puede cambiar cada fotograma y `metadata`, preparado después de
    /// cambiarlos todos, va dentro (solo se usa para el respaldo cifrado de lo tapado).
    static func rewrite(_ data: Data, ext: String, to dst: URL, upright: Bool = true, edit: (Int, CGImage) throws -> CGImage = { $1 },
                        metadata: () throws -> CGImageMetadata? = { nil }) throws {
        guard let s = open(data) else { throw AnonError.invalidFile(tr("no se puede abrir")) }
        guard let type = outputType(ext) else { throw AnonError.invalidFile(tr("la app no puede guardar imágenes .%@", ext)) }
        // Si el formato de salida no admite varias imágenes, se queda la principal.
        let multi = [UTType.gif, .tiff, .png].contains(type)
        let list = multi ? indices(s) : Array(indices(s).prefix(1))
        var frames: [CGImage] = []
        for (k, i) in list.enumerated() {
            try autoreleasepool {
                guard let img = frame(s, i, upright: upright) else { throw AnonError.invalidFile(tr("no se puede leer")) }
                frames.append(try edit(k, img))
            }
        }
        let meta = try metadata()
        guard let d = CGImageDestinationCreateWithURL(dst as CFURL, type.identifier as CFString, list.count, nil) else {
            throw AnonError.invalidFile(tr("la app no puede guardar imágenes .%@", ext))
        }
        if list.count > 1 { CGImageDestinationSetProperties(d, container(s, type) as CFDictionary) }
        for (k, i) in list.enumerated() {
            let props = frameProperties(s, i, type, upright) as CFDictionary
            if k == 0, let meta { CGImageDestinationAddImageAndMetadata(d, frames[k], meta, props) } else { CGImageDestinationAddImage(d, frames[k], props) }
        }
        guard CGImageDestinationFinalize(d) else { throw AnonError.invalidFile(tr("no se ha podido guardar la imagen")) }
    }

    /// La misma imagen en gris, si no tiene color.
    static func gray(_ img: CGImage) -> CGImage? {
        let w = img.width, h = img.height
        guard let c = canvas(w, h, opaque: true), let raw = (c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h)), c.data).1?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var colored = 0, seen = 0
        for y in stride(from: 0, to: h, by: 3) {
            for x in stride(from: 0, to: w, by: 3) {
                let p = raw + y * c.bytesPerRow + x * 4
                seen += 1
                if max(p[0], p[1], p[2]) - min(p[0], p[1], p[2]) > 24 { colored += 1 }
            }
        }
        guard colored * 2000 < seen, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        g.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return g.makeImage()
    }

    /// Un trozo de imagen, para guardarlo dentro de un respaldo: sin pérdidas si no ocupa mucho más (en un
    /// escaneo con ruido, en JPEG ocupa la quinta parte).
    static func encode(_ original: CGImage) -> Data? {
        let img = gray(original) ?? original
        func make(_ t: UTType, _ q: Double) -> Data? {
            let out = NSMutableData()
            guard let d = CGImageDestinationCreateWithData(out, t.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
            return CGImageDestinationFinalize(d) ? out as Data : nil
        }
        guard let png = make(.png, 1) else { return nil }
        guard let jpg = make(.jpeg, 0.8) else { return png }
        return Double(png.count) <= Double(jpg.count) * 1.3 ? png : jpg
    }

    /// Solo lo necesario para que se vea igual: calidad, tamaño de impresión y velocidad de la animación.
    private static func frameProperties(_ s: CGImageSource, _ i: Int, _ type: UTType, _ upright: Bool) -> [CFString: Any] {
        let p = CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any] ?? [:]
        var out: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if let x = p[kCGImagePropertyDPIWidth] as? Double, let y = p[kCGImagePropertyDPIHeight] as? Double, x > 0, y > 0 {
            // Con la foto girada, también giran.
            let turned = upright && (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4
            out[kCGImagePropertyDPIWidth] = turned ? y : x
            out[kCGImagePropertyDPIHeight] = turned ? x : y
        }
        if type == .tiff { out[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
        let gif = p[kCGImagePropertyGIFDictionary] as? [CFString: Any], png = p[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]
                     ?? png?[kCGImagePropertyAPNGUnclampedDelayTime] ?? png?[kCGImagePropertyAPNGDelayTime]) as? Double
        if let delay {
            if type == .gif { out[kCGImagePropertyGIFDictionary] = [kCGImagePropertyGIFDelayTime: delay] }
            if type == .png { out[kCGImagePropertyPNGDictionary] = [kCGImagePropertyAPNGDelayTime: delay] }
        }
        return out
    }

    private static func container(_ s: CGImageSource, _ type: UTType) -> [CFString: Any] {
        let p = CGImageSourceCopyProperties(s, nil) as? [CFString: Any] ?? [:]
        let gif = p[kCGImagePropertyGIFDictionary] as? [CFString: Any], png = p[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let loops = (gif?[kCGImagePropertyGIFLoopCount] ?? png?[kCGImagePropertyAPNGLoopCount]) as? Int ?? 0
        if type == .gif { return [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loops]] }
        if type == .png { return [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: loops]] }
        return [:]
    }

    /// La versión que menos ocupa dentro de un PDF: en gris si no hay color, y en JPEG solo si compensa
    /// (en un escaneo sí; en una página de texto limpio, sin pérdidas ocupa la mitad).
    static func compact(_ img: CGImage) -> CGImage? {
        let base: CGImage? = gray(img) ?? canvas(img.width, img.height, opaque: true).flatMap { c in
            c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            return c.makeImage()
        }
        guard let base else { return nil }
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, base, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(d), let provider = CGDataProvider(data: data) else { return nil }
        if let pixels = base.dataProvider?.data as Data?, let z = try? (pixels as NSData).compressed(using: .zlib), z.length < data.length { return base }
        // Ya comprimida: Quartz la incrusta tal cual.
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Texto con la caja de cada palabra, en proporción a la página (de 0 a 1, con el origen abajo a la izquierda).
struct PlacedText: Sendable {
    struct Word: Sendable {
        let range: NSRange
        let box: CGRect
    }

    private(set) var text = ""
    private(set) var words: [Word] = []

    init() {}

    init(text: String, words: [Word]) {
        self.text = text
        self.words = words
    }

    /// Añade un renglón; las cajas van con su posición dentro de él.
    mutating func add(line: String, words list: [Word]) {
        if !text.isEmpty { text += "\n" }
        let base = (text as NSString).length
        text += line
        words += list.map { Word(range: NSRange(location: base + $0.range.location, length: $0.range.length), box: $0.box) }
    }

    /// Cajas que cubren un trozo: una por renglón. Nil si alguna parte no se sabe dónde está.
    func boxes(for r: NSRange) -> [CGRect]? {
        var out: [CGRect] = []
        for w in words where NSIntersectionRange(w.range, r).length > 0 {
            guard w.box.width > 0, w.box.height > 0 else { return nil }
            if let last = out.last, Self.together(last, w.box) { out[out.count - 1] = last.union(w.box) } else { out.append(w.box) }
        }
        return out.isEmpty ? nil : out
    }

    /// Dos palabras seguidas del mismo renglón: juntas ocupan poco más que por separado.
    private static func together(_ a: CGRect, _ b: CGRect) -> Bool {
        let u = a.union(b)
        return u.width * u.height <= 1.8 * (a.width * a.height + b.width * b.height)
    }

    struct Line {
        let range: NSRange
        let box: CGRect
    }

    var lines: [Line] {
        let ns = text as NSString
        var out: [Line] = []
        var k = 0
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, r, _, _ in
            var box = CGRect.null
            while k < words.count, words[k].range.location < r.location + r.length {
                if words[k].range.location >= r.location, words[k].box.width > 0 { box = box.union(words[k].box) }
                k += 1
            }
            if !box.isNull { out.append(Line(range: r, box: box)) }
        }
        return out
    }
}
