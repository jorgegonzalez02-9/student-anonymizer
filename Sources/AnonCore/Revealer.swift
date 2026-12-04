import Foundation

public struct RevealOptions: Sendable {
    public var removeBackupColumn: Bool
    /// Contraseña con la que se cifró el respaldo, si no es la de la bóveda actual.
    public var otherPassword: String?
    public init(removeBackupColumn: Bool = true, otherPassword: String? = nil) {
        self.removeBackupColumn = removeBackupColumn
        self.otherPassword = otherPassword
    }
}

public struct RevealReport: Sendable {
    public var replacements = 0
    public var codes = Set<String>()
    public var restoredFromBackup = 0
    public var backupColumnsFound = 0
    /// El respaldo no se pudo leer: probablemente usa otra contraseña.
    public var unreadableBackup = false
    /// El archivo se anonimizó con otra bóveda y se ha usado su propio respaldo.
    public var foreign = false
    public var unknownCodes: [String] = []
}

/// Correspondencias código → nombre que trae un archivo o carpeta en su respaldo cifrado.
struct BackupMap {
    var names: [String: String] = [:]
    var restored = 0
    var foreign = false
    var unreadable = false

    /// Si el respaldo es de esta bóveda, solo completa lo que falte. Si es de otra, manda el respaldo:
    /// el mismo código puede ser de una persona distinta.
    static func build(_ entries: [(code: String, content: Vault.BackupContent)], own: Bool, vault: Vault) -> BackupMap {
        var m = BackupMap()
        m.foreign = !own && !entries.isEmpty
        var conflicting = Set<String>()
        var full: [String: Vault.BackupContent] = [:]
        for (code, c) in entries {
            if let prev = m.names[code], Vault.normalize(prev) != Vault.normalize(c.name) { conflicting.insert(code) }
            m.names[code] = c.name
            full[code] = c
        }
        for c in conflicting { m.names[c] = nil }
        if own {
            for (code, name) in m.names.sorted(by: { $0.key < $1.key }) where vault.name(forCode: code) == nil {
                if vault.restore(code: code, name: name, given: full[code]?.given, surnames: full[code]?.surnames) { m.restored += 1 }
            }
            m.names = m.names.filter { vault.name(forCode: $0.key) == nil }
        } else if vault.students.isEmpty || m.names.allSatisfy({ c, n in vault.name(forCode: c).map { Vault.normalize($0) == Vault.normalize(n) } ?? true }) {
            // Bóveda nueva o compatible: se recuperan los alumnos.
            for (code, name) in m.names.sorted(by: { $0.key < $1.key }) {
                if vault.restore(code: code, name: name, given: full[code]?.given, surnames: full[code]?.surnames) { m.restored += 1 }
            }
        }
        return m
    }
}

public enum Revealer {
    public static func reveal(_ doc: TabularDocument, vault: Vault, options o: RevealOptions = RevealOptions(),
                              inherited: CodeReplacer? = nil) throws -> RevealReport {
        var report = RevealReport()
        var unknown = Set<String>()

        // 1. Leer las columnas de respaldo de todas las hojas.
        var backupCols: [Int: (row: Int, col: Int)] = [:]
        var entries: [(String, Vault.BackupContent)] = []
        var own = true
        for (si, sheet) in doc.sheets.enumerated() {
            search: for r in 0..<min(sheet.rowCount, 30) {
                for c in 0..<sheet.colCount where Vault.isBackupHeader(sheet.text(r, c)) {
                    backupCols[si] = (r, c)
                    break search
                }
            }
            guard let b = backupCols[si] else { continue }
            report.backupColumnsFound += 1
            let header = sheet.text(b.row, b.col)
            let mine = vault.ownsBackup(header: header)
            if !mine { own = false }
            var tokens = 0, read = 0
            let regex = vault.codeRegex()
            for row in (b.row + 1)..<max(b.row + 1, sheet.rowCount) {
                let token = sheet.text(row, b.col)
                guard !token.isEmpty else { continue }
                tokens += 1
                guard let content = vault.decryptBackup(token, header: header, otherPassword: o.otherPassword) else { continue }
                read += 1
                if let code = content.code {
                    entries.append((code, content))
                } else {
                    // Respaldo de la primera versión: el código está en la misma fila.
                    for c in 0..<sheet.colCount where c != b.col {
                        if let code = wholeCode(sheet.text(row, c), regex) { entries.append((code, content)); break }
                    }
                }
            }
            if tokens > 0 && read == 0 { report.unreadableBackup = true }
        }
        let map = BackupMap.build(entries, own: own, vault: vault)
        report.restoredFromBackup = map.restored
        report.foreign = map.foreign
        // Respaldo ajeno e ilegible: revelar con esta bóveda podría poner los nombres de otros alumnos.
        let blind = !own && entries.isEmpty
        let replacer = inherited ?? CodeReplacer(vault: vault, overrides: map.names, foreign: map.foreign || blind)
        replacer.otherPassword = replacer.otherPassword ?? o.otherPassword

        // 2. Sustituir los códigos por nombres en todas las celdas de texto.
        for (si, sheet) in doc.sheets.enumerated() {
            for (key, info) in sheet.cells where info.isText && key.col != backupCols[si]?.col {
                let (text, n) = replacer.replace(in: info.text)
                guard n > 0 else { continue }
                if info.hasFormula {
                    doc.setCachedText(sheet: si, row: key.row, col: key.col, value: text)
                } else {
                    doc.setCell(sheet: si, row: key.row, col: key.col, value: text)
                }
                report.replacements += n
            }
            report.replacements += splitNames(doc, si, sheet, vault, replacer)
            // 3. Quitar la columna de respaldo.
            if o.removeBackupColumn, let b = backupCols[si], !report.unreadableBackup {
                for row in b.row..<max(b.row + 1, sheet.rowCount) where sheet.cell(row, b.col) != nil {
                    doc.setCell(sheet: si, row: row, col: b.col, value: nil)
                }
            }
        }
        if let x = doc as? XLSXDocument { report.replacements += try x.reveal(with: replacer) }
        unknown.formUnion(replacer.unknownCodes)
        if report.restoredFromBackup > 0 { try vault.save() }
        report.codes = replacer.usedCodes
        report.unknownCodes = unknown.sorted()
        return report
    }

    /// Si la lista tenía nombre y apellidos en dos columnas, devuelve cada uno a la suya.
    private static func splitNames(_ doc: TabularDocument, _ si: Int, _ sheet: SheetGrid, _ vault: Vault, _ replacer: CodeReplacer) -> Int {
        let plan = Anonymizer.suggestPlan(for: sheet)
        let cols = plan.columns(.name)
        let isSurname: (Int) -> Bool = { c in
            !Set(Tokenizer.words(sheet.text(plan.headerRow, c)).map(\.folded)).isDisjoint(with: Anonymizer.surnameWords)
        }
        guard cols.count == 2, isSurname(cols[0]) != isSurname(cols[1]), sheet.rowCount > plan.headerRow + 1 else { return 0 }
        let (sn, g) = isSurname(cols[0]) ? (cols[0], cols[1]) : (cols[1], cols[0])
        let regex = vault.codeRegex()
        var n = 0
        for row in (plan.headerRow + 1)..<sheet.rowCount {
            let a = sheet.text(row, sn), b = sheet.text(row, g)
            // El nombre que se va a poner tiene que ser el mismo alumno (el archivo puede ser de otra bóveda).
            guard a.isEmpty != b.isEmpty, let code = wholeCode(a.isEmpty ? b : a, regex),
                  let shown = replacer.matches(in: code).first?.replacement,
                  let s = vault.student(forCode: code), Vault.normalize(s.name) == Vault.normalize(shown),
                  let given = s.given, let surnames = s.surnames else { continue }
            doc.setCell(sheet: si, row: row, col: sn, value: surnames)
            doc.setCell(sheet: si, row: row, col: g, value: given)
            n += 1
        }
        return n
    }

    private static func wholeCode(_ text: String, _ regex: NSRegularExpression) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces) as NSString
        guard let m = regex.firstMatch(in: t as String, range: NSRange(location: 0, length: t.length)), m.range.length == t.length else { return nil }
        return t.substring(with: m.range(at: 1)).uppercased() + "-" + t.substring(with: m.range(at: 3))
    }
}
