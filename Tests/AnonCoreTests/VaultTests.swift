import XCTest
@testable import AnonCore

final class VaultTests: TempCase {
    func testCreateOpenAndWrongPassword() throws {
        let v = try makeVault(["María López García"])
        let o = try Vault.open(at: v.url, password: pw)
        XCTAssertEqual(o.name(forCode: "alu-001"), "María López García")
        XCTAssertThrowsError(try Vault.open(at: v.url, password: "otra-clave")) { XCTAssertEqual($0 as? AnonError != nil, true) }
        let raw = try String(contentsOf: v.url, encoding: .utf8)
        XCTAssertFalse(raw.contains("María"))
        let perms = try FileManager.default.attributesOfItem(atPath: v.url.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
    }

    func testOpensVaultFromFirstVersion() throws {
        let u = file("v1.json")
        try FileManager.default.copyItem(at: fixture("v1_vault.json"), to: u)
        let v = try Vault.open(at: u, password: pw)
        XCTAssertEqual(v.students.map(\.name), ["María López García", "Pedro Ruiz Gil"])
        // Archivo anonimizado con la primera versión: los respaldos solo llevan el nombre.
        let doc = try DocumentLoader.load(fixture("v1_anon.csv"))
        let fresh = try makeVault()
        let rep = try Revealer.reveal(doc, vault: fresh)
        XCTAssertEqual(rep.restoredFromBackup, 2)
        XCTAssertEqual(doc.sheets[0].text(1, 0), "María López García")
        XCTAssertEqual(doc.sheets[0].text(2, 0), "Pedro Ruiz Gil")
    }

    func testSameStudentInDifferentForms() throws {
        let v = try makeVault()
        let a = v.code(for: ParsedName(given: "María", surnames: "López García")).code
        XCTAssertEqual(v.code(forName: "LOPEZ GARCIA, MARIA").code, a)
        XCTAssertEqual(v.code(forName: "maria  lópez   garcía").code, a)
        XCTAssertEqual(v.code(forName: "Mª López García").code, a)
        XCTAssertEqual(v.code(forName: "López García María").code, a)
        XCTAssertEqual(v.students.count, 1)
    }

    func testTwoWordNamesAreNotInverted() throws {
        let v = try makeVault()
        let a = v.code(for: ParsedName(given: "Martín", surnames: "Pablo")).code
        let b = v.code(for: ParsedName(given: "Pablo", surnames: "Martín")).code
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(v.code(forName: "Pablo Martín").code, b)
        XCTAssertEqual(v.code(forName: "Pablo, Martín").code, a)
    }

    func testChangePasswordKeepsOldBackupsReadable() throws {
        let v = try makeVault(["Ana Gil"])
        let header = v.backupHeader
        let token = try v.encryptForBackup(code: "ALU-001", name: "Ana Gil")
        try v.changePassword(to: "nueva-clave-larga")
        XCTAssertNotEqual(v.backupHeader, header)
        XCTAssertEqual(v.decryptBackup(token, header: header)?.name, "Ana Gil")
        XCTAssertTrue(v.ownsBackup(header: header))
        XCTAssertThrowsError(try Vault.open(at: v.url, password: pw))
        let o = try Vault.open(at: v.url, password: "nueva-clave-larga")
        XCTAssertEqual(o.decryptBackup(token, header: header)?.code, "ALU-001")
        XCTAssertFalse(FileManager.default.fileExists(atPath: v.previousVersionURL.path))
        // Con la bóveda perdida, hace falta la contraseña antigua.
        let lost = try Vault.create(at: file("otra.json"), password: "nueva-clave-larga")
        XCTAssertNil(lost.decryptBackup(token, header: header))
        XCTAssertEqual(lost.decryptBackup(token, header: header, otherPassword: pw)?.name, "Ana Gil")
    }

    func testMergeKeepsBothCodes() throws {
        let v = try makeVault(["María López García", "Mari López"])
        try v.merge(keep: "ALU-001", drop: "ALU-002")
        XCTAssertEqual(v.students.count, 1)
        XCTAssertEqual(v.name(forCode: "ALU-002"), "María López García")
        XCTAssertEqual(v.code(forName: "Mari López").code, "ALU-001")
        let o = try Vault.open(at: v.url, password: pw)
        XCTAssertEqual(o.name(forCode: "ALU-002"), "María López García")
        XCTAssertEqual(CodeReplacer(vault: o).replace(in: "ALU-002").0, "María López García")
    }

    func testGroupsAndDeletion() throws {
        let v = try makeVault()
        v.code(forName: "Ana Gil", group: "3ºB 2026-27")
        v.code(forName: "Luis Paz", group: "3ºB 2026-27")
        v.code(forName: "Luis Paz", group: "4ºB 2027-28")
        try v.save()
        XCTAssertEqual(v.groups, ["3ºB 2026-27", "4ºB 2027-28"])
        XCTAssertEqual(try v.deleteGroup("3ºB 2026-27"), 1)
        XCTAssertEqual(v.students.map(\.name), ["Luis Paz"])
        XCTAssertEqual(v.students[0].groups, ["4ºB 2027-28"])
        XCTAssertNil(v.name(forCode: "ALU-001"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: v.previousVersionURL.path), "la versión anterior aún tendría al alumno borrado")
        // Los códigos borrados no se reutilizan.
        XCTAssertEqual(v.code(forName: "Nuevo Alumno").code, "ALU-003")
    }

    func testEdit() throws {
        let v = try makeVault(["Jose Peres", "Ana Gil"])
        try v.update(code: "ALU-001", name: "José Pérez", aliases: ["Pepe", " "], groups: ["1ºA"])
        XCTAssertEqual(v.code(forName: "José Pérez").code, "ALU-001")
        XCTAssertEqual(v.students[0].aliases, ["Pepe"])
        XCTAssertThrowsError(try v.update(code: "ALU-001", name: "Ana Gil", aliases: [], groups: []))
        XCTAssertThrowsError(try v.update(code: "ALU-001", name: "  ", aliases: [], groups: []))
        XCTAssertThrowsError(try v.addStudent("Ana Gil"))
    }

    func testDuplicateSuggestions() throws {
        let v = try makeVault(["María López García", "María López", "María Lopes García", "Pedro Ruiz", "Pablo Ruiz Soto"])
        let pairs = Set(v.possibleDuplicates().map(\.id))
        XCTAssertTrue(pairs.contains("ALU-001|ALU-002"))
        XCTAssertTrue(pairs.contains("ALU-001|ALU-003"))
        XCTAssertFalse(pairs.contains("ALU-004|ALU-005"))
        try v.dismissDuplicate(v.possibleDuplicates()[0])
        XCTAssertEqual(v.possibleDuplicates().count, pairs.count - 1)
    }

    func testSimulationNeverWrites() throws {
        let v = try makeVault(["Ana Gil"])
        let before = try Data(contentsOf: v.url)
        let s = v.simulationCopy()
        s.code(forName: "Otro Alumno")
        try s.save()
        XCTAssertEqual(try Data(contentsOf: v.url), before)
        XCTAssertEqual(v.students.count, 1)
    }

    func testAutoBackupRotationAndRestore() throws {
        let v = try makeVault(["Ana Gil"])
        let folder = file("copias")
        _ = try write("copias/boveda-alumnos-mia.json", "no tocar")
        for i in 0..<5 { try AutoBackup.run(vault: v.url, folder: folder, keep: 3, now: Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 60)) }
        XCTAssertEqual(AutoBackup.existing(in: folder).count, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("boveda-alumnos-mia.json").path))
        try v.delete(codes: ["ALU-001"])
        let copy = AutoBackup.existing(in: folder)[0]
        XCTAssertThrowsError(try AutoBackup.restore(from: copy, to: v.url, password: "mala-clave"))
        XCTAssertEqual(try Vault.open(at: v.url, password: pw).students.count, 0, "una contraseña errónea no debe tocar la bóveda")
        XCTAssertEqual(try AutoBackup.restore(from: copy, to: v.url, password: pw).students.count, 1)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("anterior-") }
        XCTAssertEqual(kept.count, 1)
    }

    func testHistoryIsEncryptedAndLimited() throws {
        let v = try makeVault()
        try v.log(HistoryEntry(action: .anonymizeFile, item: "Examen ALU-001.docx", codes: ["ALU-001"]))
        XCTAssertFalse(try String(contentsOf: v.url, encoding: .utf8).contains("Examen"))
        XCTAssertEqual(try Vault.open(at: v.url, password: pw).history.count, 1)
        try v.clearHistory()
        XCTAssertTrue(v.history.isEmpty)
    }
}

final class BiometricTests: TempCase {
    func testEnclaveRoundTrip() throws {
        try XCTSkipUnless(BiometricStore.available, "Este Mac no tiene Touch ID")
        // Sin exigir huella, para poder probar el cifrado sin nadie delante.
        let s = BiometricStore(url: file("t.json"), requireTouch: false)
        XCTAssertFalse(s.isEnrolled)
        try makeVault().enableBiometrics(s)
        XCTAssertFalse(try String(contentsOf: file("t.json"), encoding: .utf8).contains(pw))
        XCTAssertEqual(try s.unlock(reason: "prueba"), pw)
        s.disable()
        XCTAssertFalse(s.isEnrolled)
        // Con huella: se comprueba que el chip acepta crear la clave (usarla requiere el dedo).
        let t = BiometricStore(url: file("t2.json"), requireTouch: true)
        XCTAssertNoThrow(try makeVault(file: "w.json").enableBiometrics(t))
        XCTAssertTrue(t.isEnrolled)
    }
}
