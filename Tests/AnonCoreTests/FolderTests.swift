import XCTest
@testable import AnonCore

final class FolderTests: TempCase {
    func makeFolder() throws -> URL {
        let root = file("Tutoría María López García")
        _ = try write("Tutoría María López García/Lista 3ºB.csv", "Nombre;Apellidos;Email;Nota\nMaría;López García;maria@cole.es;8\nJosé Antonio;Fernández Rodríguez;jose@cole.es;6\n")
        _ = try write("Tutoría María López García/José Antonio Fernández Rodríguez/notas.txt", "Notas de José Antonio: 6\n")
        _ = try write("Tutoría María López García/María redacción.txt", "Redacción de María, tel. 612345678\n")
        _ = try write("Tutoría María López García/.oculto", "María López García")
        _ = try write("Tutoría María López García/datos.zip", "x")
        _ = try writePDF("Tutoría María López García/Examen LOPEZ GARCIA, MARIA.pdf", "Alumna: María López García")
        _ = try writePDF("Tutoría María López García/Rúbrica.pdf", "Criterios de evaluación del trabajo")
        _ = try writePNG("Tutoría María López García/foto.png", "José Antonio Fernández")
        return root
    }

    func names(_ u: URL) throws -> [String] {
        FolderWalker.allFiles(u).map { String($0.standardizedFileURL.path.dropFirst(u.standardizedFileURL.path.count + 1)).precomposedStringWithCanonicalMapping }.sorted()
    }

    func testFolderRoundTrip() throws {
        let src = try makeFolder()
        let original = try names(src)
        let v = try makeVault()
        let pre = try FolderAnonymizer.preview(source: src, vault: v, options: FolderOptions())
        XCTAssertEqual(v.students.count, 0, "la vista previa no toca la bóveda")
        XCTAssertEqual(pre.learnedNames, ["María López García", "José Antonio Fernández Rodríguez"])
        XCTAssertEqual(pre.rootNewName, "Tutoría ALU-001")
        // Nombres de pila sueltos: en el nombre del archivo y dentro.
        XCTAssertTrue(pre.findings.contains { $0.word == "María" && $0.place.contains("nombre del archivo") })
        XCTAssertTrue(pre.findings.contains { $0.word == "María" && $0.place == "texto" })

        var o = FolderOptions()
        o.group = "3ºB"
        o.decisions = Self.defaults(pre.findings)
        let out = file("salida")
        let rep = try FolderAnonymizer.run(source: src, destination: out, vault: v, options: o)
        XCTAssertEqual(rep.left, 0)
        XCTAssertEqual(try names(src), original, "el original no se toca")
        XCTAssertEqual(try names(out), ["ALU-001 redacción.txt", "ALU-002/notas.txt", "Examen ALU-001.pdf", "Lista 3ºB.csv", "Rúbrica.pdf", "datos.zip", "foto.png"].sorted())
        XCTAssertEqual(rep.covered.count, 2, "el PDF y la foto con nombres se copian tapados")
        XCTAssertEqual(rep.scannedClean.count, 1)
        XCTAssertEqual(rep.notReviewed.count, 1)
        XCTAssertEqual(rep.skippedHidden, 1)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("ALU-001 redacción.txt"), encoding: .utf8), "Redacción de ALU-001, tel. [TELÉFONO-1]\n")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("ALU-002/notas.txt"), encoding: .utf8), "Notas de ALU-002: 6\n")
        XCTAssertEqual(v.students[0].groups, ["3ºB"])

        let back = file("vuelta")
        _ = try FolderRevealer.run(source: out, destination: back, vault: v)
        XCTAssertEqual(try names(back), ["José Antonio Fernández Rodríguez/notas.txt", "Examen María López García.pdf", "Lista 3ºB.csv", "María López García redacción.txt", "Rúbrica.pdf", "datos.zip", "foto.png"].sorted())

        // Bóveda perdida: se recupera desde el respaldo oculto de la carpeta.
        let fresh = try makeVault(file: "nueva.json")
        let r2 = try FolderRevealer.run(source: out, destination: file("vuelta2"), vault: fresh)
        XCTAssertEqual(r2.restoredFromBackup, 2)
        XCTAssertEqual(try names(file("vuelta2")), try names(back))
    }

    func testSkipAndCopyModes() throws {
        let src = try makeFolder()
        var o = FolderOptions()
        o.scanMode = .skip
        let a = try FolderAnonymizer.run(source: src, destination: file("a"), vault: try makeVault(file: "1.json"), options: o)
        XCTAssertEqual(a.flagged.count, 2)
        XCTAssertFalse(try names(file("a")).contains { $0.hasPrefix("Examen") || $0 == "foto.png" })
        o.scanMode = .copy
        let b = try FolderAnonymizer.run(source: src, destination: file("b"), vault: try makeVault(file: "2.json"), options: o)
        XCTAssertEqual(b.flagged.count, 2)
        XCTAssertTrue(try names(file("b")).contains("Examen ALU-001.pdf"))
        XCTAssertTrue(try seen(file("b/Examen ALU-001.pdf")).contains("López"), "tal cual es tal cual")
    }

    func testUnreadableFilesAreNotCopied() throws {
        _ = try write("c/roto.docx", "esto no es un Word de María López García")
        _ = try write("c/roto.xlsx", "tampoco")
        let v = try makeVault(["María López García"])
        let rep = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions())
        XCTAssertEqual(rep.failures.count, 2)
        XCTAssertEqual(try names(file("s")), [])
    }

    func testNeverOverwrites() throws {
        _ = try write("c/a.txt", "hola")
        _ = try write("s/importante.txt", "no borrar")
        let v = try makeVault()
        XCTAssertThrowsError(try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions()))
        XCTAssertThrowsError(try FolderAnonymizer.run(source: file("c"), destination: file("c/dentro"), vault: v, options: FolderOptions()))
        XCTAssertThrowsError(try FolderAnonymizer.run(source: file("c/a.txt"), destination: file("c/a.txt"), vault: v, options: FolderOptions()))
        XCTAssertEqual(try String(contentsOf: file("s/importante.txt"), encoding: .utf8), "no borrar")
        XCTAssertEqual(try String(contentsOf: file("c/a.txt"), encoding: .utf8), "hola")
    }

    func testCancelRemovesPartialCopy() throws {
        for i in 0..<5 { _ = try write("c/a\(i).txt", "hola") }
        let v = try makeVault()
        var n = 0
        XCTAssertThrowsError(try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions()) { _ in
            n += 1
            if n > 2 { throw CancellationError() }
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("s").path))
    }

    func testSingleFile() throws {
        let src = try write("Trabajo de María López García.txt", "María López García y Pedro")
        let v = try makeVault(["María López García", "Pedro Ruiz Gil"])
        let pre = try FolderAnonymizer.preview(source: src, vault: v, options: FolderOptions())
        XCTAssertEqual(pre.rootNewName, "Trabajo de ALU-001.txt")
        XCTAssertEqual(pre.findings.map(\.word), ["Pedro"])
        var o = FolderOptions()
        o.decisions = Self.defaults(pre.findings)
        _ = try FolderAnonymizer.run(source: src, destination: file("x.txt"), vault: v, options: o)
        XCTAssertEqual(try String(contentsOf: file("x.txt"), encoding: .utf8), "ALU-001 y ALU-002")
        _ = try FolderRevealer.run(source: file("x.txt"), destination: file("y.txt"), vault: v)
        XCTAssertEqual(try String(contentsOf: file("y.txt"), encoding: .utf8), "María López García y Pedro Ruiz Gil")
    }

    func testNameCollisions() throws {
        _ = try write("c/María López García.txt", "1")
        _ = try write("c/Maria_Lopez_Garcia.txt", "2")
        let v = try makeVault(["María López García"])
        _ = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions())
        XCTAssertEqual(try names(file("s")), ["ALU-001 (2).txt", "ALU-001.txt"])
    }

    func testExtendedAttributesAreRemoved() throws {
        let u = try write("c/datos.bin", "x")
        XCTAssertEqual(setxattr(u.path, "user.origen", "María", 5, 0, 0), 0)
        let v = try makeVault()
        _ = try FolderAnonymizer.run(source: file("c"), destination: file("s"), vault: v, options: FolderOptions())
        var buf = [CChar](repeating: 0, count: 500)
        let n = listxattr(file("s/datos.bin").path, &buf, 500, 0)
        XCTAssertFalse(n > 0 && String(decoding: buf.prefix(n).map { UInt8(bitPattern: $0) }, as: UTF8.self).contains("user.origen"))
    }

    func testPDFAndOCR() throws {
        let t = try DocumentScanner.read(try writePDF("t.pdf", "Alumna: María López García"))
        XCTAssertTrue(t.pages.contains { $0.text.contains("López") })
        let s = try DocumentScanner.read(try writeScannedPDF("s.pdf", "Pedro Ruiz Gil"))
        XCTAssertTrue(s.usedOCR)
        XCTAssertTrue(s.pages.contains { $0.recognized && $0.text.contains("Ruiz") }, "\(s.pages)")
        XCTAssertNotNil(try DocumentScanner.read(try write("malo.pdf", "no es un pdf")).incomplete)
    }
}

final class RevealTests: TempCase {
    func csv(_ text: String, _ name: String = "r.csv") throws -> TabularDocument { try DocumentLoader.load(try write(name, text)) }

    func testAnotherVaultNeverGivesWrongNames() throws {
        // Bóveda A: ALU-001 es María. Bóveda B (otra contraseña y otros alumnos): ALU-001 es Pedro.
        let a = try makeVault(file: "a.json")
        let src = try csv("Alumno;Nota\nMaría López García;9\n")
        _ = try Anonymizer.anonymize(src, vault: a, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: src)))
        let out = file("anon.csv")
        try src.write(to: out)
        let b = try Vault.create(at: file("b.json"), password: "otra-clave-distinta")
        b.code(forName: "Pedro Ruiz Gil")

        let blind = try DocumentLoader.load(out)
        let r1 = try Revealer.reveal(blind, vault: b)
        XCTAssertTrue(r1.unreadableBackup)
        XCTAssertEqual(blind.sheets[0].text(1, 0), "ALU-001", "sin poder leer el respaldo, mejor no poner ningún nombre")

        let ok = try DocumentLoader.load(out)
        let r2 = try Revealer.reveal(ok, vault: b, options: RevealOptions(otherPassword: pw))
        XCTAssertTrue(r2.foreign)
        XCTAssertEqual(ok.sheets[0].text(1, 0), "María López García")
        XCTAssertEqual(b.name(forCode: "ALU-001"), "Pedro Ruiz Gil")
    }

    func testBackupSurvivesSortingByAI() throws {
        let a = try makeVault(file: "a.json")
        let src = try csv("Alumno;Nota\nMaría López García;9\nPedro Ruiz Gil;5\n")
        _ = try Anonymizer.anonymize(src, vault: a, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: src)))
        let t1 = src.sheets[0].text(1, 2), t2 = src.sheets[0].text(2, 2)
        // La IA ordena los alumnos pero deja la columna de respaldo como estaba.
        src.setCell(sheet: 0, row: 1, col: 0, value: "ALU-002")
        src.setCell(sheet: 0, row: 2, col: 0, value: "ALU-001")
        XCTAssertFalse(t1.isEmpty || t2.isEmpty)
        let fresh = try makeVault(file: "n.json")
        _ = try Revealer.reveal(src, vault: fresh)
        XCTAssertEqual(src.sheets[0].text(1, 0), "Pedro Ruiz Gil")
        XCTAssertEqual(src.sheets[0].text(2, 0), "María López García")
    }

    func testListWithoutHeaders() throws {
        let v = try makeVault()
        let d = try csv("María López García;9\nPedro Ruiz Gil;5\n")
        let wrong = SheetPlan(headerRow: 0, roles: [0: .name])
        XCTAssertEqual(wrong.suspiciousHeader(in: d.sheets[0]), "María López García")
        let rep = try Anonymizer.anonymize(d, vault: v, options: AnonymizeOptions(plans: [0: SheetPlan(headerRow: SheetPlan.noHeader, roles: [0: .name])]))
        XCTAssertEqual(d.sheets[0].text(0, 0), "ALU-001")
        XCTAssertEqual(d.sheets[0].text(1, 0), "ALU-002")
        XCTAssertEqual(rep.backupColumns, [])
        XCTAssertFalse(rep.warnings.isEmpty)
    }

    func testHeadersAreNotNames() throws {
        let v = try makeVault(["Nuevo Alumno Prueba"])
        let d = try csv("Alumno;Nota\nMaría López García;9\n")
        let rep = try Anonymizer.anonymize(d, vault: v, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: d)))
        XCTAssertTrue(rep.findings.isEmpty)
        XCTAssertEqual(d.sheets[0].text(0, 0), "Alumno")
    }

    func testNamesReturnToTheirColumns() throws {
        let v = try makeVault()
        let d = try csv("Apellidos;Nombre;Nota\nLópez García;María;9\nRuiz Gil;Pedro;5\n")
        _ = try Anonymizer.anonymize(d, vault: v, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: d)))
        XCTAssertEqual(d.sheets[0].text(1, 0), "ALU-001")
        XCTAssertEqual(d.sheets[0].text(1, 1), "")
        let out = file("a.csv")
        try d.write(to: out)
        for vault in [v, try makeVault(file: "nueva.json")] {
            let r = try DocumentLoader.load(out)
            _ = try Revealer.reveal(r, vault: vault)
            XCTAssertEqual((0..<3).map { r.sheets[0].text(1, $0) }, ["López García", "María", "9"])
            XCTAssertEqual((0..<3).map { r.sheets[0].text(2, $0) }, ["Ruiz Gil", "Pedro", "5"])
        }
    }

    func testEncodings() throws {
        let v = try makeVault()
        for (i, enc) in [String.Encoding.utf8, .windowsCP1252, .utf16].enumerated() {
            let u = file("e\(i).csv")
            try "Alumno;Nota\n\"López García, María\";\"8,5\"\n".data(using: enc)!.write(to: u)
            let d = try DocumentLoader.load(u)
            XCTAssertEqual(d.sheets[0].text(1, 0), "López García, María")
            _ = try Anonymizer.anonymize(d, vault: v, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: d), addBackupColumn: false))
            XCTAssertEqual(d.sheets[0].text(1, 0), "ALU-001")
            XCTAssertEqual(d.sheets[0].text(1, 1), "8,5")
        }
        XCTAssertThrowsError(try DocumentLoader.load(write("x.xls", "")))
    }

    func testDelimiters() {
        XCTAssertEqual(CSVDocument.detectDelimiter("Alumno;Nota\nAna;8,5\n"), ";")
        XCTAssertEqual(CSVDocument.detectDelimiter("A;B\n8,5;7,5\n6,5;9,5\n"), ";")
        XCTAssertEqual(CSVDocument.detectDelimiter("Acta, curso 2026, 3ºB\nAlumno;Nota;Faltas\nAna;8;1\nLuis;7;0\n"), ";")
        XCTAssertEqual(CSVDocument.detectDelimiter("Alumno,Nota\n\"Gil, Ana\",8\n"), ",")
        XCTAssertEqual(CSVDocument.detectDelimiter("Alumno\tNota\nAna\t8,5\n"), "\t")
        XCTAssertEqual(CSVDocument.detectDelimiter("Alumno\nAna\n"), ",")
    }

    func testBigClassRoundTripAndSpeed() throws {
        let given = ["Lucía", "Hugo", "Martina", "Mateo", "Sofía", "Leo", "Valeria", "Daniel", "Paula", "Álvaro", "Julia", "Pablo", "Carmen", "Iker", "Noa", "José Luis", "Ana María", "María del Mar"]
        let sur = ["García", "Rodríguez", "González", "Fernández", "López", "Martínez", "Sánchez", "Pérez", "Gómez", "Martín", "Jiménez", "Ruiz", "Hernández", "Díaz", "Moreno", "Muñoz", "Álvarez", "Romero", "de la Cruz", "Puig"]
        var rows: [(String, String)] = []
        for i in 0..<400 { rows.append((given[i % given.count], sur[i % sur.count] + " " + sur[(i / 20 + i * 7 + 3) % sur.count])) }
        var seen = Set<String>()
        rows = rows.filter { seen.insert($0.0 + $0.1).inserted }
        var text = "Nombre;Apellidos;Nota;Observaciones\n"
        for (i, r) in rows.enumerated() {
            let o = rows[(i + 7) % rows.count]
            text += "\(r.0);\(r.1);\(i % 10);Trabaja con \(o.0) \(o.1)\n"
        }
        let src = try csv(text)
        let v = try makeVault()
        let t = Date()
        let rep = try Anonymizer.anonymize(src, vault: v, options: AnonymizeOptions(plans: Anonymizer.suggestPlans(for: src)))
        XCTAssertLessThan(Date().timeIntervalSince(t), 20)
        XCTAssertEqual(rep.studentsInFile, rows.count)
        for i in 1...rows.count { XCTAssertTrue(src.sheets[0].text(i, 3).hasPrefix("Trabaja con ALU-"), src.sheets[0].text(i, 3)) }
        _ = try Revealer.reveal(src, vault: v)
        for (i, r) in rows.enumerated() {
            XCTAssertEqual(src.sheets[0].text(i + 1, 0), r.0)
            XCTAssertEqual(src.sheets[0].text(i + 1, 1), r.1)
            let o = rows[(i + 7) % rows.count]
            XCTAssertEqual(src.sheets[0].text(i + 1, 3), "Trabaja con \(o.0) \(o.1)")
        }
    }
}
