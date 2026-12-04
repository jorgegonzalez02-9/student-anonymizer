import XCTest
@testable import AnonCore

final class OfficeTests: TempCase {
    func leakyWorkbook() throws -> URL {
        try package("a.xlsx", [
            "[Content_Types].xml": contentTypes(["xl/workbook.xml", "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml", "xl/comments1.xml", "docProps/core.xml", "docProps/app.xml", "xl/tables/table1.xml", "xl/pivotCache/pivotCacheDefinition1.xml", "xl/pivotCache/pivotCacheRecords1.xml", "xl/charts/chart1.xml", "xl/styles.xml"]),
            "_rels/.rels": rels([("rId1", "officeDocument", "xl/workbook.xml", false), ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml", false), ("rId3", "extended-properties", "docProps/app.xml", false), ("rId4", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail", "docProps/thumbnail.jpeg", false)]),
            "docProps/core.xml": "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Notas de María López García</dc:title><dc:creator>Profe Secreto</dc:creator></cp:coreProperties>",
            "docProps/app.xml": "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\" xmlns:vt=\"http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes\"><TitlesOfParts><vt:vector size=\"2\" baseType=\"lpstr\"><vt:lpstr>Notas</vt:lpstr><vt:lpstr>María López García</vt:lpstr></vt:vector></TitlesOfParts></Properties>",
            "docProps/thumbnail.jpeg": "miniatura",
            "xl/workbook.xml": "<workbook \(SML)><sheets><sheet name=\"Notas\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"María López García\" sheetId=\"2\" r:id=\"rId2\"/></sheets><definedNames><definedName name=\"rango\" comment=\"María López García\">'María López García'!$A$1</definedName></definedNames></workbook>",
            "xl/_rels/workbook.xml.rels": rels([("rId1", "worksheet", "worksheets/sheet1.xml", false), ("rId2", "worksheet", "worksheets/sheet2.xml", false), ("rId3", "pivotCacheDefinition", "pivotCache/pivotCacheDefinition1.xml", false), ("rId4", "styles", "styles.xml", false)]),
            "xl/styles.xml": "<styleSheet \(SML)><fonts><font><name val=\"Georgia\"/></font></fonts></styleSheet>",
            "xl/worksheets/sheet1.xml": "<worksheet \(SML)><sheetData><row r=\"1\">\(inline("A1", "Apellidos"))\(inline("B1", "Nombre"))\(inline("C1", "Email"))\(inline("D1", "Nota"))\(inline("E1", "Obs"))\(inline("F1", "María López García"))</row><row r=\"2\">\(inline("A2", "López García"))\(inline("B2", "María"))\(inline("C2", "maria.lopez@cole.es"))<c r=\"D2\"><v>8</v></c>\(inline("E2", "Se sienta con Pedro"))<c r=\"F2\" t=\"str\"><f>IF(B2=\"María\",\"María López García\",\"\")</f><v>María López García</v></c></row><row r=\"3\">\(inline("A3", "Ruiz Gil"))\(inline("B3", "Pedro"))<c r=\"C3\"><v>612345678</v></c><c r=\"D3\"><v>5</v></c><c r=\"E3\"><f>'María López García'!A1+Tabla1[[#Totals],[María López García]]</f><v>1</v></c></row></sheetData><dataValidations count=\"1\"><dataValidation type=\"list\" sqref=\"D2\" prompt=\"Nota de María López García\"><formula1>\"María López García,Otro\"</formula1></dataValidation></dataValidations><hyperlinks><hyperlink ref=\"C2\" r:id=\"rId1\" display=\"maria.lopez@cole.es\"/><hyperlink ref=\"D2\" location=\"'María López García'!A1\"/></hyperlinks><headerFooter><oddHeader>&amp;LMaría López García&amp;C&amp;\"Arial,Bold\"&amp;12Con Pedro&amp;RPág. &amp;P</oddHeader></headerFooter><tableParts count=\"1\"><tablePart r:id=\"rId3\"/></tableParts></worksheet>",
            "xl/worksheets/_rels/sheet1.xml.rels": rels([("rId1", "hyperlink", "mailto:maria.lopez@cole.es", true), ("rId2", "comments", "../comments1.xml", false), ("rId3", "table", "../tables/table1.xml", false)]),
            "xl/tables/table1.xml": "<table \(SML) id=\"1\" name=\"Tabla1\" displayName=\"Tabla1\" ref=\"A1:F3\"><autoFilter ref=\"A1:F3\"/><tableColumns count=\"6\"><tableColumn id=\"1\" name=\"Apellidos\"/><tableColumn id=\"2\" name=\"Nombre\"/><tableColumn id=\"3\" name=\"Email\"/><tableColumn id=\"4\" name=\"Nota\"/><tableColumn id=\"5\" name=\"Obs\"/><tableColumn id=\"6\" name=\"María López García\"/></tableColumns></table>",
            "xl/worksheets/sheet2.xml": "<worksheet \(SML)><sheetData><row r=\"1\"><c r=\"A1\"><f>\"Nota de \"&amp;\"María López García\"</f><v>1</v></c></row></sheetData></worksheet>",
            "xl/comments1.xml": "<comments \(SML)><authors><author>Profe Secreto</author></authors><commentList><comment ref=\"D2\" authorId=\"0\"><text><r><t>Hablar con Mar</t></r><r><t>ía López García</t></r></text></comment></commentList></comments>",
            "xl/charts/chart1.xml": "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:f>'María López García'!$A$1</c:f><c:strCache><c:pt idx=\"0\"><c:v>María López García</c:v></c:pt></c:strCache></c:chartSpace>",
            "xl/pivotCache/pivotCacheDefinition1.xml": "<pivotCacheDefinition \(SML) r:id=\"rId1\" refreshedBy=\"Profe Secreto\"><cacheSource type=\"worksheet\"><worksheetSource ref=\"A1:F3\" sheet=\"María López García\"/></cacheSource><cacheFields count=\"1\"><cacheField name=\"Nombre\"><sharedItems count=\"2\"><s v=\"María\"/><s v=\"Pedro\"/></sharedItems></cacheField></cacheFields></pivotCacheDefinition>",
            "xl/pivotCache/_rels/pivotCacheDefinition1.xml.rels": rels([("rId1", "pivotCacheRecords", "pivotCacheRecords1.xml", false)]),
            "xl/pivotCache/pivotCacheRecords1.xml": "<pivotCacheRecords \(SML) count=\"1\"><r><s v=\"López García\"/></r></pivotCacheRecords>",
        ])
    }

    func testWorkbookHasNoHiddenLeaks() throws {
        let src = try leakyWorkbook()
        let v = try makeVault()
        let pre = try Anonymizer.anonymize(try DocumentLoader.load(src), vault: v.simulationCopy(), options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: try DocumentLoader.load(src))))
        XCTAssertTrue(pre.findings.contains { $0.word == "Pedro" && $0.place.contains("E2") })
        let doc = try DocumentLoader.load(src)
        let o = AnonymizeOptions(plans: Anonymizer.suggestPlans(for: doc), decisions: Self.defaults(pre.findings))
        let rep = try Anonymizer.anonymize(doc, vault: v, options: o)
        try v.save()
        XCTAssertEqual(rep.left, 0)
        XCTAssertEqual(v.students.map(\.name), ["María López García", "Pedro Ruiz Gil"])
        let out = file("b.xlsx")
        try doc.write(to: out)
        try assertValidPackage(out)
        try assertNoLeak(out, ["María", "López", "Pedro", "Ruiz Gil", "cole.es", "612345678", "Secreto", "miniatura"])
        XCTAssertTrue(LeakScanner.scan(out, students: v.students).isEmpty)
        XCTAssertFalse(LeakScanner.scan(src, students: v.students).isEmpty, "la verificación tiene que detectar el original")

        let parts = try contents(out)
        XCTAssertTrue(parts["xl/workbook.xml"]!.contains("name=\"ALU-001\""))
        XCTAssertTrue(parts["xl/workbook.xml"]!.contains("'ALU-001'!$A$1"))
        XCTAssertTrue(parts["xl/charts/chart1.xml"]!.contains("'ALU-001'!$A$1"))
        XCTAssertTrue(parts["xl/worksheets/sheet1.xml"]!.contains("'ALU-001'!A1+Tabla1[[#Totals],[ALU-001]]"))
        XCTAssertTrue(parts["xl/tables/table1.xml"]!.contains("name=\"ALU-001\""))
        XCTAssertTrue(parts["xl/styles.xml"]!.contains("Georgia"))
        XCTAssertTrue(parts["xl/pivotCache/pivotCacheDefinition1.xml"]!.contains("refreshOnLoad=\"1\""))
        XCTAssertNil(parts["xl/pivotCache/pivotCacheRecords1.xml"])
        let again = try DocumentLoader.load(out)
        XCTAssertEqual(again.sheets[0].text(0, 5), "ALU-001", "el encabezado y la columna de la tabla deben coincidir")

        // Ida y vuelta.
        let back = try DocumentLoader.load(out)
        _ = try Revealer.reveal(back, vault: v)
        let rev = file("c.xlsx")
        try back.write(to: rev)
        try assertValidPackage(rev)
        let r = try contents(rev)
        XCTAssertTrue(r["xl/workbook.xml"]!.contains("name=\"María López García\""))
        XCTAssertTrue(r["xl/tables/table1.xml"]!.contains("name=\"María López García\""))
        XCTAssertEqual(try DocumentLoader.load(rev).sheets[0].text(1, 0), "López García")
        XCTAssertEqual(try DocumentLoader.load(rev).sheets[0].text(1, 1), "María")
        XCTAssertEqual(try DocumentLoader.load(rev).sheets[0].text(1, 4), "Se sienta con Pedro Ruiz Gil")
    }

    /// Una etiqueta con corchetes en el título de una columna no puede romper las fórmulas que la usan.
    func testBracketLabelsInFormulas() throws {
        let v = try makeVault(["Ana Gil"])
        try v.addTerm(.hide, "IES Cervantes", label: "CENTRO")
        let r = v.redactor()
        var f = FormulaRewriter(redactor: r)
        f.columns = ["IES Cervantes": "[CENTRO]", "Otra": "ALU-001"]
        XCTAssertEqual(f.rewrite("SUM(T1[IES Cervantes])+T1[[#Totals],[Otra]]"), "SUM(T1['[CENTRO']])+T1[[#Totals],[ALU-001]]")
        XCTAssertEqual(f.rewrite("'[Datos IES Cervantes.xlsx]Hoja'!A1&\"IES Cervantes\""), "'[Datos CENTRO.xlsx]Hoja'!A1&\"[CENTRO]\"")
    }

    func testPrefixedNamespaceWorkbook() throws {
        let x = "xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(RELNS)\""
        let src = try package("p.xlsx", [
            "[Content_Types].xml": contentTypes(["xl/workbook.xml", "xl/worksheets/sheet1.xml", "xl/sharedStrings.xml"]),
            "_rels/.rels": rels([("rId1", "officeDocument", "/xl/workbook.xml", false)]),
            "xl/workbook.xml": "<x:workbook \(x)><x:sheets><x:sheet name=\"A\" sheetId=\"1\" r:id=\"rId1\"/></x:sheets></x:workbook>",
            "xl/_rels/workbook.xml.rels": rels([("rId1", "worksheet", "/xl/worksheets/sheet1.xml", false), ("rId2", "sharedStrings", "sharedStrings.xml", false)]),
            "xl/sharedStrings.xml": "<x:sst \(x)><x:si><x:t>Alumno</x:t></x:si><x:si><x:r><x:t>Ana </x:t></x:r><x:r><x:t>Gil</x:t></x:r></x:si></x:sst>",
            "xl/worksheets/sheet1.xml": "<x:worksheet \(x)><x:sheetData><x:row><x:c t=\"s\"><x:v>0</x:v></x:c></x:row><x:row><x:c t=\"s\"><x:v>1</x:v></x:c></x:row></x:sheetData></x:worksheet>",
        ])
        let v = try makeVault()
        let doc = try DocumentLoader.load(src)
        _ = try Anonymizer.anonymize(doc, vault: v, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: doc)))
        let out = file("q.xlsx")
        try doc.write(to: out)
        try assertValidPackage(out)
        try assertNoLeak(out, ["Ana", "Gil"])
        let again = try DocumentLoader.load(out)
        XCTAssertEqual(again.sheets[0].text(1, 0), "ALU-001")
        XCTAssertTrue(Vault.isBackupHeader(again.sheets[0].text(0, 1)))
    }

    func testSeveralSheetsAndHeaderRow() throws {
        let sheet = "<worksheet \(SML)><sheetData><row r=\"1\">\(inline("A1", "IES Ejemplo"))</row><row r=\"3\">\(inline("A3", "Alumno/a"))\(inline("B3", "F. nacimiento"))\(inline("C3", "Nota"))</row><row r=\"4\">\(inline("A4", "Gil Moreno, Ana"))<c r=\"B4\"><v>40302</v></c><c r=\"C4\"><v>7</v></c></row></sheetData></worksheet>"
        let src = try package("m.xlsx", [
            "[Content_Types].xml": contentTypes(["xl/workbook.xml", "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml"]),
            "_rels/.rels": rels([("rId1", "officeDocument", "xl/workbook.xml", false)]),
            "xl/workbook.xml": "<workbook \(SML)><sheets><sheet name=\"T1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"T2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>",
            "xl/_rels/workbook.xml.rels": rels([("rId1", "worksheet", "worksheets/sheet1.xml", false), ("rId2", "worksheet", "worksheets/sheet2.xml", false)]),
            "xl/worksheets/sheet1.xml": sheet, "xl/worksheets/sheet2.xml": sheet,
        ])
        let v = try makeVault()
        let doc = try DocumentLoader.load(src)
        let plans = Anonymizer.suggestPlans(for: doc)
        XCTAssertEqual(plans[0]?.headerRow, 2)
        XCTAssertEqual(plans.count, 2)
        _ = try Anonymizer.anonymize(doc, vault: v, options: AnonymizeOptions(plans: plans, group: "3ºB"))
        XCTAssertEqual(v.students.map(\.name), ["Ana Gil Moreno"])
        XCTAssertEqual(v.students[0].groups, ["3ºB"])
        XCTAssertEqual(doc.sheets[1].text(3, 0), "ALU-001")
        XCTAssertNotNil(Int(doc.sheets[0].text(3, 1)))
        XCTAssertLessThan(Int(doc.sheets[0].text(3, 1))!, 100)
    }

    /// Documento de Word mínimo, para otras pruebas.
    static func simpleDocx(_ t: TempCase, _ name: String, body: String) throws -> URL {
        try t.package(name, [
            "[Content_Types].xml": contentTypes(["word/document.xml"]),
            "_rels/.rels": rels([("rId1", "officeDocument", "word/document.xml", false)]),
            "word/document.xml": "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>\(body)</w:body></w:document>",
        ])
    }

    let W = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"\(RELNS)\""

    func docx(_ name: String, body: String, extra: [String: String] = [:], docRels: String? = nil) throws -> URL {
        var parts = [
            "[Content_Types].xml": contentTypes(["word/document.xml", "docProps/core.xml"] + extra.keys.filter { !$0.hasSuffix(".rels") && $0.hasSuffix(".xml") }.sorted()),
            "_rels/.rels": rels([("rId1", "officeDocument", "word/document.xml", false), ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml", false)]),
            "word/document.xml": "<w:document \(W)><w:body>\(body)</w:body></w:document>",
            "docProps/core.xml": "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Informe de María López García</dc:title><dc:creator>María López García</dc:creator></cp:coreProperties>",
        ]
        parts.merge(extra) { $1 }
        if let docRels { parts["word/_rels/document.xml.rels"] = docRels }
        return try package(name, parts)
    }

    func testWordDocument() throws {
        let body = "<w:p><w:r><w:t>Alumna: Ma</w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>ría Ló</w:t></w:r><w:r><w:t xml:space=\"preserve\">pez García </w:t></w:r></w:p>"
            + "<w:p><w:r><w:t>López García,</w:t><w:tab/><w:t>María</w:t></w:r></w:p>"
            + "<w:p><w:del w:author=\"María López García\"><w:r><w:delText>Nota de María López García</w:delText></w:r></w:del></w:p>"
            + "<w:p><w:hyperlink r:id=\"rId9\"><w:r><w:t>escríbele</w:t></w:r></w:hyperlink><w:r><w:instrText>HYPERLINK \"mailto:maria@cole.es\"</w:instrText></w:r></w:p>"
            + "<w:p><w:r><w:t>Con Pedro en clase</w:t></w:r></w:p>"
        let src = try docx("a.docx", body: body, extra: [
            "word/comments.xml": "<w:comments \(W)><w:comment w:id=\"0\" w:author=\"Pedro Ruiz Gil\" w:initials=\"PRG\"><w:p><w:r><w:t>María López García mejora</w:t></w:r></w:p></w:comment></w:comments>",
            "word/footer1.xml": "<w:ftr \(W)><w:p><w:r><w:t>María López García · 612 345 678</w:t></w:r></w:p></w:ftr>",
        ], docRels: rels([("rId9", "hyperlink", "mailto:maria@cole.es", true)]))
        let v = try makeVault(["María López García", "Pedro Ruiz Gil"])
        let r1 = Redactor(students: v.students)
        _ = try OOXMLText.redact(src: src, dst: nil, redactor: r1, policy: RedactionPolicy())
        XCTAssertEqual(r1.findings.map(\.word), ["Pedro"])
        let out = file("b.docx")
        let r2 = Redactor(students: v.students, decisions: Self.defaults(r1.findings))
        _ = try OOXMLText.redact(src: src, dst: out, redactor: r2, policy: RedactionPolicy())
        try assertValidPackage(out)
        try assertNoLeak(out, ["María", "López", "Pedro", "Ruiz", "PRG", "cole.es", "612 345"])
        let d = try contents(out)["word/document.xml"]!
        XCTAssertTrue(d.contains("Alumna: ALU-001"))
        XCTAssertTrue(d.contains("<w:b/>"), "se conserva el formato")
        XCTAssertTrue(d.contains("Con ALU-002 en clase"))
        XCTAssertTrue(LeakScanner.scan(out, students: v.students).isEmpty)
        let back = file("c.docx")
        XCTAssertGreaterThan(try OOXMLText.reveal(src: out, dst: back, replacer: CodeReplacer(vault: v)), 3)
        XCTAssertTrue(try contents(back)["word/document.xml"]!.contains("Alumna: María López García"))
    }

    /// Word hecho por Apple (textutil), leído después por Apple: un lector independiente.
    func testDocxFromAppleRoundTrip() throws {
        let html = try write("t.html", "<meta charset=utf-8><h1>Informe</h1><p>Alumna: <b>María</b> López García.</p><p>Texto sin nombres, con ñ y €.</p>")
        let src = file("t.docx"), out = file("o.docx"), txt = file("o.txt")
        try Shell.run("/usr/bin/textutil", ["-convert", "docx", "-output", src.path, html.path])
        let v = try makeVault(["María López García"])
        _ = try OOXMLText.redact(src: src, dst: out, redactor: Redactor(students: v.students), policy: RedactionPolicy())
        try Shell.run("/usr/bin/textutil", ["-convert", "txt", "-output", txt.path, out.path])
        let t = try String(contentsOf: txt, encoding: .utf8)
        XCTAssertTrue(t.contains("Alumna: ALU-001."), t)
        XCTAssertTrue(t.contains("con ñ y €"))
    }

    /// Plantillas reales de Microsoft Office, si está instalado: no se deben estropear.
    func testRealOfficeTemplates() throws {
        let word = "/Applications/Microsoft Word.app/Contents/Resources"
        let excel = "/Applications/Microsoft Excel.app/Contents/Resources/es.lproj/Add-Ins/Solver.xlam"
        var tested = 0
        let v = try makeVault(["María López García", "Georgia Ruiz Gil"])
        for rel in ["es.lproj/Document Elements/Cover Pages.dotx", "es.lproj/Document Elements/Headers.dotx", "es.lproj/Document Elements/Tables.dotx", "QuickStyles/Fancy.dotx"] {
            let u = URL(fileURLWithPath: word + "/" + rel)
            guard FileManager.default.fileExists(atPath: u.path) else { continue }
            let out = file(u.lastPathComponent)
            _ = try OOXMLText.redact(src: u, dst: out, redactor: Redactor(students: v.students), policy: RedactionPolicy())
            try assertValidPackage(out)
            XCTAssertEqual(Set(try contents(u).keys.filter { !$0.hasPrefix("docProps/thumb") }), Set(try contents(out).keys), rel)
            tested += 1
        }
        if FileManager.default.fileExists(atPath: excel) {
            let src = file("s.xlsm")
            try FileManager.default.copyItem(atPath: excel, toPath: src.path)
            let doc = try DocumentLoader.load(src)
            _ = try Anonymizer.redactAll(doc, redactor: Redactor(students: v.students), policy: RedactionPolicy())
            let out = file("s2.xlsm")
            try doc.write(to: out)
            try assertValidPackage(out)
            let again = try DocumentLoader.load(out)
            XCTAssertEqual(again.sheets.map(\.name), try DocumentLoader.load(src).sheets.map(\.name))
            tested += 1
        }
        try XCTSkipIf(tested == 0, "Microsoft Office no está instalado")
    }

    func testPowerPoint() throws {
        let a = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
        let src = try package("a.pptx", [
            "[Content_Types].xml": contentTypes(["ppt/presentation.xml", "ppt/slides/slide1.xml", "ppt/commentAuthors.xml"]),
            "_rels/.rels": rels([("rId1", "officeDocument", "ppt/presentation.xml", false)]),
            "ppt/presentation.xml": "<p:presentation \(a)/>",
            "ppt/slides/slide1.xml": "<p:sld \(a)><p:cNvPr id=\"1\" name=\"Foto\" descr=\"María López García\"/><a:p><a:r><a:t>María </a:t></a:r><a:r><a:t>López García</a:t></a:r></a:p></p:sld>",
            "ppt/commentAuthors.xml": "<p:cmAuthorLst \(a)><p:cmAuthor id=\"1\" name=\"Pedro Ruiz Gil\" initials=\"PR\"/></p:cmAuthorLst>",
        ])
        let v = try makeVault(["María López García", "Pedro Ruiz Gil"])
        let out = file("b.pptx")
        _ = try OOXMLText.redact(src: src, dst: out, redactor: Redactor(students: v.students), policy: RedactionPolicy())
        try assertValidPackage(out)
        try assertNoLeak(out, ["María", "López", "Pedro", "\"PR\""])
    }
}
