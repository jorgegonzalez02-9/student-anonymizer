import Foundation

public enum ColumnRole: String, CaseIterable, Identifiable, Codable, Sendable {
    case keep, name, clear, age
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .keep: return tr("Mantener")
        case .name: return tr("Nombre")
        case .clear: return tr("Vaciar")
        case .age: return tr("Edad")
        }
    }
}

/// Qué hacer con las columnas de una hoja.
public struct SheetPlan: Sendable, Equatable {
    /// Fila de encabezados (empezando en 0), o `noHeader`. Los datos van debajo.
    public var headerRow: Int
    public var roles: [Int: ColumnRole]

    public init(headerRow: Int = 0, roles: [Int: ColumnRole] = [:]) {
        self.headerRow = headerRow
        self.roles = roles
    }

    /// Lista sin fila de encabezados: todas las filas son datos.
    public static let noHeader = -1

    /// Columnas de nombre cuyo «encabezado» parece en realidad un alumno.
    public func suspiciousHeader(in sheet: SheetGrid) -> String? {
        guard headerRow >= 0 else { return nil }
        for c in columns(.name) {
            let t = sheet.text(headerRow, c)
            if !t.isEmpty, Anonymizer.suggestRoles(headers: [t]).isEmpty { return t }
        }
        return nil
    }

    public func columns(_ r: ColumnRole) -> [Int] { roles.filter { $0.value == r }.map(\.key).sorted() }
}

public struct AnonymizeOptions: Sendable {
    /// Por número de hoja. Las hojas sin plan solo se revisan.
    public var plans: [Int: SheetPlan]
    public var addBackupColumn: Bool
    public var policy: RedactionPolicy
    public var group: String?
    public var decisions: [String: Decision]

    public init(plans: [Int: SheetPlan], addBackupColumn: Bool = true, policy: RedactionPolicy = RedactionPolicy(),
                group: String? = nil, decisions: [String: Decision] = [:]) {
        self.plans = plans
        self.addBackupColumn = addBackupColumn
        self.policy = policy
        self.group = group
        self.decisions = decisions
    }
}

public struct AnonymizeReport: Sendable {
    public var rowsProcessed = 0
    public var studentsInFile = 0
    public var newStudents = 0
    public var learnedNames: [String] = []
    public var backupColumns: [String] = []
    public var clearedCells = 0
    public var agedCells = 0
    public var replaced = 0
    public var personalData = 0
    public var codesUsed = Set<String>()
    public var findings: [Finding] = []
    /// Hallazgos que quedaron sin sustituir porque así se decidió o porque nadie decidió.
    public var left = 0
    public var warnings: [String] = []
    /// Sitios del archivo final donde la verificación todavía encuentra nombres.
    public var leftovers: [String] = []
}

public enum Anonymizer {
    private static let nameWords: Set<String> = ["nombre", "nombres", "alumno", "alumna", "alumnos", "alumnas", "alumnado", "apellido",
                                                 "apellidos", "estudiante", "estudiantes", "nom", "noms", "cognom", "cognoms", "alumne",
                                                 "alumnes", "estudiant", "name", "names", "surname", "surnames", "student", "students",
                                                 "firstname", "lastname", "fullname", "participante"]
    static let surnameWords: Set<String> = ["apellido", "apellidos", "cognom", "cognoms", "surname", "surnames", "lastname", "last", "family"]
    /// Si el encabezado lleva alguna de estas palabras, no es la columna del nombre del alumno.
    private static let notStudent: Set<String> = ["tutor", "tutora", "profesor", "profesora", "profe", "padre", "madre", "pare", "mare",
                                                  "familia", "centro", "centre", "asignatura", "materia", "tarea", "grupo", "grup", "curso",
                                                  "clase", "archivo", "fichero", "actividad", "usuario", "usuari", "empresa", "ciudad", "numero",
                                                  "num", "id", "codigo", "codi", "total", "n", "no", "teacher", "school", "subject", "course",
                                                  "group", "class", "file", "user", "task", "number", "parent", "mother", "father"]
    private static let clearWords: Set<String> = ["dni", "nie", "nif", "pasaporte", "email", "mail", "correo", "correu", "telefono", "telefon",
                                                  "telf", "tlf", "tel", "movil", "mobil", "celular", "phone", "direccion", "adreca", "domicilio",
                                                  "address", "nia", "nuss", "cip", "idalu", "ralc", "padre", "madre", "pare", "mare", "familia",
                                                  "parent", "mother", "father", "foto", "photo", "cp", "iban", "cuenta", "usuario", "usuari", "passport"]
    private static let birthWords: Set<String> = ["nacimiento", "naixement", "birth", "birthdate", "birthday", "dob", "fnac", "nac"]
    private static let clearPhrases = ["seguridad social", "seguretat social", "codigo postal", "codi postal", "e-mail"]

    /// Propone qué hacer con cada columna según su encabezado.
    public static func suggestRoles(headers: [String]) -> [Int: ColumnRole] {
        var roles: [Int: ColumnRole] = [:]
        for (i, h) in headers.enumerated() where !Vault.isBackupHeader(h) {
            let n = Vault.normalize(h)
            let w = Set(Tokenizer.words(h).map(\.folded))
            if w.isEmpty || n.count > 60 { continue }
            if !w.isDisjoint(with: birthWords) {
                roles[i] = .age
            } else if !w.isDisjoint(with: nameWords) && w.isDisjoint(with: notStudent) {
                roles[i] = .name
            } else if !w.isDisjoint(with: clearWords) || clearPhrases.contains(where: { n.contains($0) }) {
                roles[i] = .clear
            }
        }
        return roles
    }

    /// Busca la fila de encabezados (entre las primeras) y propone los papeles de las columnas.
    public static func suggestPlan(for sheet: SheetGrid) -> SheetPlan {
        let cols = min(sheet.colCount, 200)
        for r in 0..<min(sheet.rowCount, 15) {
            let roles = suggestRoles(headers: (0..<cols).map { sheet.text(r, $0) })
            // Un encabezado suele tener más de una celda, salvo en listas de una sola columna.
            let filled = (0..<cols).filter { !sheet.text(r, $0).isEmpty }.count
            if roles.values.contains(.name), filled > 1 || sheet.colCount == 1 || r == 0 {
                return SheetPlan(headerRow: r, roles: roles)
            }
        }
        return SheetPlan(headerRow: 0, roles: suggestRoles(headers: (0..<cols).map { sheet.text(0, $0) }))
    }

    /// Planes de las hojas en las que se reconoce una columna de nombres.
    public static func suggestPlans(for doc: TabularDocument) -> [Int: SheetPlan] {
        var out: [Int: SheetPlan] = [:]
        for (i, s) in doc.sheets.enumerated() {
            let p = suggestPlan(for: s)
            if !p.columns(.name).isEmpty { out[i] = p }
        }
        return out
    }

    /// Nombre que hay en una fila, juntando las columnas marcadas. Nil si está vacía o ya es un código.
    static func name(in sheet: SheetGrid, row: Int, plan: SheetPlan, codeRegex: NSRegularExpression) -> ParsedName? {
        let cols = plan.columns(.name)
        let pieces = cols.map { ($0, sheet.text(row, $0).trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.1.isEmpty }
        guard !pieces.isEmpty else { return nil }
        var parsed: ParsedName
        if pieces.count == 1 {
            parsed = ParsedName(pieces[0].1)
        } else {
            let isSurname: (Int) -> Bool = { c in
                !Set(Tokenizer.words(sheet.text(plan.headerRow, c)).map(\.folded)).isDisjoint(with: surnameWords)
            }
            let sn = pieces.filter { isSurname($0.0) }.map(\.1).joined(separator: " ")
            let given = pieces.filter { !isSurname($0.0) }.map(\.1).joined(separator: " ")
            parsed = sn.isEmpty || given.isEmpty ? ParsedName(pieces.map(\.1).joined(separator: " ")) : ParsedName(given: given, surnames: sn)
        }
        guard !Tokenizer.words(parsed.display).isEmpty else { return nil }
        let ns = parsed.display as NSString
        if let m = codeRegex.firstMatch(in: parsed.display, range: NSRange(location: 0, length: ns.length)), m.range.length == ns.length {
            return nil
        }
        return parsed
    }

    /// Nombres de alumnos de una hoja, sin modificarla.
    public static func extractNames(from doc: TabularDocument, plans: [Int: SheetPlan], vault: Vault) -> [ParsedName] {
        let regex = vault.codeRegex()
        return plans.sorted { $0.key < $1.key }.flatMap { i, plan -> [ParsedName] in
            let s = doc.sheets[i]
            guard s.rowCount > plan.headerRow + 1 else { return [] }
            return ((plan.headerRow + 1)..<s.rowCount).compactMap { name(in: s, row: $0, plan: plan, codeRegex: regex) }
        }
    }

    /// Anonimiza el documento en memoria. Los hallazgos dudosos quedan en el informe; para
    /// resolverlos, se vuelve a llamar con un documento recién leído y las decisiones tomadas.
    public static func anonymize(_ doc: TabularDocument, vault: Vault, options o: AnonymizeOptions,
                                 redactor shared: Redactor? = nil) throws -> AnonymizeReport {
        var report = AnonymizeReport()
        let plans = o.plans.filter { doc.sheets.indices.contains($0.key) }
        guard plans.values.contains(where: { !$0.columns(.name).isEmpty }) else { throw AnonError.noNameColumn }
        let regex = vault.codeRegex()
        let before = vault.students.count
        var edited = Set<[Int]>()  // [hoja, fila, columna]
        var found = Set<String>()

        for (si, plan) in plans.sorted(by: { $0.key < $1.key }) {
            let sheet = doc.sheets[si]
            let nameCols = plan.columns(.name)
            let dataRows = sheet.rowCount > plan.headerRow + 1 ? Array((plan.headerRow + 1)..<sheet.rowCount) : []
            var perCode: [String: Int] = [:]
            // Los títulos reconocidos («Alumno», «Nombre»…) no son nombres.
            if plan.headerRow >= 0 {
                for c in plan.roles.keys where !suggestRoles(headers: [sheet.text(plan.headerRow, c)]).isEmpty {
                    edited.insert([si, plan.headerRow, c])
                }
            }
            if let t = plan.suspiciousHeader(in: sheet) {
                report.warnings.append(tr("Hoja «%@»: la fila de encabezados parece un alumno («%@»). Si la lista no tiene encabezados, pon la fila 0.", sheet.name, t))
            }

            if let codeCol = nameCols.first {
                var backupCol: Int?
                if o.addBackupColumn, plan.headerRow < 0 {
                    report.warnings.append(tr("Hoja «%@»: sin fila de encabezados no se puede añadir la columna de respaldo.", sheet.name))
                } else if o.addBackupColumn {
                    let col = (0..<sheet.colCount).first { Vault.isBackupHeader(sheet.text(plan.headerRow, $0)) } ?? sheet.colCount
                    backupCol = col
                    doc.setCell(sheet: si, row: plan.headerRow, col: col, value: vault.backupHeader)
                    edited.insert([si, plan.headerRow, col])
                    report.backupColumns.append(columnLetters(col))
                }
                for row in dataRows {
                    guard let parsed = name(in: sheet, row: row, plan: plan, codeRegex: regex) else { continue }
                    let code = vault.code(for: parsed, group: o.group).code
                    found.insert(code)
                    perCode[code, default: 0] += 1
                    report.rowsProcessed += 1
                    doc.setCell(sheet: si, row: row, col: codeCol, value: code)
                    edited.insert([si, row, codeCol])
                    for c in nameCols.dropFirst() {
                        doc.setCell(sheet: si, row: row, col: c, value: nil)
                        edited.insert([si, row, c])
                    }
                    if let b = backupCol {
                        doc.setCell(sheet: si, row: row, col: b, value: try vault.encryptForBackup(code: code, name: parsed.display))
                        edited.insert([si, row, b])
                    }
                }
            }
            for c in plan.columns(.clear) {
                for row in dataRows where sheet.cell(row, c) != nil {
                    doc.setCell(sheet: si, row: row, col: c, value: nil)
                    edited.insert([si, row, c])
                    report.clearedCells += 1
                }
            }
            for c in plan.columns(.age) {
                for row in dataRows {
                    guard let cell = sheet.cell(row, c), !cell.text.isEmpty else { continue }
                    let age = cell.isText ? PII.age(fromText: cell.text) : PII.age(fromExcelSerial: cell.text, date1904: doc.date1904)
                    // Si no se entiende la fecha, se vacía: es lo más seguro.
                    doc.setCell(sheet: si, row: row, col: c, value: age.map(String.init))
                    edited.insert([si, row, c])
                    if age != nil { report.agedCells += 1 } else { report.clearedCells += 1 }
                }
            }
            let repeated = perCode.filter { $0.value > 1 }.keys.sorted()
            if !repeated.isEmpty {
                report.warnings.append(tr("Hoja «%@»: hay alumnos en más de una fila (%@). Si son personas distintas con el mismo nombre, comparten código: añade algo que los distinga.",
                                          sheet.name, repeated.prefix(8).joined(separator: ", ")))
            }
        }
        report.studentsInFile = found.count
        report.newStudents = vault.students.count - before
        report.learnedNames = vault.students.dropFirst(before).map(\.name)

        let redactor = shared ?? vault.redactor(policy: o.policy, decisions: o.decisions)
        let start = redactor.findings.count, startPII = redactor.piiTotal
        report.replaced = try redactAll(doc, redactor: redactor, policy: o.policy, excluding: edited)
        report.personalData = redactor.piiTotal - startPII
        report.findings = Array(redactor.findings[start...])
        report.codesUsed = found.union(redactor.usedCodes)
        report.warnings += doc.warnings
        report.left = report.findings.filter { o.decisions[$0.id] == nil || o.decisions[$0.id] == .ignore }.count
        return report
    }

    /// Revisa todas las celdas y las demás partes del archivo.
    @discardableResult
    public static func redactAll(_ doc: TabularDocument, redactor: Redactor, policy: RedactionPolicy, excluding: Set<[Int]> = [],
                                 place prefix: String? = nil) throws -> Int {
        var n = 0
        for (si, sheet) in doc.sheets.enumerated() {
            for (key, info) in sheet.cells.sorted(by: { $0.key < $1.key }) where !excluding.contains([si, key.row, key.col]) && !info.text.isEmpty {
                if !info.isText {
                    if policy.hidePII, !info.hasFormula, PII.looksLikePhone(number: info.text) {
                        doc.setCell(sheet: si, row: key.row, col: key.col, value: redactor.label(kind: PIIKind.phone.rawValue, value: info.text, plain: tr("[TELÉFONO]")))
                        n += 1
                    }
                    continue
                }
                if Vault.isBackupHeader(info.text) { continue }
                if info.hasFormula {
                    let q = redactor.quiet(info.text)
                    if !q.clean { doc.clearCachedValue(sheet: si, row: key.row, col: key.col) }
                    else if q.changed { doc.setCachedText(sheet: si, row: key.row, col: key.col, value: q.text) }
                    if !q.clean || q.changed { n += 1 }
                    continue
                }
                let cell = tr("Hoja «%@», celda %@", sheet.name, cellName(key.row, key.col))
                let (text, c) = redactor.at(prefix ?? cell).replace(in: info.text)
                if c > 0 {
                    doc.setCell(sheet: si, row: key.row, col: key.col, value: text)
                    n += c
                }
            }
        }
        return n + (try doc.sanitize(redactor: redactor, hidePII: policy.hidePII))
    }
}

/// Comprueba un archivo ya anonimizado buscando nombres completos de alumnos (y las palabras que
/// hay que tapar siempre) en todo su interior.
public enum LeakScanner {
    /// Devuelve las partes del archivo donde todavía aparecen.
    public static func scan(_ url: URL, students: [Student], terms: [CustomTerm] = []) -> [String] {
        // Los nombres de una sola palabra y las palabras cortas darían falsas alarmas («Georgia», «Alba»).
        let people = students.filter { Tokenizer.words($0.name).count >= 2 }
        let checker = Redactor(students: people, terms: terms.filter { $0.kind == .keep || $0.key.count >= 6 }, policy: RedactionPolicy(hidePII: false))
        // Además, el nombre tal cual aunque vaya pegado a otras letras.
        let literal = people.map { Tokenizer.words($0.name).map(\.folded).joined(separator: " ") }.filter { $0.count >= 8 }
        func leaks(_ texts: [String]) -> Bool {
            texts.contains { t in
                if !checker.leftovers(in: t).isEmpty { return true }
                let f = Tokenizer.fold(t)
                return literal.contains { f.contains($0) }
            }
        }
        switch FileKind(url) {
        case .spreadsheet where !["csv", "tsv"].contains(url.pathExtension.lowercased()), .officeText:
            return scanPackage(url, leaks)
        default:
            guard let data = try? Data(contentsOf: url), let t = try? TextFile.decode(data) else { return [] }
            return leaks([t]) ? [url.lastPathComponent] : []
        }
    }

    private static func scanPackage(_ url: URL, _ leaks: ([String]) -> Bool) -> [String] {
        guard let tmp = try? Shell.tempDir() else { return [] }
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? Shell.unzip(url, to: tmp)) != nil else { return [url.lastPathComponent] }
        var out: [String] = []
        for rel in OOXML.files(in: tmp) {
            let u = tmp.appendingPathComponent(rel)
            let ext = u.pathExtension.lowercased()
            if ["xlsx", "xlsm", "docx", "pptx"].contains(ext) {
                out += scanPackage(u, leaks).map { rel + " › " + $0 }
            } else if ["xml", "rels", "vml"].contains(ext), !OOXML.isTechnical(rel) {
                if let doc = try? XML.load(u), let r = doc.rootElement() {
                    if leaks(XML.everything(r).map { $0.removingPercentEncoding ?? $0 }) { out.append(rel) }
                } else if let raw = try? String(contentsOf: u, encoding: .utf8), leaks([raw]) {
                    out.append(rel)
                }
            }
            if leaks([(rel as NSString).lastPathComponent]) { out.append(rel) }
        }
        return out
    }
}

/// Archivo suelto de Excel o CSV: anonimiza también su nombre.
public struct FileJob: Sendable {
    public let doc: TabularDocument
    public var report: AnonymizeReport
    /// Nombre propuesto para la copia, sin extensión.
    public let name: String

    public static func run(_ url: URL, vault: Vault, options o: AnonymizeOptions) throws -> FileJob {
        let doc = try DocumentLoader.load(url)
        var rep = try Anonymizer.anonymize(doc, vault: vault, options: o)
        let r = vault.redactor(policy: o.policy, decisions: o.decisions)
        let stem = url.deletingPathExtension().lastPathComponent
        let name = r.at(tr("nombre del archivo o carpeta")).replace(in: stem).0
        rep.findings += r.findings
        rep.codesUsed.formUnion(r.usedCodes)
        rep.left = rep.findings.filter { o.decisions[$0.id] == nil || o.decisions[$0.id] == .ignore }.count
        return FileJob(doc: doc, report: rep, name: FolderWalker.sanitize(name))
    }
}

public enum SafeName {
    /// Nombre de archivo para el historial: sin nombres de alumnos, ni siquiera sueltos.
    public static func of(_ name: String, vault: Vault) -> String {
        let q = vault.redactor().quiet(name)
        if q.clean { return q.text }
        let ext = (name as NSString).pathExtension
        return ext.isEmpty ? "…" : "….\(ext)"
    }
}
