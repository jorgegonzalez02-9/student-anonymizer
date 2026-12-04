import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import AnonCore

final class ScanTests: TempCase {
    private let names = ["María López García", "Pedro Ruiz Gil", "Ana Gil Moreno", "Luis Paz Soto"]

    @discardableResult
    private func run(_ src: URL, _ out: String, _ v: Vault, decide: Bool = true, _ change: (inout FolderOptions) -> Void = { _ in }) throws -> FolderReport {
        var o = FolderOptions()
        change(&o)
        if decide { o.decisions = Self.defaults(try FolderAnonymizer.preview(source: src, vault: v, options: o).findings) }
        return try FolderAnonymizer.run(source: src, destination: file(out), vault: v, options: o)
    }

    // MARK: Fotos

    func testPhotosLoseEverythingButPixels() throws {
        let v = try makeVault(names)
        for (ext, type) in [("jpg", UTType.jpeg), ("png", .png), ("heic", .heic), ("tiff", .tiff)] {
            let src = try writePhoto("f.\(ext)", "Paisaje sin nombres", type: type)
            XCTAssertTrue(try rawText(src).contains("SECRET"), "la foto de prueba tiene que llevar datos (\(ext))")
            let rep = try run(src, "limpia.\(ext)", v)
            XCTAssertEqual(rep.scannedClean.count, 1, ext)
            try assertNoPhotoData(file("limpia.\(ext)"))
            XCTAssertTrue(try seen(file("limpia.\(ext)")).contains("Paisaje"), ext)
            XCTAssertTrue(try rawText(src).contains("SECRET"), "el original no se toca")
        }
    }

    func testRotatedPhotoIsStraightened() throws {
        let src = try writePhoto("g.jpg", "Hola", orientation: 6)
        try run(src, "derecha.jpg", try makeVault())
        let s = CGImageSourceCreateWithURL(file("derecha.jpg") as CFURL, nil)!
        let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as! [CFString: Any]
        XCTAssertLessThan(p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int)
        XCTAssertEqual(p[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    /// Un vídeo o un archivo pegado detrás de la foto (fotos en movimiento) no pasa.
    func testDataAfterTheImageIsDropped() throws {
        let src = try writePhoto("m.jpg", "Hola")
        let h = try FileHandle(forWritingTo: src)
        h.seekToEndOfFile()
        h.write(Data(("VIDEOPEGADO" + String(repeating: "x", count: 4000)).utf8))
        try h.close()
        try run(src, "m2.jpg", try makeVault())
        XCTAssertFalse(try rawText(file("m2.jpg")).contains("VIDEOPEGADO"))
    }

    func testAnimatedGIFKeepsItsFrames() throws {
        let u = file("a.gif")
        let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.gif.identifier as CFString, 3, nil)!
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for t in ["Uno", "Pedro Ruiz Gil", "Tres"] {
            CGImageDestinationAddImage(d, NSBitmapImageRep(data: textImage(t).tiffRepresentation!)!.cgImage!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.5]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(d))
        let rep = try run(u, "b.gif", try makeVault(names))
        XCTAssertEqual(rep.covered.count, 1)
        let s = CGImageSourceCreateWithURL(file("b.gif") as CFURL, nil)!
        XCTAssertEqual(CGImageSourceGetCount(s), 3)
        let g = (CGImageSourceCopyPropertiesAtIndex(s, 1, nil) as! [CFString: Any])[kCGImagePropertyGIFDictionary] as! [CFString: Any]
        XCTAssertEqual(g[kCGImagePropertyGIFDelayTime] as! Double, 0.5, accuracy: 0.01)
        let t = try seen(file("b.gif"))
        XCTAssertTrue(t.contains("Uno") && t.contains("Tres") && t.contains("ALU-002"), t)
        XCTAssertFalse(t.contains("Ruiz"))
    }

    func testWebPBecomesPNG() throws {
        let webp = Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA")!
        try FileManager.default.createDirectory(at: file("c"), withIntermediateDirectories: true)
        try webp.write(to: file("c/icono.webp"))
        try run(file("c"), "s", try makeVault())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("s/icono.png").path))
        XCTAssertEqual(try FolderAnonymizer.preview(source: file("c/icono.webp"), vault: try makeVault(file: "z.json"), options: FolderOptions()).rootNewName, "icono.png")
    }

    // MARK: Imágenes con nombres

    func testImageIsCovered() throws {
        let v = try makeVault(names)
        let src = try writePhoto("lista.jpg", "Examen: Pedro Ruiz Gil")
        let rep = try run(src, "tapada.jpg", v)
        XCTAssertEqual(rep.covered.count, 1)
        XCTAssertEqual(rep.codesUsed, ["ALU-002"])
        let t = try seen(file("tapada.jpg"))
        XCTAssertTrue(t.contains("ALU-002") && t.contains("Examen"), t)
        XCTAssertFalse(t.contains("Pedro") || t.contains("Ruiz"), t)
        try assertNoPhotoData(file("tapada.jpg"))
    }

    func testLooseNamesInImagesAreAsked() throws {
        let v = try makeVault(names)
        let src = try writePNG("suelto.png", "Muy bien, Pedro")
        let pre = try FolderAnonymizer.preview(source: src, vault: v, options: FolderOptions())
        XCTAssertEqual(pre.findings.map(\.word), ["Pedro"])
        XCTAssertEqual(pre.covered.count, 1)
        // Sin decisión no se toca; con ella, sí.
        let rep = try run(src, "igual.png", v, decide: false)
        XCTAssertEqual(rep.left, 1)
        XCTAssertTrue(try seen(file("igual.png")).contains("Pedro"))
        try run(src, "tapado.png", v)
        XCTAssertTrue(try seen(file("tapado.png")).contains("ALU-002"))
    }

    func testRecognizedTextToleratesMistakes() {
        let s = Student(code: "ALU-001", name: "María López García", given: "María", surnames: "López García")
        let r = Redactor(students: [s])
        // «Lópex» por «López»: no es seguro, se pregunta, y se propone el alumno porque hay varias palabras.
        XCTAssertTrue(r.matches(in: "Alumna: Maria Lópex Garcia", recognized: true).isEmpty)
        XCTAssertEqual(r.findings.map(\.word), ["Maria Lópex Garcia"])
        XCTAssertEqual(ReviewDefaults.decision(for: r.findings[0]), .code("ALU-001"))
        // Una sola palabra parecida puede ser otra persona: se propone taparla.
        let r2 = Redactor(students: [s])
        _ = r2.matches(in: "con Marta", recognized: true)
        XCTAssertEqual(r2.findings.map { ReviewDefaults.decision(for: $0) }, [.mask])
        // En un texto normal no hay erratas de lectura.
        let r3 = Redactor(students: [s])
        _ = r3.matches(in: "con Marta")
        XCTAssertTrue(r3.findings.isEmpty)
    }

    // MARK: PDF

    func testTrapPDFIsReallyCovered() throws {
        let v = try makeVault(names)
        let src = try writeTrapPDF("trampa.pdf")
        let before = try Data(contentsOf: src)
        for k in Self.trapSecrets { XCTAssertTrue(try rawText(src).contains(k), "la trampa tiene que llevar \(k)") }
        let rep = try run(src, "tapado.pdf", v)
        XCTAssertEqual(try Data(contentsOf: src), before)
        XCTAssertEqual(rep.covered.count, 1)
        XCTAssertEqual(rep.codesUsed, ["ALU-001", "ALU-002", "ALU-003", "ALU-004"])
        let out = file("tapado.pdf")
        let raw = try rawText(out)
        for k in Self.trapSecrets + ["/Author", "Pedro Ruiz"] { XCTAssertFalse(raw.contains(k), "\(k) sigue en el PDF") }

        // Lo que se puede copiar o leer por dentro.
        let t = try pdfText(out)
        XCTAssertEqual(t.count, 3)
        XCTAssertTrue(t[0].contains("Alumna: ALU-001, tel. [TELÉFONO-1]"), t[0])
        XCTAssertTrue(t[0].contains("firmado por ALU-001"), t[0])
        XCTAssertTrue(t[0].contains("en dos renglones"), t[0])
        XCTAssertTrue(t[0].contains("Nota de ALU-003"), t[0])
        XCTAssertTrue(t[1].contains("Página girada de ALU-002 con bastante texto"), t[1])
        XCTAssertTrue(t[2].contains("Foto de ALU-003"), t[2])
        // Lo que se ve.
        let s = Tokenizer.fold(try seen(out))
        for n in ["maria", "lopez", "garcia", "pedro", "ruiz", "gil", "moreno", "luis", "soto", "612"] { XCTAssertFalse(s.contains(n), "«\(n)» se sigue viendo") }
        XCTAssertTrue(s.contains("alu-001") && s.contains("alu-002") && s.contains("alu-003") && s.contains("alu-004"), s)
        // El campo del formulario y el marcador siguen ahí, con los nombres cambiados.
        let pdf = PDFDocument(url: out)!
        let fields = pdf.page(at: 0)!.annotations.filter { $0.type == "Widget" }
        XCTAssertEqual(fields.map { $0.widgetStringValue ?? "" }, ["Campo de ALU-004"])
        XCTAssertEqual(pdf.outlineRoot?.child(at: 0)?.label, "Examen de ALU-002")
        XCTAssertTrue(raw.contains(CoverBackup.namespace), "lo tapado viaja cifrado")
        XCTAssertEqual(pdf.page(at: 1)!.bounds(for: .mediaBox).size, CGSize(width: 740, height: 495), "la página girada sale derecha y recortada")
    }

    func testTextUnderTheImageIsInvisible() throws {
        // Todo el texto tapado y sin imagen encima, la página debe verse en blanco.
        let v = try makeVault(names)
        let src = try writePDF("uno.pdf", "María López García")
        try run(src, "uno-tapado.pdf", v)
        let img = try XCTUnwrap(PDFFile.image(PDFDocument(url: file("uno-tapado.pdf"))!.page(at: 0)!, scale: 1))
        let rep = NSBitmapImageRep(cgImage: img)
        var dark = 0
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: 2) where (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.4 { dark += 1 }
        }
        XCTAssertGreaterThan(dark, 10, "se ve el código")
        XCTAssertLessThan(dark, 600, "no se ve nada más")
    }

    func testScannedPDFGetsTextLayer() throws {
        let v = try makeVault(names)
        let src = try writeScannedPDF("escaneo.pdf", "Alumno Pedro Ruiz Gil")
        XCTAssertEqual(try pdfText(src)[0].filter(\.isLetter).count, 0)
        try run(src, "escaneo2.pdf", v)
        let t = try pdfText(file("escaneo2.pdf"))[0]
        XCTAssertTrue(t.contains("Alumno ALU-002"), t)
        XCTAssertFalse(try seen(file("escaneo2.pdf")).contains("Ruiz"))
    }

    /// Una lista escaneada con apellidos y nombre en columnas distintas se lee por filas, aunque esté torcida.
    func testScannedTableIsReadByRows() throws {
        let rows = [("Nº", "Apellidos", "Nombre", "Nota"), ("1", "López García", "María", "8"), ("2", "Ruiz Gil", "Pedro", "5"), ("3", "Gil Moreno", "Ana", "9"), ("4", "Paz Soto", "Luis", "7")]
        for angle in [0.0, 2.0, 180.0] {
            let c = ImageFile.canvas(1400, 800, opaque: true)!
            c.translateBy(x: 700, y: 400)
            c.rotate(by: angle * .pi / 180)
            c.translateBy(x: -700, y: -400)
            for (i, r) in rows.enumerated() {
                for (t, x) in [(r.0, 80.0), (r.1, 220.0), (r.2, 700.0), (r.3, 1150.0)] {
                    c.textPosition = CGPoint(x: x, y: 640 - Double(i) * 110)
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])), c)
                }
            }
            let t = try XCTUnwrap(DocumentScanner.recognize(c.makeImage()!)).text
            XCTAssertTrue(Tokenizer.fold(t).contains("lopez garcia\nmaria\n8"), "\(angle): \(t)")
            XCTAssertEqual(Redactor(students: try makeVault(names, file: "v\(angle).json").students).replace(in: t).0.components(separatedBy: "ALU-").count, 5, "\(angle): \(t)")
        }
    }

    func testCleanPDFStaysAsText() throws {
        let v = try makeVault(names)
        let src = try writePDF("rubrica.pdf", "Criterios de evaluación del trabajo en grupo de este curso")
        let rep = try run(src, "r2.pdf", v)
        XCTAssertEqual(rep.scannedClean.count, 1)
        XCTAssertFalse(try rawText(file("r2.pdf")).contains("/Subtype /Image"), "sin nombres no se convierte en imagen")
        XCTAssertTrue(try pdfText(file("r2.pdf"))[0].contains("Criterios de evaluación"))
    }

    func testCroppedPartDoesNotTravel() throws {
        // Al recortar un PDF en Vista Previa, lo recortado sigue dentro.
        let v = try makeVault(["Otra Persona Distinta"])
        let src = try writeTrapPDF("recortado.pdf", crop: "/CropBox [0 0 595 600]")
        XCTAssertFalse(try pdfText(src)[0].contains("López"), "recortado no se ve")
        XCTAssertTrue(try rawText(src).contains("L\u{FFFD}pez") || String(decoding: try Data(contentsOf: src), as: UTF8.self).contains("pez Garc"), "pero está")
        let rep = try run(src, "recortado2.pdf", v)
        XCTAssertEqual(rep.scannedClean.count, 1, "sin nombres conocidos a la vista")
        XCTAssertFalse(try rawText(file("recortado2.pdf")).contains("pez Garc"))
        XCTAssertFalse(try pdfText(file("recortado2.pdf"))[0].contains("López"))
        XCTAssertTrue(try pdfText(file("recortado2.pdf"))[0].contains("Nota de Ana Gil Moreno"))
    }

    /// Un rectángulo negro encima de un nombre no lo borra: el texto sigue debajo.
    func testTextUnderABlackBoxDoesNotTravel() throws {
        let u = file("caja.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let ctx = CGContext(u as CFURL, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let f: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18)]
        ("Informe general del grupo, con todo lo necesario" as NSString).draw(at: CGPoint(x: 60, y: 700), withAttributes: f)
        ("Desconocido Tapado" as NSString).draw(at: CGPoint(x: 60, y: 600), withAttributes: f)
        ("Blancosobreblanco" as NSString).draw(at: CGPoint(x: 60, y: 500), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 40, y: 590, width: 300, height: 40))
        ctx.endPDFPage()
        ctx.closePDF()
        XCTAssertTrue(try pdfText(u)[0].contains("Desconocido"), "en el original está debajo")
        let rep = try run(u, "caja2.pdf", try makeVault(names))
        XCTAssertEqual(rep.scannedClean.count, 1)
        let t = try pdfText(file("caja2.pdf"))[0]
        XCTAssertFalse(t.contains("Desconocido") || t.contains("Tapado") || t.contains("Blanco"), t)
        XCTAssertTrue(t.contains("Informe general del grupo, con todo lo necesario"), t)
        XCTAssertFalse(try rawText(file("caja2.pdf")).contains("Desconocido"))
    }

    /// Lo mismo en un escaneo: la imagen entera sigue debajo del rectángulo.
    func testImageUnderABlackBoxDoesNotTravel() throws {
        let scan = try writeScannedPDF("escaneo.pdf", "Desconocido Tapado")
        let pdf = PDFDocument(url: scan)!
        let a = PDFAnnotation(bounds: CGRect(x: 0, y: 60, width: 900, height: 120), forType: .square, withProperties: nil)
        a.interiorColor = .black
        a.color = .black
        pdf.page(at: 0)!.addAnnotation(a)
        let u = file("caja.pdf")
        XCTAssertTrue(pdf.write(to: u))
        XCTAssertFalse(try seen(u).contains("Desconocido"), "no se ve")
        let rep = try run(u, "caja2.pdf", try makeVault(names))
        XCTAssertEqual(rep.scannedClean.count, 1)
        // La imagen que viaja es la que se ve, con el rectángulo.
        let out = PDFDocument(url: file("caja2.pdf"))!.page(at: 0)!
        XCTAssertTrue(out.annotations.isEmpty)
        var found: [CGImage] = []
        var xo: CGPDFDictionaryRef?, res: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(out.pageRef!.dictionary!, "Resources", &res) && CGPDFDictionaryGetDictionary(res!, "XObject", &xo))
        CGPDFDictionaryApplyBlock(xo!, { _, o, _ in
            var st: CGPDFStreamRef?
            var f = CGPDFDataFormat.raw
            if CGPDFObjectGetValue(o, .stream, &st), let d = CGPDFStreamCopyData(st!, &f), f == .jpegEncoded, let p = CGDataProvider(data: d),
               let i = CGImage(jpegDataProviderSource: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent) { found.append(i) }
            return true
        }, nil)
        for i in found { XCTAssertFalse(DocumentScanner.recognize(i)!.text.contains("Desconocido")) }
        let raw = try Data(contentsOf: file("caja2.pdf")), original = try Data(contentsOf: u)
        XCTAssertNil(raw.range(of: original[(original.count / 2)..<(original.count / 2 + 64)]), "no queda ni un trozo del original")
    }

    func testPDFExtrasAreReported() throws {
        let rep = try run(try writeTrapPDF("trampa.pdf"), "t2.pdf", try makeVault(names))
        XCTAssertEqual(rep.entries[0].warnings.count, 1, "avisa de que los adjuntos no pasan: \(rep.entries[0].warnings)")
    }

    func testManualBoxesCoverWhatTheAppMissed() throws {
        let v = try makeVault(names)
        let src = try writePDF("mano.pdf", "Firma: Garabato Ilegible")
        let o = FolderOptions()
        var rep = try FolderAnonymizer.run(source: src, destination: file("mano2.pdf"), vault: v, options: o)
        XCTAssertEqual(rep.scannedClean.count, 1)
        // El texto está en x = 60…, y = 700… de una página de 595 × 842.
        let box = CoverBox(rect: CGRect(x: 110.0 / 595, y: 690.0 / 842, width: 250.0 / 595, height: 40.0 / 842), label: "ALU-002")
        try FolderAnonymizer.addBoxes(["mano.pdf": [0: [box]]], to: &rep, source: src, copy: file("mano2.pdf"), vault: v, options: o)
        XCTAssertEqual(rep.covered.count, 1)
        XCTAssertEqual(rep.codesUsed, ["ALU-002"])
        let t = try pdfText(file("mano2.pdf"))[0]
        XCTAssertFalse(t.contains("Garabato") || t.contains("Ilegible"), t)
        XCTAssertTrue(t.contains("ALU-002") && t.contains("Firma"), t)
        let s = try seen(file("mano2.pdf"))
        XCTAssertFalse(s.contains("Garabato"), s)
        XCTAssertTrue(s.contains("ALU-002"), s)
    }

    func testManualBoxesInFolderUpdateBackup() throws {
        _ = try writePNG("c/hoja.png", "Texto cualquiera")
        let v = try makeVault(names)
        let o = FolderOptions()
        var rep = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: o)
        try FolderAnonymizer.addBoxes(["hoja.png": [0: [CoverBox(rect: CGRect(x: 0, y: 0.3, width: 1, height: 0.5), label: "ALU-003"), CoverBox(rect: CGRect(x: 0, y: 0, width: 0.1, height: 0.1))]]],
                                      to: &rep, source: file("c"), copy: file("s"), vault: v, options: o)
        XCTAssertTrue(try seen(file("s/hoja.png")).contains("ALU-003"))
        let fresh = try makeVault(file: "nueva.json")
        XCTAssertEqual(try FolderRevealer.run(source: file("s"), destination: file("r"), vault: fresh).restoredFromBackup, 1)
    }

    func testUnreadableScansAreNotCopied() throws {
        _ = try write("c/roto.pdf", "no es un PDF de María López García")
        _ = try write("c/roto.jpg", "tampoco es una foto")
        // PDF con contraseña.
        let locked = file("c/clave.pdf")
        let pdf = PDFDocument(url: try writePDF("abierto.pdf", "María López García"))!
        XCTAssertTrue(pdf.write(to: locked, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "y"]))
        let v = try makeVault(names)
        let rep = try run(file("c"), "s", v)
        XCTAssertEqual(rep.failures.count, 3)
        XCTAssertEqual(FolderWalker.allFiles(file("s")).count, 0)
        XCTAssertThrowsError(try FolderAnonymizer.run(source: locked, destination: file("x.pdf"), vault: v, options: FolderOptions()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("x.pdf").path))
    }

    func testCancelInTheMiddleOfAPDF() throws {
        let src = try writeTrapPDF("trampa.pdf")
        let v = try makeVault(names)
        XCTAssertThrowsError(try FolderAnonymizer.run(source: src, destination: file("a.pdf"), vault: v, options: FolderOptions()) { p in
            if p.contains(tr("página %d", 2)) { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("a.pdf").path))
    }

    func testGarbledTextIsDetected() {
        XCTAssertTrue(PDFFile.looksGarbled("0DUtD /ySH] *DUFtD KD VXVSHQGLGR OD SUXHED GH OHQJXD"))
        XCTAssertFalse(PDFFile.looksGarbled("María López García ha suspendido la prueba de lengua"))
        XCTAssertFalse(PDFFile.looksGarbled("1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20"))
        XCTAssertTrue(PDFFile.looksGarbled(String(repeating: "\u{E012}", count: 40)))
        XCTAssertTrue(PDFFile.looksGarbled("Garc´ıa y L´opez"))
        XCTAssertFalse(PDFFile.looksGarbled("Dura 45´ y luego 30´ más"))
    }

    // MARK: Imágenes dentro de Office

    func testImagesInsideWordAreCovered() throws {
        let png = try Data(contentsOf: try writePNG("i.png", "Nota de Pedro Ruiz Gil"))
        let jpg = try Data(contentsOf: try writePhoto("j.jpg", "Paisaje", orientation: 6))
        let base = try OfficeTests.simpleDocx(self, "a.docx", body: "<w:p><w:r><w:t>Hola</w:t></w:r></w:p>")
        let tmp = try Shell.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Shell.unzip(base, to: tmp)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("word/media"), withIntermediateDirectories: true)
        try png.write(to: tmp.appendingPathComponent("word/media/image1.png"))
        try jpg.write(to: tmp.appendingPathComponent("word/media/image2.jpeg"))
        try Data("no es una imagen".utf8).write(to: tmp.appendingPathComponent("word/media/image3.emf"))
        let src = file("conimagen.docx")
        try Shell.zipDirectory(tmp, to: src)

        let v = try makeVault(names)
        let rep = try run(src, "b.docx", v)
        XCTAssertEqual(rep.codesUsed, ["ALU-002"])
        XCTAssertEqual(rep.entries[0].warnings.count, 2, "\(rep.entries[0].warnings)")
        let un = file("un")
        try FileManager.default.createDirectory(at: un, withIntermediateDirectories: true)
        try Shell.unzip(file("b.docx"), to: un)
        let t = try seen(un.appendingPathComponent("word/media/image1.png"))
        XCTAssertTrue(t.contains("ALU-002") && !t.contains("Ruiz"), t)
        try assertNoPhotoData(un.appendingPathComponent("word/media/image2.jpeg"))
        // Office no hace caso del giro anotado en la foto: los píxeles se quedan como estaban.
        let s = CGImageSourceCreateWithURL(un.appendingPathComponent("word/media/image2.jpeg") as CFURL, nil)!
        let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as! [CFString: Any]
        XCTAssertGreaterThan(p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int)
    }
}
