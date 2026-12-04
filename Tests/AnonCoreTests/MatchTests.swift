import XCTest
@testable import AnonCore

final class MatchTests: TempCase {
    private func redact(_ text: String, _ students: [Student], pii: Bool = true) -> (String, [Finding]) {
        let r = Redactor(students: students, policy: RedactionPolicy(hidePII: pii))
        return (r.replace(in: text).0, r.findings)
    }

    private let maria = Student(code: "ALU-001", name: "María López García", given: "María", surnames: "López García")
    private let jose = Student(code: "ALU-002", name: "José Antonio Fernández Rodríguez", given: "José Antonio", surnames: "Fernández Rodríguez")

    func testVariants() {
        for v in ["María López García", "MARIA LOPEZ GARCIA", "López García, María", "LÓPEZ GARCÍA MARÍA", "Maria_Lopez_Garcia", "maria.lopez.garcia",
                  "MariaLopezGarcia", "María\u{A0}López  García", "Mª López García", "María López", "López, María", "lopez_garcia_maria",
                  "María\nLópez García".decomposedStringWithCanonicalMapping, "María-López-García"] {
            XCTAssertEqual(redact("x1 \(v) 2", [maria]).0, "x1 ALU-001 2", v)
        }
        for v in ["José Antonio Fernández", "José Fernández Rodríguez", "Fernández Rodríguez, José Antonio", "jose antonio fernandez rodriguez"] {
            XCTAssertEqual(redact("(\(v))", [jose]).0, "(ALU-002)", v)
        }
    }

    /// Rarezas del texto que sale de los PDF.
    func testPDFTextOddities() {
        for v in ["María López Gar-\ncía", "María López Gar-\n   cía", "Mar´ıa L´opez Garc´ıa", "María López García".decomposedStringWithCanonicalMapping] {
            XCTAssertEqual(redact("x \(v) 2", [maria]).0, "x ALU-001 2", v)
        }
        XCTAssertEqual(Tokenizer.words("Ana-\nMaría y Fernán-\ndez").map(\.folded), ["ana", "maria", "y", "fernandez"], "con mayúscula son dos palabras")
        XCTAssertEqual(redact("Ruﬁna Gil Soto", [Student(code: "ALU-008", name: "Rufina Gil Soto")]).0, "ALU-008")
        XCTAssertEqual(redact("físico-\nquímica", [maria]).0, "físico-\nquímica")
    }

    func testUnknownSplit() {
        let s = Student(code: "ALU-009", name: "Ana Gil Moreno")
        XCTAssertEqual(redact("Examen GIL MORENO, ANA", [s]).0, "Examen ALU-009")
        XCTAssertEqual(redact("AnaGilMoreno2", [s]).0, "ALU-0092")
    }

    func testLooseNamesAreAskedNotReplaced() {
        let (t, f) = redact("Habla mucho con María", [maria, jose])
        XCTAssertEqual(t, "Habla mucho con María")
        XCTAssertEqual(f.map(\.word), ["María"])
        XCTAssertEqual(f[0].candidates, ["ALU-001"])
        XCTAssertEqual(redact("el treball d'Anna", [Student(code: "ALU-001", name: "Anna Puig")]).1.map(\.word), ["Anna"])
        XCTAssertTrue(redact("es muy bueno", [Student(code: "ALU-001", name: "Luis Bueno Paz")]).1.isEmpty)
        XCTAssertEqual(redact("Bueno no ha venido", [Student(code: "ALU-001", name: "Luis Bueno Paz")]).1.count, 1)
    }

    func testParticlesInsideGivenNames() {
        let mar = Student(code: "ALU-004", name: "María del Mar Castro Lozano", given: "María del Mar", surnames: "Castro Lozano")
        let f = redact("y de María del Mar, que se sientan", [maria, mar]).1
        XCTAssertEqual(f.map(\.word), ["María del Mar"])
        XCTAssertEqual(f[0].candidates, ["ALU-004"])
        XCTAssertEqual(redact("María y Mar", [mar]).1.map(\.word), ["María", "Mar"], "la «y» une a dos personas")
        XCTAssertEqual(redact("María del colegio", [maria, mar]).1.map(\.word), ["María"], "sin nombre detrás, la partícula se queda fuera")
        XCTAssertEqual(redact("Con María del Mar Castro", [maria, mar]).0, "Con ALU-004")
    }

    func testAmbiguousNamesAreAsked() {
        let other = Student(code: "ALU-003", name: "María López Ruiz", given: "María", surnames: "López Ruiz")
        let (t, f) = redact("Con María López y María López Ruiz", [maria, other])
        XCTAssertEqual(t, "Con María López y ALU-003")
        XCTAssertEqual(Set(f[0].candidates), ["ALU-001", "ALU-003"])
    }

    func testExactNameWinsOverVariant() {
        let a = Student(code: "ALU-001", name: "Martín Pablo", given: "Martín", surnames: "Pablo")
        let b = Student(code: "ALU-002", name: "Pablo Martín", given: "Pablo", surnames: "Martín")
        XCTAssertEqual(redact("Martín Pablo / Pablo Martín", [a, b]).0, "ALU-001 / ALU-002")
    }

    func testDecisions() {
        let r1 = Redactor(students: [maria, jose])
        _ = r1.at("celda A1").replace(in: "María y José")
        XCTAssertEqual(r1.findings.count, 2)
        let d: [String: Decision] = [r1.findings[0].id: .code("ALU-001"), r1.findings[1].id: .mask]
        let r2 = Redactor(students: [maria, jose], decisions: d)
        XCTAssertEqual(r2.at("celda A1").replace(in: "María y José").0, "ALU-001 y [NOMBRE]")
        XCTAssertTrue(r2.undecided.isEmpty)
        XCTAssertEqual(r2.at("celda B7").replace(in: "María y José").0, "María y José", "la decisión es de otra celda")
    }

    func testAliases() {
        var s = maria
        s.aliases = ["Mari", "Mariquilla López"]
        XCTAssertEqual(redact("Mariquilla López", [s]).0, "ALU-001")
        XCTAssertEqual(redact("con Mari", [s]).1.first?.candidates, ["ALU-001"])
    }

    func testPII() {
        let cases: [(String, String)] = [
            ("DNI 12345678Z", "DNI [DNI]"), ("12.345.678-Z", "[DNI]"), ("X1234567L", "[DNI]"), ("12345678A", "[DNI]"),
            ("tel. 612 34 56 78", "tel. [TELÉFONO]"), ("+34 612345678", "[TELÉFONO]"), ("934-567-890", "[TELÉFONO]"),
            ("a ana.gil@cole.cat.", "a [CORREO]."), ("ES91 2100 0418 4502 0005 1332", "[IBAN]"),
            ("Nota 8.5 de 10", "Nota 8.5 de 10"), ("el 12/03/2026 hubo examen", "el 12/03/2026 hubo examen"),
            ("curso 2026-27, aula 101", "curso 2026-27, aula 101"), ("20261130 y 5", "20261130 y 5"), ("1234567890123", "1234567890123"),
            ("7,50 € 612", "7,50 € 612"),
        ]
        for (i, o) in cases { XCTAssertEqual(redact(i, []).0, o, i) }
        XCTAssertEqual(redact("DNI 12345678Z", [], pii: false).0, "DNI 12345678Z")
    }

    func testBirthDatesBecomeAges() {
        let now = DateComponents(calendar: .init(identifier: .gregorian), year: 2026, month: 11, day: 30).date!
        XCTAssertEqual(PII.age(fromText: "01/12/2010", now: now), 15)
        XCTAssertEqual(PII.age(fromText: "30/11/2010", now: now), 16)
        XCTAssertEqual(PII.age(fromText: "2010-05-04", now: now), 16)
        XCTAssertEqual(PII.age(fromText: "4 de mayo de 2010", now: now), 16)
        XCTAssertEqual(PII.age(fromExcelSerial: "40302", date1904: false, now: now), 16) // 04-05-2010
        XCTAssertNil(PII.age(fromText: "pendiente", now: now))
        XCTAssertTrue(redact("Nacida el 4/5/2010", []).0.hasPrefix("Nacida el ["))
    }

    func testCodeRegexToleratesAIChanges() throws {
        let v = try makeVault(["María López García"])
        let r = CodeReplacer(vault: v)
        for t in ["ALU-001", "alu-001", "ALU\u{2011}001", "ALU–001", "ALU 001", "ALU001", "ALU_001", "ALU - 001"] {
            XCTAssertEqual(r.replace(in: "<\(t)>").0, "<María López García>", t)
        }
        XCTAssertEqual(r.replace(in: "VALU-001 ALU-0011").0, "VALU-001 ALU-0011")
        XCTAssertEqual(r.replace(in: "ALU-099").0, "ALU-099")
        XCTAssertEqual(r.unknownCodes, ["ALU-0011", "ALU-099"])
    }

    func testPeopleDetection() throws {
        let r = Redactor(students: [maria], policy: RedactionPolicy(detectPeople: true))
        let out = r.replace(in: "Ayer hablé con Laura Martínez sobre ALU-001 y con María López García.").0
        XCTAssertTrue(out.contains("con ALU-001."))
        XCTAssertFalse(r.findings.contains { $0.word.contains("ALU") })
        try XCTSkipUnless(Redactor.canDetectPeople, "Este Mac no tiene el reconocimiento de nombres de macOS")
        XCTAssertTrue(r.findings.contains { $0.kind == .person && $0.word == "Laura Martínez" })
    }

    func testRolesSuggestion() {
        let r = Anonymizer.suggestRoles(headers: ["Nº", "Apellidos", "Nombre", "Nombre del tutor", "Fecha de nacimiento", "Correo electrónico", "Nota", "Nombre de la tarea", "Cognoms", "Student name", "Filename"])
        XCTAssertEqual(r, [1: .name, 2: .name, 4: .age, 5: .clear, 8: .name, 9: .name])
    }
}
