import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import AnonCore

/// Revelar PDF e imágenes, y que los PDF tapados conserven enlaces, formularios y marcadores.
final class RevealScanTests: TempCase {
    private let names = ["María López García", "Pedro Ruiz Gil", "Ana Gil Moreno", "Luis Paz Soto"]

    @discardableResult
    private func cover(_ src: URL, _ out: String, _ v: Vault, backup: Bool = true) throws -> FolderReport {
        var o = FolderOptions()
        o.policy.coverBackup = backup
        o.decisions = Self.defaults(try FolderAnonymizer.preview(source: src, vault: v, options: o).findings)
        return try FolderAnonymizer.run(source: src, destination: file(out), vault: v, options: o)
    }

    @discardableResult
    private func reveal(_ src: String, _ out: String, _ v: Vault, password: String? = nil) throws -> FolderReport {
        try FolderRevealer.run(source: file(src), destination: file(out), vault: v, otherPassword: password)
    }

    func testCoveredPDFComesBackExactly() throws {
        let v = try makeVault(names)
        try cover(try writeTrapPDF("trampa.pdf"), "tapado.pdf", v)
        let raw = try rawText(file("tapado.pdf"))
        XCTAssertTrue(raw.contains(CoverBackup.namespace))
        for n in ["López", "Pedro", "Moreno", "612 34"] { XCTAssertFalse(raw.contains(n), n) }
        let rep = try reveal("tapado.pdf", "revelado.pdf", v)
        XCTAssertEqual(rep.restoredScans, 1)
        let t = try pdfText(file("revelado.pdf"))
        XCTAssertTrue(t[0].contains("Alumna: María López García, tel. 612 34 56 78"), t[0])
        XCTAssertTrue(t[1].contains("Pedro Ruiz Gil"), t[1])
        let s = try seen(file("revelado.pdf"))
        for n in ["López García", "612 34 56 78", "Ana Gil Moreno", "Pedro Ruiz Gil"] { XCTAssertTrue(s.contains(n), "«\(n)» no ha vuelto: \(s)") }
        XCTAssertFalse(s.contains("ALU-00"), s)
        let pdf = PDFDocument(url: file("revelado.pdf"))!
        XCTAssertEqual(pdf.page(at: 0)!.annotations.compactMap(\.widgetStringValue), ["Campo de Luis Paz Soto"])
        XCTAssertEqual(pdf.outlineRoot?.child(at: 0)?.label, "Examen de Pedro Ruiz Gil")
        XCTAssertFalse(try rawText(file("revelado.pdf")).contains(CoverBackup.namespace), "la copia revelada ya no lo necesita")
    }

    func testWithoutBackupTheNameGoesOnTop() throws {
        let v = try makeVault(names)
        try cover(try writePDF("uno.pdf", "Alumna: María López García, tel. 612 34 56 78"), "tapado.pdf", v, backup: false)
        XCTAssertFalse(try rawText(file("tapado.pdf")).contains(CoverBackup.namespace))
        let rep = try reveal("tapado.pdf", "revelado.pdf", v)
        XCTAssertEqual(rep.restoredScans, 0)
        let s = try seen(file("revelado.pdf"))
        XCTAssertTrue(Tokenizer.fold(s).contains("maria lopez garcia"), s)
        XCTAssertTrue(s.contains("612 34 56 78"), "el teléfono vuelve desde la bóveda: \(s)")
        XCTAssertFalse(s.contains("ALU") || s.contains("TEL"), "no asoma nada del recuadro de antes: \(s)")
        XCTAssertTrue(try pdfText(file("revelado.pdf"))[0].contains("María López García"))
    }

    func testLostVaultRevealsWithTheSamePassword() throws {
        let v = try makeVault(names)
        try cover(try writePhoto("foto.jpg", "Examen: Pedro Ruiz Gil"), "tapada.jpg", v)
        let fresh = try makeVault(file: "nueva.json")
        let rep = try reveal("tapada.jpg", "revelada.jpg", fresh)
        XCTAssertEqual(rep.restoredScans, 1)
        XCTAssertTrue(try seen(file("revelada.jpg")).contains("Pedro Ruiz Gil"))
    }

    func testAnotherVaultNeedsItsPassword() throws {
        let v = try makeVault(names)
        try cover(try writePDF("uno.pdf", "Alumna: María López García"), "tapado.pdf", v)
        let other = try Vault.create(at: file("otra.json"), password: "otra-clave-distinta")
        other.code(forName: "Persona Distinta Otra")
        let blind = try FolderRevealer.preview(source: file("tapado.pdf"), vault: other)
        XCTAssertTrue(blind.unreadableBackup, "sin la contraseña de entonces no se pone ningún nombre")
        let rep = try reveal("tapado.pdf", "revelado.pdf", other, password: pw)
        XCTAssertFalse(rep.unreadableBackup)
        XCTAssertTrue(try seen(file("revelado.pdf")).contains("María López García"))
    }

    func testPDFWrittenByTheAI() throws {
        let v = try makeVault(names)
        _ = try writePDF("informe.pdf", "Informe de ALU-001: progresa adecuadamente")
        try reveal("informe.pdf", "informe2.pdf", v)
        XCTAssertTrue(try pdfText(file("informe2.pdf"))[0].contains("María López García"))
        XCTAssertTrue(Tokenizer.fold(try seen(file("informe2.pdf"))).contains("maria lopez garcia"))
        XCTAssertFalse(try rawText(file("informe2.pdf")).contains("/Subtype /Image"), "un PDF de texto sigue siendo texto")
    }

    func testImageWithoutBackup() throws {
        let v = try makeVault(names)
        try cover(try writePNG("hoja.png", "Muy bien, Pedro Ruiz Gil"), "tapada.png", v, backup: false)
        try reveal("tapada.png", "revelada.png", v)
        XCTAssertTrue(try seen(file("revelada.png")).contains("Pedro Ruiz Gil"))
    }

    /// Ficha con enlaces, un formulario relleno y marcadores.
    private func form() throws -> URL {
        let base = try writePDF("ficha-base.pdf", "Ficha de María López García")
        let pdf = PDFDocument(url: base)!
        pdf.insert(PDFPage(), at: 1)
        let p = pdf.page(at: 0)!
        func link(_ r: CGRect, url: String? = nil, to target: Int? = nil) {
            let a = PDFAnnotation(bounds: r, forType: .link, withProperties: nil)
            if let url { a.url = URL(string: url) }
            if let target { a.destination = PDFDestination(page: pdf.page(at: target)!, at: CGPoint(x: 0, y: 700)) }
            p.addAnnotation(a)
        }
        link(CGRect(x: 60, y: 300, width: 100, height: 20), url: "https://www.boe.es")
        link(CGRect(x: 60, y: 270, width: 100, height: 20), url: "mailto:maria@cole.es")
        link(CGRect(x: 140, y: 698, width: 200, height: 22), url: "https://plataforma.example/alumno/123")
        link(CGRect(x: 60, y: 240, width: 100, height: 20), to: 1)
        let text = PDFAnnotation(bounds: CGRect(x: 60, y: 600, width: 250, height: 24), forType: .widget, withProperties: nil)
        text.widgetFieldType = .text
        text.fieldName = "alumno"
        text.widgetStringValue = "María López García"
        p.addAnnotation(text)
        let check = PDFAnnotation(bounds: CGRect(x: 60, y: 560, width: 18, height: 18), forType: .widget, withProperties: nil)
        check.widgetFieldType = .button
        check.widgetControlType = .checkBoxControl
        check.fieldName = "repite"
        check.buttonWidgetState = .onState
        p.addAnnotation(check)
        let choice = PDFAnnotation(bounds: CGRect(x: 60, y: 520, width: 250, height: 22), forType: .widget, withProperties: nil)
        choice.widgetFieldType = .choice
        choice.isListChoice = false
        choice.fieldName = "compañero"
        choice.choices = ["María López García", "Pedro Ruiz Gil"]
        choice.widgetStringValue = "Pedro Ruiz Gil"
        p.addAnnotation(choice)
        let outline = PDFOutline()
        let item = PDFOutline()
        item.label = "Notas de Pedro Ruiz Gil"
        item.destination = PDFDestination(page: pdf.page(at: 1)!, at: CGPoint(x: 0, y: 700))
        outline.insertChild(item, at: 0)
        pdf.outlineRoot = outline
        let u = file("ficha.pdf")
        XCTAssertTrue(pdf.write(to: u))
        return u
    }

    func testLinksFormsAndBookmarksSurvive() throws {
        let v = try makeVault(names)
        try cover(try form(), "ficha2.pdf", v)
        let out = PDFDocument(url: file("ficha2.pdf"))!
        let a = out.page(at: 0)!.annotations
        let links = a.filter { $0.type == "Link" }
        XCTAssertEqual(links.compactMap { $0.url?.absoluteString }, ["https://www.boe.es"], "fuera el correo y el enlace que había sobre el nombre")
        XCTAssertEqual(links.compactMap { $0.destination?.page.flatMap { out.index(for: $0) } }, [1])
        let fields = Dictionary(uniqueKeysWithValues: a.filter { $0.type == "Widget" }.map { ($0.fieldName ?? "", $0) })
        XCTAssertEqual(fields["alumno"]?.widgetStringValue, "ALU-001")
        XCTAssertEqual(fields["repite"]?.buttonWidgetState, .onState)
        XCTAssertEqual(fields["compañero"]?.choices ?? [], ["ALU-001", "ALU-002"])
        XCTAssertEqual(fields["compañero"]?.widgetStringValue, "ALU-002")
        XCTAssertEqual(out.outlineRoot?.child(at: 0)?.label, "Notas de ALU-002")
        XCTAssertEqual(out.outlineRoot?.child(at: 0)?.destination?.page.flatMap { out.index(for: $0) }, 1)
        // Lo que se ve debajo del campo es su valor nuevo, no el de antes.
        XCTAssertFalse(try seen(file("ficha2.pdf")).contains("López"))

        try reveal("ficha2.pdf", "ficha3.pdf", v)
        let back = PDFDocument(url: file("ficha3.pdf"))!
        let b = back.page(at: 0)!.annotations
        let f2 = Dictionary(uniqueKeysWithValues: b.filter { $0.type == "Widget" }.map { ($0.fieldName ?? "", $0) })
        XCTAssertEqual(f2["alumno"]?.widgetStringValue, "María López García")
        XCTAssertEqual(f2["compañero"]?.choices ?? [], ["María López García", "Pedro Ruiz Gil"])
        XCTAssertEqual(back.outlineRoot?.child(at: 0)?.label, "Notas de Pedro Ruiz Gil")
        XCTAssertEqual(Set(b.compactMap { $0.url?.absoluteString }), ["https://www.boe.es", "mailto:maria@cole.es", "https://plataforma.example/alumno/123"])
        XCTAssertTrue(try pdfText(file("ficha3.pdf"))[0].contains("Ficha de María López García"))
    }

    func testFormWithoutNamesStaysAsText() throws {
        let base = try writePDF("formulario.pdf", "Encuesta del curso escolar para las familias")
        let pdf = PDFDocument(url: base)!
        let f = PDFAnnotation(bounds: CGRect(x: 60, y: 600, width: 250, height: 24), forType: .widget, withProperties: nil)
        f.widgetFieldType = .text
        f.fieldName = "respuesta"
        f.widgetStringValue = "Todo bien"
        pdf.page(at: 0)!.addAnnotation(f)
        XCTAssertTrue(pdf.write(to: file("formulario2.pdf")))
        let rep = try cover(file("formulario2.pdf"), "formulario3.pdf", try makeVault(names))
        XCTAssertEqual(rep.scannedClean.count, 1)
        let out = PDFDocument(url: file("formulario3.pdf"))!
        XCTAssertEqual(out.page(at: 0)!.annotations.compactMap(\.widgetStringValue), ["Todo bien"])
        XCTAssertFalse(try rawText(file("formulario3.pdf")).contains("/Subtype /Image"))
    }

    func testImagesInsideWordComeBack() throws {
        let png = try Data(contentsOf: try writePNG("i.png", "Nota de Pedro Ruiz Gil"))
        let base = try OfficeTests.simpleDocx(self, "a.docx", body: "<w:p><w:r><w:t>Hola</w:t></w:r></w:p>")
        let tmp = try Shell.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Shell.unzip(base, to: tmp)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("word/media"), withIntermediateDirectories: true)
        try png.write(to: tmp.appendingPathComponent("word/media/image1.png"))
        try Shell.zipDirectory(tmp, to: file("conimagen.docx"))
        let v = try makeVault(names)
        try cover(file("conimagen.docx"), "b.docx", v)
        try reveal("b.docx", "c.docx", v)
        for (doc, expect) in [("b.docx", false), ("c.docx", true)] {
            let un = file("un-" + doc)
            try FileManager.default.createDirectory(at: un, withIntermediateDirectories: true)
            try Shell.unzip(file(doc), to: un)
            XCTAssertEqual(try seen(un.appendingPathComponent("word/media/image1.png")).contains("Ruiz"), expect, doc)
        }
    }

    func testFolderRevealRestoresEverything() throws {
        _ = try writePDF("c/Examen María López García.pdf", "Alumna: María López García, DNI 12345678Z")
        _ = try write("c/nota.txt", "María López García aprueba")
        let v = try makeVault(names)
        try cover(file("c"), "s", v)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("s/Examen ALU-001.pdf").path))
        let rep = try reveal("s", "r", v)
        XCTAssertEqual(rep.restoredScans, 1)
        let s = try seen(file("r/Examen María López García.pdf"))
        XCTAssertTrue(s.contains("María López García") && s.contains("12345678Z"), s)
        XCTAssertEqual(try String(contentsOf: file("r/nota.txt"), encoding: .utf8), "María López García aprueba")
    }
}
