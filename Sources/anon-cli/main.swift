import AnonCore
import Foundation

// Herramienta de pruebas. Uso:
//   anon-cli dump|suggest <archivo>
//   anon-cli anon <entrada> <salida> --vault <ruta> --password <pw> [--names 0,1 --clear 3 --age 4 --header 0 --sheet 0] [--no-backup] [--auto]
//   anon-cli reveal <entrada> <salida> --vault <ruta> --password <pw> [--keep-backup] [--other-password <pw>]
//   anon-cli folder-preview|folder-anon|folder-reveal <origen> [<destino>] --vault <ruta> --password <pw> [--subfolders] [--no-learn]
//       con --scan cover|skip|copy para los PDF e imágenes (también valen archivos sueltos)
//   anon-cli text|untext <texto> --vault … | students --vault … | scan <pdf o imagen>
//   anon-cli term hide|keep <texto> [--label ETIQUETA] --vault … | compare <original> <copia>

var args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func flag(_ name: String) -> Bool { args.contains(name) }
func ints(_ s: String?) -> [Int] { (s ?? "").split(separator: ",").compactMap { Int($0) } }
func url(_ i: Int) -> URL { URL(fileURLWithPath: args[i]) }

func openVault() throws -> Vault {
    let u = URL(fileURLWithPath: opt("--vault")!)
    let pw = opt("--password") ?? ""
    return Vault.exists(at: u) ? try Vault.open(at: u, password: pw) : try Vault.create(at: u, password: pw)
}

/// En pruebas: aplica la propuesta por defecto a cada hallazgo.
func defaults(_ f: [Finding]) -> [String: Decision] {
    Dictionary(f.map { ($0.id, ReviewDefaults.decision(for: $0)) }, uniquingKeysWith: { a, _ in a })
}

func show(_ f: [Finding]) {
    for x in f { print("  HALLAZGO [\(x.source)] \(x.place): …\(x.before)«\(x.word)»\(x.after)… candidatos: \(x.candidates)") }
}

func printFolder(_ r: FolderReport) {
    print("raíz: \(r.rootOriginalName) -> \(r.rootNewName) | renombrados: \(r.renamedCount) aprendidos: \(r.learnedNames.count) dentro: \(r.contentReplacements) datos personales: \(r.personalData) pendientes: \(r.left) desconocidos: \(r.unknownCodes) recuperados: \(r.restoredFromBackup) ajena: \(r.foreign)")
    for e in r.entries { print("  \(e.originalPath)  ->  \(e.newPath)   [\(e.content)] \(e.warnings)") }
    show(r.findings)
}

do {
    switch args.first {
    case "dump":
        for s in try DocumentLoader.load(url(1)).sheets {
            print("== \(s.name) (\(s.rowCount)x\(s.colCount))")
            for r in 0..<s.rowCount { print((0..<s.colCount).map { s.text(r, $0) }.joined(separator: " | ")) }
        }
    case "suggest":
        let doc = try DocumentLoader.load(url(1))
        for (i, s) in doc.sheets.enumerated() {
            let p = Anonymizer.suggestPlan(for: s)
            print(s.name, "fila \(p.headerRow + 1)", p.roles.sorted { $0.key < $1.key }.map { "\(s.text(p.headerRow, $0.key))=\($0.value.rawValue)" }, i)
        }
    case "anon":
        let vault = try openVault()
        var plans: [Int: SheetPlan]
        if let names = opt("--names") {
            var roles: [Int: ColumnRole] = [:]
            ints(names).forEach { roles[$0] = .name }
            ints(opt("--clear")).forEach { roles[$0] = .clear }
            ints(opt("--age")).forEach { roles[$0] = .age }
            plans = [Int(opt("--sheet") ?? "0")!: SheetPlan(headerRow: Int(opt("--header") ?? "0")!, roles: roles)]
        } else {
            plans = vault.plans(for: try DocumentLoader.load(url(1)))
        }
        var o = AnonymizeOptions(plans: plans, addBackupColumn: !flag("--no-backup"))
        if flag("--auto") {
            let pre = try Anonymizer.anonymize(try DocumentLoader.load(url(1)), vault: vault.simulationCopy(), options: o)
            show(pre.findings)
            o.decisions = defaults(pre.findings)
        }
        let doc = try DocumentLoader.load(url(1))
        let rep = try Anonymizer.anonymize(doc, vault: vault, options: o)
        try vault.save()
        try doc.write(to: url(2))
        print("filas: \(rep.rowsProcessed) alumnos: \(rep.studentsInFile) nuevos: \(rep.newStudents) respaldo: \(rep.backupColumns) vaciadas: \(rep.clearedCells) edades: \(rep.agedCells) sustituidos: \(rep.replaced) datos: \(rep.personalData) pendientes: \(rep.left)")
        rep.warnings.forEach { print("AVISO: \($0)") }
        if !flag("--auto") { show(rep.findings) }
        print("verificación:", LeakScanner.scan(url(2), students: vault.students, terms: vault.terms))
    case "reveal":
        let vault = try openVault()
        let doc = try DocumentLoader.load(url(1))
        let rep = try Revealer.reveal(doc, vault: vault, options: RevealOptions(removeBackupColumn: !flag("--keep-backup"), otherPassword: opt("--other-password")))
        try doc.write(to: url(2))
        print("sustituciones: \(rep.replacements) alumnos: \(rep.codes.count) recuperados: \(rep.restoredFromBackup) respaldos: \(rep.backupColumnsFound) ajena: \(rep.foreign) ilegible: \(rep.unreadableBackup) desconocidos: \(rep.unknownCodes)")
    case "folder-preview", "folder-anon":
        let vault = try openVault()
        var o = FolderOptions()
        o.learnFromSpreadsheets = !flag("--no-learn")
        o.subfoldersAreStudents = flag("--subfolders")
        o.scanMode = opt("--scan").flatMap(ScanMode.init(rawValue:)) ?? .cover
        let pre = try FolderAnonymizer.preview(source: url(1), vault: vault, options: o)
        if args[0] == "folder-preview" { printFolder(pre); break }
        if flag("--auto") { o.decisions = defaults(pre.findings) }
        printFolder(try FolderAnonymizer.run(source: url(1), destination: url(2), vault: vault, options: o))
    case "folder-reveal":
        printFolder(try FolderRevealer.run(source: url(1), destination: url(2), vault: try openVault(), otherPassword: opt("--other-password")))
    case "text":
        let vault = try openVault()
        var policy = RedactionPolicy()
        policy.detectPeople = flag("--people")
        let r = vault.redactor(policy: policy)
        print(r.replace(in: args[1]).0)
        show(r.findings)
    case "untext":
        print(CodeReplacer(vault: try openVault()).replace(in: args[1]).0)
    case "scan":
        let r = try DocumentScanner.read(url(1))
        r.pages.forEach { print("[\($0.place)\($0.recognized ? " OCR" : "")] \($0.text)") }
        print("incompleto:", r.incomplete ?? "no")
    case "term":
        let t = try openVault().addTerm(args[1] == "keep" ? .keep : .hide, args[2], label: opt("--label") ?? "")
        print(t.kind.rawValue, t.text, t.label)
    case "compare":
        switch try Comparison.load(original: url(1), copy: url(2)) {
        case .sheets(let s, let other):
            for p in s { print("hoja \(p.before.name) -> \(p.after.name): filas con cambios \(p.changedRows.map { $0 + 1 })") }
            for l in other where l.changed { print("[\(l.place)] \(l.before) -> \(l.after)") }
        case .lines(let l): for x in l where x.changed { print("[\(x.place)] \(x.before) -> \(x.after)") }
        case .pages: print("páginas: \(PageSource(url(1))?.count ?? 0) / \(PageSource(url(2))?.count ?? 0)")
        }
    case "students":
        for s in try openVault().students { print("\(s.code)\t\(s.name)\t\(s.given ?? "-")|\(s.surnames ?? "-")\t\(s.groupsText)") }
    default:
        print("Uso: consulta el principio de Sources/anon-cli/main.swift")
    }
} catch {
    FileHandle.standardError.write(Data("ERROR: \(error.localizedDescription)\n".utf8))
    exit(1)
}
