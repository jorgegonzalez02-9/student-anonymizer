import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import AnonCore

let pw = "clave-de-prueba"

class TempCase: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("anon-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func file(_ name: String) -> URL { dir.appendingPathComponent(name) }

    func makeVault(_ names: [String] = [], file f: String = "v.json") throws -> Vault {
        let v = try Vault.create(at: file(f), password: pw)
        names.forEach { v.code(forName: $0) }
        try v.save()
        return v
    }

    func fixture(_ name: String) -> URL { Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent(name) }

    func write(_ name: String, _ text: String) throws -> URL {
        let u = file(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
        return u
    }

    /// Crea un documento de Office a partir de sus partes.
    func package(_ name: String, _ parts: [String: String]) throws -> URL {
        let tmp = file("pkg-\(UUID().uuidString)")
        for (path, body) in parts {
            let u = tmp.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            let xml = path.hasSuffix(".xml") || path.hasSuffix(".rels")
            try Data(((xml ? "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" : "") + body).utf8).write(to: u)
        }
        let out = file(name)
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Shell.zipDirectory(tmp, to: out)
        try FileManager.default.removeItem(at: tmp)
        return out
    }

    /// Todo el contenido de un paquete, por partes.
    func contents(_ url: URL) throws -> [String: String] {
        let tmp = try Shell.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Shell.unzip(url, to: tmp)
        var out: [String: String] = [:]
        for rel in OOXML.files(in: tmp) { out[rel] = (try? String(contentsOf: tmp.appendingPathComponent(rel), encoding: .utf8)) ?? "" }
        return out
    }

    /// Cada parte XML es válida, cada relación interna existe y cada Override apunta a una parte real.
    func assertValidPackage(_ url: URL, file f: StaticString = #filePath, line: UInt = #line) throws {
        let parts = try contents(url)
        for (path, body) in parts where path.hasSuffix(".xml") || path.hasSuffix(".rels") {
            XCTAssertNoThrow(try XMLDocument(xmlString: body), "XML no válido: \(path)", file: f, line: line)
            XCTAssertFalse(body.contains("xmlns=\"\""), "espacio de nombres vacío en \(path)", file: f, line: line)
        }
        for (path, body) in parts where path.hasSuffix(".rels") {
            let base = ((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            for r in XML.children(try XMLDocument(xmlString: body).rootElement()!, "Relationship") where XML.attr(r, "TargetMode") != "External" {
                let t = XML.attr(r, "Target")!
                let full = t.hasPrefix("/") ? String(t.dropFirst()) : ((base.isEmpty ? "/" : "/" + base + "/") + t)
                let std = (URL(fileURLWithPath: full.hasPrefix("/") ? full : "/" + full).standardized.path as NSString).substring(from: 1)
                XCTAssertNotNil(parts[std], "relación rota en \(path): \(t)", file: f, line: line)
            }
        }
        for o in XML.children(try XMLDocument(xmlString: parts["[Content_Types].xml"]!).rootElement()!, "Override") {
            let p = String(XML.attr(o, "PartName")!.dropFirst())
            XCTAssertNotNil(parts[p], "Override sin parte: \(p)", file: f, line: line)
        }
    }

    func assertNoLeak(_ url: URL, _ needles: [String], file f: StaticString = #filePath, line: UInt = #line) throws {
        for (path, body) in try contents(url) {
            let plain = Tokenizer.fold(body)
            for n in needles {
                let r = plain.range(of: Tokenizer.fold(n))
                XCTAssertNil(r, "«\(n)» sigue en \(path): …\(r.map { plain[(plain.index($0.lowerBound, offsetBy: -60, limitedBy: plain.startIndex) ?? plain.startIndex)...].prefix(130) } ?? "")", file: f, line: line)
            }
        }
    }

    static func defaults(_ f: [Finding]) -> [String: Decision] {
        Dictionary(f.map { ($0.id, ReviewDefaults.decision(for: $0)) }, uniquingKeysWith: { a, _ in a })
    }

    func textImage(_ text: String, size: CGSize = CGSize(width: 900, height: 240)) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        (text as NSString).draw(at: CGPoint(x: 40, y: 90), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
        img.unlockFocus()
        return img
    }

    func writePNG(_ name: String, _ text: String) throws -> URL {
        let rep = NSBitmapImageRep(data: textImage(text).tiffRepresentation!)!
        let u = file(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: u)
        return u
    }

    /// PDF con texto de verdad, dibujado con Core Graphics.
    func writePDF(_ name: String, _ text: String) throws -> URL {
        let u = file(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let ctx = CGContext(u as CFURL, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (text as NSString).draw(at: CGPoint(x: 60, y: 700), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        return u
    }

    /// PDF formado solo por una imagen, como un escaneo.
    func writeScannedPDF(_ name: String, _ text: String) throws -> URL {
        let u = file(name)
        let pdf = PDFDocument()
        pdf.insert(PDFPage(image: textImage(text, size: CGSize(width: 900, height: 600)))!, at: 0)
        XCTAssertTrue(pdf.write(to: u))
        return u
    }
}

// MARK: - PDF e imágenes

extension TempCase {
    /// Texto que se lee al mirar cada página de un PDF (reconocimiento óptico).
    func seen(_ url: URL) throws -> String {
        if url.pathExtension == "pdf" {
            let pdf = try XCTUnwrap(PDFDocument(url: url))
            return (0..<pdf.pageCount).compactMap { PDFFile.image(pdf.page(at: $0)!, scale: 200 / 72).flatMap(DocumentScanner.recognize)?.text }.joined(separator: "\n")
        }
        let s = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return (0..<CGImageSourceGetCount(s)).compactMap { ImageFile.frame(s, $0).flatMap(DocumentScanner.recognize)?.text }.joined(separator: "\n")
    }

    func pdfText(_ url: URL) throws -> [String] {
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        return (0..<pdf.pageCount).map { pdf.page(at: $0)!.string ?? "" }
    }

    /// Los bytes del archivo y, si es un PDF, también sus partes descomprimidas.
    func rawText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        var all = String(decoding: data, as: Unicode.ASCII.self)
        guard url.pathExtension == "pdf" else { return all }
        let py = """
        import re,sys,zlib
        d=open(sys.argv[1],'rb').read()
        for m in re.finditer(rb'stream\\r?\\n(.*?)\\r?\\nendstream', d, re.S):
            try: sys.stdout.buffer.write(zlib.decompress(m.group(1)))
            except Exception: pass
        """
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", "-c", py, url.path]
        p.standardOutput = out
        try p.run()
        all += String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: Unicode.ASCII.self)
        p.waitUntilExit()
        return all
    }

    /// Foto con texto dentro y todos los datos ocultos que se nos ocurren.
    func writePhoto(_ name: String, _ text: String, type: UTType = .jpeg, orientation: Int = 1) throws -> URL {
        let rep = NSBitmapImageRep(data: textImage(text).tiffRepresentation!)!
        let u = file(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let d = CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, rep.cgImage!, [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 38.98, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 3.92, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "ARTISTASECRETO", kCGImagePropertyTIFFMake: "MARCASECRETA", kCGImagePropertyTIFFOrientation: orientation],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "COMENTARIOSECRETO", kCGImagePropertyExifDateTimeOriginal: "2026:11:30 10:00:00"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCByline: ["IPTCSECRETO"]],
            kCGImageDestinationEmbedThumbnail: true,
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return u
    }

    func assertNoPhotoData(_ url: URL, file f: StaticString = #filePath, line: UInt = #line) throws {
        let raw = try rawText(url)
        for n in ["ARTISTASECRETO", "MARCASECRETA", "COMENTARIOSECRETO", "IPTCSECRETO", "2026:11:30"] { XCTAssertFalse(raw.contains(n), "\(n) sigue en \(url.lastPathComponent)", file: f, line: line) }
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetType(s) as String? != "com.adobe.pdf",
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [String: Any] else { return }
        XCTAssertNil(p["{GPS}"], file: f, line: line)
        XCTAssertNil(p["{IPTC}"], file: f, line: line)
    }

    /// PDF con nombres a la vista y todo lo que puede esconder: propiedades, XMP, adjunto, marcador, autor de una nota,
    /// formulario relleno, página girada y una foto con datos propios.
    func writeTrapPDF(_ name: String, crop: String = "") throws -> URL {
        let photo = try Data(contentsOf: try writePhoto("trampa-foto.jpg", "Foto de Ana Gil Moreno"))
        var body: [(String, Data)] = []
        func add(_ k: String, _ s: String) { body.append((k, s.data(using: .isoLatin1)!)) }
        func stream(_ k: String, _ dict: String, _ data: Data) {
            body.append((k, "<< \(dict) /Length \(data.count) >>\nstream\n".data(using: .isoLatin1)! + data + "\nendstream".data(using: .isoLatin1)!))
        }
        let names = ["cat", "pages", "p1", "p2", "p3", "font", "c1", "c2", "c3", "xmp", "img", "outl", "o1", "ef", "fs", "annot", "widget", "acro", "info"]
        func R(_ k: String) -> String { "\(names.firstIndex(of: k)! + 1) 0 R" }
        let fonts = "/Font << /F1 \(R("font")) >>"
        add("cat", "<< /Type /Catalog /Pages \(R("pages")) /Metadata \(R("xmp")) /Outlines \(R("outl")) /Names << /EmbeddedFiles << /Names [(secreto.txt) \(R("fs"))] >> >> /AcroForm \(R("acro")) >>")
        add("pages", "<< /Type /Pages /Kids [\(R("p1")) \(R("p2")) \(R("p3"))] /Count 3 >>")
        add("p1", "<< /Type /Page /Parent \(R("pages")) /MediaBox [0 0 595 842] \(crop) /Resources << \(fonts) >> /Contents \(R("c1")) /Annots [\(R("annot")) \(R("widget"))] >>")
        add("p2", "<< /Type /Page /Parent \(R("pages")) /MediaBox [0 0 595 842] /CropBox [50 60 545 800] /Rotate 90 /Resources << \(fonts) >> /Contents \(R("c2")) >>")
        add("p3", "<< /Type /Page /Parent \(R("pages")) /MediaBox [0 0 595 842] /Resources << \(fonts) /XObject << /Im1 \(R("img")) >> >> /Contents \(R("c3")) >>")
        add("font", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
        func text(_ s: String) -> Data { s.data(using: .isoLatin1)! }
        stream("c1", "", text("BT /F1 11 Tf 60 740 Td (Alumna: María López García, tel. 612 34 56 78) Tj 0 -20 Td (Un texto largo que no lleva nombre alguno y sirve de relleno) Tj 0 -20 Td (firmado por María) Tj 0 -14 Td (López García en dos renglones) Tj ET"))
        stream("c2", "", text("BT /F1 12 Tf 100 700 Td (Página girada de Pedro Ruiz Gil con bastante texto para no necesitar OCR) Tj ET"))
        stream("c3", "", text("q 400 0 0 107 100 400 cm /Im1 Do Q BT /F1 12 Tf 100 700 Td (Página con foto y texto suficiente para no necesitar lectura) Tj ET"))
        stream("xmp", "/Type /Metadata /Subtype /XML", text("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><creator>XMPSECRETO</creator></x:xmpmeta>"))
        stream("img", "/Type /XObject /Subtype /Image /Width 1800 /Height 480 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", photo)
        add("outl", "<< /Type /Outlines /First \(R("o1")) /Last \(R("o1")) /Count 1 >>")
        add("o1", "<< /Title (Examen de Pedro Ruiz Gil) /Parent \(R("outl")) /Dest [\(R("p1")) /Fit] >>")
        stream("ef", "/Type /EmbeddedFile", text("ADJUNTOSECRETO"))
        add("fs", "<< /Type /Filespec /F (secreto.txt) /EF << /F \(R("ef")) >> >>")
        add("annot", "<< /Type /Annot /Subtype /FreeText /Rect [60 500 320 540] /Contents (Nota de Ana Gil Moreno) /DA (/Helv 14 Tf 0 g) /T (AUTORSECRETO) /F 4 >>")
        add("widget", "<< /Type /Annot /Subtype /Widget /FT /Tx /T (nombre) /V (Campo de Luis Paz Soto) /Rect [60 440 320 465] /DA (/Helv 12 Tf 0 g) /F 4 /P \(R("p1")) >>")
        add("acro", "<< /Fields [\(R("widget"))] /NeedAppearances true /DA (/Helv 12 Tf 0 g) /DR << /Font << /Helv \(R("font")) >> >> >>")
        add("info", "<< /Title (Notas de INFOSECRETO) /Author (Autor INFOSECRETO) >>")
        var out = Data("%PDF-1.7\n".utf8)
        var offsets: [Int] = []
        for k in names {
            offsets.append(out.count)
            out += Data("\(names.firstIndex(of: k)! + 1) 0 obj\n".utf8) + body.first { $0.0 == k }!.1 + Data("\nendobj\n".utf8)
        }
        let x = out.count
        out += Data("xref\n0 \(names.count + 1)\n0000000000 65535 f \n".utf8)
        for o in offsets { out += Data(String(format: "%010d 00000 n \n", o).utf8) }
        out += Data("trailer\n<< /Size \(names.count + 1) /Root \(R("cat")) /Info \(R("info")) >>\nstartxref\n\(x)\n%%EOF\n".utf8)
        let u = file(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try out.write(to: u)
        return u
    }

    static let trapSecrets = ["XMPSECRETO", "INFOSECRETO", "ADJUNTOSECRETO", "AUTORSECRETO", "ARTISTASECRETO", "COMENTARIOSECRETO", "IPTCSECRETO", "secreto.txt"]
}

let RELNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
let PKGREL = "http://schemas.openxmlformats.org/package/2006/relationships"
let SML = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(RELNS)\""

func contentTypes(_ overrides: [String]) -> String {
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        + overrides.map { "<Override PartName=\"/\($0)\" ContentType=\"application/xml\"/>" }.joined() + "</Types>"
}

func rels(_ list: [(id: String, type: String, target: String, external: Bool)]) -> String {
    "<Relationships xmlns=\"\(PKGREL)\">" + list.map {
        "<Relationship Id=\"\($0.id)\" Type=\"\($0.type.hasPrefix("http") ? $0.type : RELNS + "/" + $0.type)\" Target=\"\($0.target)\"\($0.external ? " TargetMode=\"External\"" : "")/>"
    }.joined() + "</Relationships>"
}

func inline(_ ref: String, _ text: String) -> String { "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(text)</t></is></c>" }
