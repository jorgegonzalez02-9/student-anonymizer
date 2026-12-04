import XCTest
@testable import AnonCore

/// Listas propias, perfiles y comparación lado a lado.
final class ListTests: TempCase {
    // MARK: Tapar siempre

    func testHiddenWords() throws {
        let v = try makeVault(["María López García"])
        XCTAssertEqual(try v.addTerm(.hide, "IES Miguel de Cervantes", label: "centro").label, "[CENTRO]")
        XCTAssertEqual(try v.addTerm(.hide, "926 123 456").label, "[OCULTO-1]")
        XCTAssertEqual(try v.addTerm(.hide, "Pitu", label: "alu-001").label, "ALU-001")
        let r = v.redactor()
        for t in ["IES Miguel de Cervantes", "ies miguel de cervantes", "IES_Miguel_de_Cervantes", "IESMigueldeCervantes", "I.E.S. Miguel de Cervantes", "IES  Miguel\nde Cervantes"] {
            XCTAssertEqual(r.replace(in: "x \(t) 2").0, "x [CENTRO] 2", t)
        }
        XCTAssertEqual(r.replace(in: "Cervantes y miguel").0, "Cervantes y miguel", "solo la frase entera")
        XCTAssertEqual(r.replace(in: "IES Miguel de Cervantesco").0, "IES Miguel de Cervantesco", "solo palabras enteras")
        XCTAssertEqual(r.replace(in: "tel. 926123456 o 926-123-456").0, "tel. [OCULTO-1] o [OCULTO-1]")
        XCTAssertEqual(r.replace(in: "Hoy Pitu y María López García").0, "Hoy ALU-001 y ALU-001")
        XCTAssertTrue(r.usedCodes.contains("ALU-001"))
        // Se guarda cifrado y se recupera.
        XCTAssertFalse(try String(contentsOf: v.url, encoding: .utf8).contains("Cervantes"))
        XCTAssertEqual(try Vault.open(at: v.url, password: pw).terms.count, 3)
    }

    func testLabelsAreNotHiddenAgain() throws {
        let v = try makeVault()
        try v.addTerm(.hide, "Centro Educativo", label: "centro educativo")
        let once = v.redactor().replace(in: "El Centro Educativo abre").0
        XCTAssertEqual(once, "El [CENTRO EDUCATIVO] abre")
        XCTAssertEqual(v.redactor().replace(in: once).0, once)
        let u = try write("a.txt", once)
        XCTAssertTrue(LeakScanner.scan(u, students: [], terms: v.terms).isEmpty)
        XCTAssertFalse(LeakScanner.scan(try write("b.txt", "el centro educativo"), students: [], terms: v.terms).isEmpty)
    }

    func testHiddenWordsComeBack() throws {
        let v = try makeVault(["María López García"])
        try v.addTerm(.hide, "IES Cervantes", label: "CENTRO")
        try v.addTerm(.hide, "Calle Mayor 3", label: "SITIO")
        try v.addTerm(.hide, "Plaza Nueva 5", label: "SITIO")
        XCTAssertEqual(v.revealableLabels, ["[CENTRO]": "IES Cervantes"])
        let r = CodeReplacer(vault: v)
        XCTAssertEqual(r.replace(in: "ALU-001 estudia en el [centro], cerca de [SITIO]").0, "María López García estudia en el IES Cervantes, cerca de [SITIO]")
        // De otra bóveda, no se pone nada de esta.
        XCTAssertEqual(CodeReplacer(vault: v, foreign: true).replace(in: "[CENTRO]").0, "[CENTRO]")
    }

    func testLabelRules() throws {
        let v = try makeVault(["Ana Gil"])
        XCTAssertEqual(try v.normalizedLabel(" [mi centro] "), "[MI CENTRO]")
        XCTAssertEqual(try v.normalizedLabel("ALU-001"), "ALU-001")
        XCTAssertEqual(try v.normalizedLabel("ALU-099"), "[ALU-099]", "no es un código de la bóveda")
        XCTAssertThrowsError(try v.normalizedLabel("nombre"))
        XCTAssertThrowsError(try v.normalizedLabel("DNI"))
        XCTAssertThrowsError(try v.normalizedLabel("ana")) { XCTAssertTrue("\($0)".contains("labelHasName")) }
        XCTAssertThrowsError(try v.addTerm(.hide, "a"))
        try v.addTerm(.hide, "Pitufo", label: "ALU-001")
        XCTAssertThrowsError(try v.addTerm(.hide, "pitúfo"))
        XCTAssertThrowsError(try v.addTerm(.keep, "PITUFO"))
        try v.setLabel("mote", forTerm: v.terms[0].id)
        XCTAssertEqual(v.terms[0].label, "[MOTE]")
        try v.setLabel("ALU-001", forTerm: v.terms[0].id)
        try v.delete(codes: ["ALU-001"])
        XCTAssertTrue(v.terms.isEmpty, "el mote de un alumno borrado se borra con él")
    }

    // MARK: No tapar nunca

    func testKeptWords() throws {
        let v = try makeVault(["Rosa Moliner Cervantes", "María Moliner López"])
        XCTAssertEqual(v.redactor().matches(in: "La Rosa de Miguel de Cervantes").count, 0)
        func words(_ t: String) -> [String] {
            let r = v.redactor()
            _ = r.replace(in: t)
            return r.findings.map(\.word)
        }
        XCTAssertEqual(words("La Rosa y Cervantes"), ["Rosa", "Cervantes"])
        try v.addTerm(.keep, "Miguel de Cervantes")
        try v.addTerm(.keep, "Biblioteca María Moliner")
        try v.addTerm(.keep, "secretaria@cole.es")
        XCTAssertEqual(words("Miguel de Cervantes y Cervantes"), ["Cervantes"], "solo dentro de la frase")
        XCTAssertEqual(v.redactor().replace(in: "La biblioteca María Moliner").0, "La biblioteca María Moliner")
        XCTAssertEqual(v.redactor().replace(in: "Con María Moliner").0, "Con ALU-002")
        XCTAssertEqual(v.redactor().replace(in: "La biblioteca María Moliner López").0, "La biblioteca ALU-002", "el nombre completo manda")
        XCTAssertEqual(v.redactor().replace(in: "Escribe a secretaria@cole.es o a rosa@cole.es").0, "Escribe a secretaria@cole.es o a [CORREO-1]")
        XCTAssertThrowsError(try v.addTerm(.keep, "maría moliner lópez")) { XCTAssertTrue("\($0)".contains("termIsStudent")) }
        XCTAssertTrue(LeakScanner.scan(try write("a.txt", "Biblioteca María Moliner"), students: v.students, terms: v.terms).isEmpty)
        XCTAssertFalse(LeakScanner.scan(try write("a.txt", "Biblioteca María Moliner"), students: v.students).isEmpty)
        try v.addTerm(.keep, "Rosa")
        XCTAssertEqual(words("La Rosa y Cervantes"), ["Cervantes"])
        XCTAssertEqual(v.redactor().replace(in: "Rosa Moliner").0, "ALU-001", "con apellido se sigue tapando")
    }

    func testOverlapsNeverLeaveHalfAName() throws {
        let v = try makeVault(["María López García"])
        try v.addTerm(.hide, "García Instituto", label: "X1")
        let r = v.redactor()
        XCTAssertEqual(r.replace(in: "María López García Instituto").0, "ALU-001 Instituto", "gana lo más largo")
        try v.addTerm(.hide, "García Instituto de Educación Secundaria", label: "X2")
        let r2 = v.redactor()
        let t = r2.replace(in: "María López García Instituto de Educación Secundaria").0
        XCTAssertTrue(t.hasSuffix("[X2]") && !t.contains("García"), t)
        XCTAssertFalse(t.contains("López"), "lo que sobra del nombre no se queda a la vista: \(t)")
    }

    func testListsApplyEverywhere() throws {
        _ = try write("c/Notas IES Cervantes.csv", "Alumno;Centro;Nota\nMaría López García;IES Cervantes;8\n")
        _ = try write("c/acta.txt", "Acta del IES Cervantes. Pitu falta.\n")
        _ = try writePDF("c/doc.pdf", "Documento del IES Cervantes de este curso escolar")
        let v = try makeVault(["María López García"])
        try v.addTerm(.hide, "IES Cervantes", label: "CENTRO")
        try v.addTerm(.hide, "Pitu", label: "ALU-001")
        let rep = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions())
        XCTAssertEqual(rep.failures.count, 0)
        XCTAssertEqual(try String(contentsOf: file("s/acta.txt"), encoding: .utf8), "Acta del [CENTRO]. ALU-001 falta.\n")
        XCTAssertTrue(try String(contentsOf: file("s/Notas [CENTRO].csv"), encoding: .utf8).contains("ALU-001;[CENTRO];8"))
        XCTAssertTrue(try pdfText(file("s/doc.pdf"))[0].contains("[CENTRO]"))
        _ = try FolderRevealer.run(source: file("s"), destination: file("r"), vault: v)
        XCTAssertEqual(try String(contentsOf: file("r/acta.txt"), encoding: .utf8), "Acta del IES Cervantes. María López García falta.\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("r/Notas IES Cervantes.csv").path))
    }

    func testBigTextIsFast() throws {
        let v = try makeVault((0..<200).map { "Nombre\(["a", "b", "c", "d"][$0 % 4])uno Apellido\(["e", "f", "g", "h", "i"][$0 % 5])dos Tercero\($0)" })
        try v.addTerm(.hide, "IES Cervantes", label: "CENTRO")
        try v.addTerm(.keep, "Rosa")
        let text = (0..<20_000).map { "Línea \($0) del IES Cervantes con una Rosa y Nombreauno Apellidoedos" }.joined(separator: "\n")
        let t = Date()
        _ = v.redactor().replace(in: text)
        XCTAssertLessThan(Date().timeIntervalSince(t), 30)
    }

    func testAdoptKeepsListsAndHistory() throws {
        let v = try makeVault(["Ana Gil"])
        let draft = v.simulationCopy()
        draft.code(forName: "Luis Paz")
        try draft.log(HistoryEntry(action: .anonymizeFile, item: "a", codes: []))
        try v.addTerm(.keep, "Rosa")
        try v.log(HistoryEntry(action: .revealText, item: "b", codes: []))
        try v.adopt(draft)
        XCTAssertEqual(v.students.count, 2)
        XCTAssertEqual(v.terms.count, 1)
        XCTAssertEqual(Set(v.history.map(\.item)), ["a", "b"])
    }

    // MARK: Perfiles

    private func csv(_ text: String, _ name: String = "p.csv") throws -> TabularDocument { try DocumentLoader.load(try write(name, text)) }

    func testProfileRemembersColumns() throws {
        let v = try makeVault()
        let d = try csv("IES X;;;;\nAlumno;Expediente;Observaciones;Nota;Nota\nAna Gil;123;secreto;7;8\n")
        let plans = [0: SheetPlan(headerRow: 1, roles: [0: .name, 1: .clear, 2: .clear, 4: .clear])]
        try v.saveProfile(ColumnProfile(name: "Delphos", doc: d, plans: plans, addBackup: false, group: "3ºB"))
        XCTAssertFalse(try String(contentsOf: v.url, encoding: .utf8).contains("expediente"))

        // Mismo tipo, con las columnas en otro orden, otra fila y una columna nueva.
        let e = try csv("Título\nOtra línea\nNOTA;Alumno;Observaciones;Expediente;Nota;DNI;Tutor\n5;Luis Paz;x;9;6;12345678Z;Z\n")
        XCTAssertEqual(ColumnProfile.best(for: e, in: v.profiles)?.name, "Delphos")
        let p = try XCTUnwrap(v.plans(for: e)[0])
        XCTAssertEqual(p.headerRow, 2)
        XCTAssertEqual(p.roles, [1: .name, 2: .clear, 3: .clear, 4: .clear, 5: .clear], "la columna que no conoce (DNI) se trata como siempre")

        // Otro tipo de archivo: no se aplica.
        let f = try csv("Alumno;Nota;Trimestre;Faltas;Retrasos;Amonestaciones;Grupo;Aula\nAna Gil;1;1;1;1;1;1;1\n")
        XCTAssertNil(ColumnProfile.best(for: f, in: v.profiles))
        XCTAssertEqual(v.plans(for: f)[0]?.roles, [0: .name])
    }

    func testProfilesAreReplacedRenamedAndDeleted() throws {
        let v = try makeVault()
        let d = try csv("Alumno;Nota\nAna Gil;7\n")
        try v.saveProfile(ColumnProfile(name: "Notas", doc: d, plans: [0: SheetPlan(headerRow: 0, roles: [0: .name])]))
        try v.saveProfile(ColumnProfile(name: "notas", doc: d, plans: [0: SheetPlan(headerRow: 0, roles: [0: .name, 1: .clear])]))
        XCTAssertEqual(v.profiles.count, 1)
        XCTAssertEqual(v.plans(for: d)[0]?.roles, [0: .name, 1: .clear])
        try v.saveProfile(ColumnProfile(name: "Otro", doc: d, plans: [0: SheetPlan(headerRow: 0, roles: [0: .name])]))
        XCTAssertEqual(ColumnProfile.best(for: d, in: v.profiles)?.name, "Otro", "a igualdad, el más reciente")
        XCTAssertThrowsError(try v.renameProfile(v.profiles[1].id, to: "NOTAS"))
        try v.renameProfile(v.profiles[1].id, to: "Lista")
        try v.deleteProfile(v.profiles[0].id)
        XCTAssertEqual(try Vault.open(at: v.url, password: pw).profiles.map(\.name), ["Lista"])
    }

    func testProfileWithoutHeaders() throws {
        let d = try csv("Ana Gil;7;x\nLuis Paz;8;y\n")
        let p = ColumnProfile(name: "Sin títulos", doc: d, plans: [0: SheetPlan(headerRow: SheetPlan.noHeader, roles: [0: .name, 2: .clear])])
        XCTAssertNil(ColumnProfile.best(for: d, in: [p]), "sin títulos no se aplica solo")
        let e = try csv("Eva Sol;1;z\n", "q.csv")
        XCTAssertEqual(p.plans(for: e)[0], SheetPlan(headerRow: -1, roles: [0: .name, 2: .clear]))
    }

    func testProfileIsUsedInFolders() throws {
        let v = try makeVault()
        let u = try write("c/lista.csv", "Quién;Comentario;Nota\nAna Gil Moreno;algo;7\n")
        let d = try DocumentLoader.load(u)
        XCTAssertTrue(v.plans(for: d).isEmpty, "sin perfil, la app no sabe cuál es la columna del nombre")
        try v.saveProfile(ColumnProfile(name: "Raro", doc: d, plans: [0: SheetPlan(headerRow: 0, roles: [0: .name, 1: .clear])]))
        _ = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions())
        XCTAssertTrue(try String(contentsOf: file("s/lista.csv"), encoding: .utf8).contains("ALU-001;;7"))
    }

    // MARK: Lado a lado

    func testCompareSheetsAndText() throws {
        let v = try makeVault()
        let src = try write("a.csv", "Alumno;Nota\nMaría López García;8\nPedro Ruiz Gil;5\n")
        let d = try DocumentLoader.load(src)
        _ = try Anonymizer.anonymize(d, vault: v, options: AnonymizeOptions(plans: v.plans(for: d)))
        try d.write(to: file("b.csv"))
        guard case .sheets(let pairs, let other) = try Comparison.load(original: src, copy: file("b.csv")) else { return XCTFail() }
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs[0].before.text(1, 0), "María López García")
        XCTAssertEqual(pairs[0].after.text(1, 0), "ALU-001")
        XCTAssertEqual(pairs[0].changedRows, [0, 1, 2], "la fila 0 gana la columna de respaldo")
        XCTAssertTrue(other.isEmpty)

        let t = try write("t.txt", "Uno\nMaría\nLópez García\nTres\n")
        _ = try FolderAnonymizer.run(source: t, destination: file("t2.txt"), vault: v, options: FolderOptions())
        guard case .lines(let l) = try Comparison.load(original: t, copy: file("t2.txt")) else { return XCTFail() }
        XCTAssertEqual(l.filter { !$0.changed }.map(\.before), ["Uno", "Tres"])
        XCTAssertTrue(l.contains { $0.after == "ALU-001" })
    }

    func testCompareWord() throws {
        let v = try makeVault(["María López García"])
        let src = try OfficeTests.simpleDocx(self, "a.docx", body: "<w:p><w:r><w:t>Hola</w:t></w:r></w:p><w:p><w:r><w:t>Alumna: Mar</w:t></w:r><w:r><w:t>ía López García</w:t></w:r></w:p><w:p/>")
        _ = try FolderAnonymizer.run(source: src, destination: file("b.docx"), vault: v, options: FolderOptions())
        guard case .lines(let l) = try Comparison.load(original: src, copy: file("b.docx")) else { return XCTFail() }
        XCTAssertEqual(l.map(\.before), ["Hola", "Alumna: María López García"])
        XCTAssertEqual(l.map(\.after), ["Hola", "Alumna: ALU-001"])
        XCTAssertEqual(l.map(\.place), ["documento", "documento"])
    }

    func testPageSource() throws {
        let p = try XCTUnwrap(PageSource(try writeTrapPDF("t.pdf")))
        XCTAssertEqual(p.count, 3)
        let i = try XCTUnwrap(p.image(1, maxSide: 600))
        XCTAssertEqual(i.width, 600)
        XCTAssertLessThan(i.height, 600)
        XCTAssertNil(p.image(9, maxSide: 600))
        XCTAssertNil(PageSource(try write("x.pdf", "nada")))
    }

    func testStageDelivers() throws {
        var stage: Stage? = try Stage()
        let s = stage!.dir
        let a = s.appendingPathComponent("a.txt")
        try Data("uno".utf8).write(to: a)
        try Stage.deliver(a, to: file("final.txt"))
        let b = s.appendingPathComponent("b.txt")
        try Data("dos".utf8).write(to: b)
        try Stage.deliver(b, to: file("final.txt"))
        XCTAssertEqual(try String(contentsOf: file("final.txt"), encoding: .utf8), "dos")
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.path))
        stage = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.path), "la carpeta temporal se borra sola")
    }
}
