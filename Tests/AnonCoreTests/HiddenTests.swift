import XCTest
@testable import AnonCore

/// Datos tapados con número («[TELÉFONO-1]»), que al revelar vuelven a ser lo que eran.
final class HiddenTests: TempCase {
    private let text = "DNI 12345678Z, tel. 612 34 56 78 y 612345678, correo ana@cole.es, cuenta ES91 2100 0418 4502 0005 1332, nacida el 4/5/2010"

    func testNumberedLabelsComeBack() throws {
        let v = try makeVault(["María López García"])
        let out = v.redactor().replace(in: text).0
        XCTAssertTrue(out.hasPrefix("DNI [DNI-1], tel. [TELÉFONO-1] y [TELÉFONO-1], correo [CORREO-1], cuenta [IBAN-1], nacida el ["), out)
        XCTAssertNotNil(out.range(of: "\\[[0-9]+ años-1\\]$", options: .regularExpression), out)
        XCTAssertEqual(v.hiddenCount, 5, "el mismo teléfono escrito de dos formas es el mismo dato")
        try v.save()
        XCTAssertFalse(try String(contentsOf: v.url, encoding: .utf8).contains("612"), "se guarda cifrado")
        let back = CodeReplacer(vault: try Vault.open(at: v.url, password: pw)).replace(in: out).0
        XCTAssertEqual(back, text.replacingOccurrences(of: "y 612345678", with: "y 612 34 56 78"))
        // Otro teléfono, otro número.
        XCTAssertEqual(v.redactor().replace(in: "o 699 11 22 33").0, "o [TELÉFONO-2]")
    }

    func testMasksAreNumberedToo() throws {
        let v = try makeVault(["Pedro Ruiz Gil", "Pedro Sanz Paz"])
        let r1 = v.redactor()
        _ = r1.at("x").replace(in: "Habla con Pedro y con Laura Martínez")
        let d = Dictionary(r1.findings.map { ($0.id, Decision.mask) }, uniquingKeysWith: { a, _ in a })
        var p = RedactionPolicy()
        p.detectPeople = true
        let r2 = v.redactor(policy: p, decisions: d)
        _ = r2.at("x").replace(in: "Habla con Pedro y con Laura Martínez")
        let all = Dictionary(r2.findings.map { ($0.id, Decision.mask) }, uniquingKeysWith: { a, _ in a })
        let out = v.redactor(policy: p, decisions: all).at("x").replace(in: "Habla con Pedro y con Laura Martínez").0
        // Sin el reconocimiento de nombres de macOS, Laura no se detecta, pero la numeración y la vuelta atrás se siguen probando.
        XCTAssertEqual(out, Redactor.canDetectPeople ? "Habla con [NOMBRE-1] y con [NOMBRE-2]" : "Habla con [NOMBRE-1] y con Laura Martínez")
        XCTAssertEqual(CodeReplacer(vault: v).replace(in: out).0, "Habla con Pedro y con Laura Martínez")
    }

    func testWhatTheAIMayChange() throws {
        let v = try makeVault()
        _ = v.redactor().replace(in: "tel. 612 34 56 78")
        let r = CodeReplacer(vault: v)
        for t in ["[TELÉFONO-1]", "[telefono-1]", "[TELÉFONO 1]", "[TELÉFONO\u{2011}1]", "[ TELÉFONO - 1 ]"] {
            XCTAssertEqual(r.replace(in: "x \(t) y").0, "x 612 34 56 78 y", t)
        }
        XCTAssertEqual(r.replace(in: "[TELÉFONO-7] [NOMBRE-1] [TELÉFONO]").0, "[TELÉFONO-7] [NOMBRE-1] [TELÉFONO]", "lo que no se conoce se queda igual")
    }

    func testCanBeTurnedOff() throws {
        let v = try makeVault()
        var p = RedactionPolicy()
        p.keepHidden = false
        XCTAssertEqual(v.redactor(policy: p).replace(in: "tel. 612 34 56 78").0, "tel. [TELÉFONO]")
        XCTAssertEqual(v.hiddenCount, 0)
    }

    func testNamesInsideBracketsAreStillChecked() throws {
        let v = try makeVault(["María López García"])
        XCTAssertEqual(v.redactor().replace(in: "[Grupo de María López García - 2]").0, "[Grupo de ALU-001 - 2]")
        let once = v.redactor().replace(in: "tel. 612 34 56 78, [NOMBRE-4]").0
        XCTAssertEqual(v.redactor().replace(in: once).0, once, "volver a pasarlo no cambia nada")
    }

    func testSpreadsheetRoundTrip() throws {
        let v = try makeVault()
        let src = try write("a.csv", "Alumno;Tutor;Teléfono del tutor\nMaría López García;Juan Pérez;612 34 56 78\n")
        let d = try DocumentLoader.load(src)
        _ = try Anonymizer.anonymize(d, vault: v, options: AnonymizeOptions(plans: [0: SheetPlan(headerRow: 0, roles: [0: .name])], addBackupColumn: false))
        XCTAssertEqual(d.sheets[0].text(1, 2), "[TELÉFONO-1]")
        try d.write(to: file("b.csv"))
        let back = try DocumentLoader.load(file("b.csv"))
        _ = try Revealer.reveal(back, vault: v)
        XCTAssertEqual(back.sheets[0].text(1, 2), "612 34 56 78")
        XCTAssertEqual(back.sheets[0].text(1, 0), "María López García")
    }

    func testFolderBackupBringsThemBack() throws {
        _ = try write("c/acta.txt", "Llamar al 612 34 56 78. DNI 12345678Z.\n")
        let v = try makeVault()
        _ = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions())
        XCTAssertEqual(try String(contentsOf: file("s/acta.txt"), encoding: .utf8), "Llamar al [TELÉFONO-1]. DNI [DNI-1].\n")
        // Bóveda perdida, otra con la misma contraseña.
        let fresh = try makeVault(file: "nueva.json")
        _ = try FolderRevealer.run(source: file("s"), destination: file("r"), vault: fresh)
        XCTAssertEqual(try String(contentsOf: file("r/acta.txt"), encoding: .utf8), "Llamar al 612 34 56 78. DNI 12345678Z.\n")
        XCTAssertEqual(fresh.redactor().replace(in: "612345678").0, "[TELÉFONO-1]", "y la bóveda nueva lo recuerda")
        // Bóveda de otra persona: solo con la contraseña de entonces.
        let other = try Vault.create(at: file("otra.json"), password: "otra-clave-distinta")
        _ = other.redactor().replace(in: "tel. 699 99 99 99")
        _ = try FolderRevealer.run(source: file("s"), destination: file("r2"), vault: other)
        XCTAssertEqual(try String(contentsOf: file("r2/acta.txt"), encoding: .utf8), "Llamar al [TELÉFONO-1]. DNI [DNI-1].\n", "nunca el teléfono de otra persona")
        _ = try FolderRevealer.run(source: file("s"), destination: file("r3"), vault: other, otherPassword: pw)
        XCTAssertEqual(try String(contentsOf: file("r3/acta.txt"), encoding: .utf8), "Llamar al 612 34 56 78. DNI 12345678Z.\n")
    }

    func testClearingNeverReusesNumbers() throws {
        let v = try makeVault()
        let out = v.redactor().replace(in: "tel. 612 34 56 78").0
        try v.clearHidden()
        XCTAssertEqual(v.hiddenCount, 0)
        XCTAssertEqual(CodeReplacer(vault: v).replace(in: out).0, out)
        XCTAssertEqual(v.redactor().replace(in: "tel. 699 11 22 33").0, "tel. [TELÉFONO-2]")
    }

    func testAdoptKeepsWhatWasSavedMeanwhile() throws {
        let v = try makeVault()
        let first = v.redactor().replace(in: "tel. 699 11 22 33").0
        let draft = v.simulationCopy()
        let a = draft.redactor().replace(in: "tel. 612 34 56 78").0
        try v.adopt(draft)
        XCTAssertEqual(CodeReplacer(vault: v).replace(in: first + " / " + a).0, "tel. 699 11 22 33 / tel. 612 34 56 78")

        // Si mientras tanto se da el mismo número a otro dato, ese número ya no se revela: mejor eso que revelar mal.
        let draft2 = v.simulationCopy()
        let b = draft2.redactor().replace(in: "tel. 655 00 00 00").0
        let c = v.redactor().replace(in: "tel. 677 00 00 00").0
        XCTAssertEqual(b.replacingOccurrences(of: "655 00 00 00", with: ""), c.replacingOccurrences(of: "677 00 00 00", with: ""))
        try v.adopt(draft2)
        XCTAssertEqual(CodeReplacer(vault: v).replace(in: b).0, b)
        XCTAssertEqual(v.redactor().replace(in: "tel. 600 00 00 00").0, "tel. [TELÉFONO-4]", "los números siguen sin repetirse")
    }

    func testDeletingAStudentForgetsThePiecesOfTheirName() throws {
        let v = try makeVault(["Pedro Ruiz Gil", "Ana Gil Moreno"])
        let r1 = v.redactor()
        _ = r1.at("x").replace(in: "con Pedro y con Ana")
        let d = Dictionary(r1.findings.map { ($0.id, Decision.mask) }, uniquingKeysWith: { a, _ in a })
        let out = v.redactor(decisions: d).at("x").replace(in: "con Pedro y con Ana").0
        XCTAssertEqual(out, "con [NOMBRE-1] y con [NOMBRE-2]")
        try v.delete(codes: ["ALU-001"])
        XCTAssertEqual(CodeReplacer(vault: v).replace(in: out).0, "con [NOMBRE-1] y con Ana")
    }

    func testHiddenLabelsCannotBeUsedAsOwnLabels() throws {
        let v = try makeVault()
        XCTAssertThrowsError(try v.addTerm(.hide, "Calle Mayor", label: "TELÉFONO-3"))
        XCTAssertThrowsError(try v.addTerm(.hide, "Calle Mayor", label: "nombre 2"))
        XCTAssertNoThrow(try v.addTerm(.hide, "Calle Mayor", label: "CALLE-2"))
    }
}
