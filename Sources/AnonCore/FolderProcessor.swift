import Foundation

public struct FolderOptions: Sendable {
    /// Aprende nombres de las listas de Excel/CSV de la carpeta (columnas «Nombre», «Apellidos»…).
    public var learnFromSpreadsheets = true
    /// Cada subcarpeta de primer nivel es un alumno (p. ej. «María López García/»).
    public var subfoldersAreStudents = false
    /// Revisa también el contenido de Excel, CSV, Word, PowerPoint y texto.
    public var processContents = true
    /// Qué hacer con los PDF e imágenes en los que se ven nombres.
    public var scanMode = ScanMode.cover
    public var policy = RedactionPolicy()
    public var group: String?
    public var decisions: [String: Decision] = [:]

    public init() {}
}

public enum ScanMode: String, CaseIterable, Identifiable, Sendable {
    /// Tapar los nombres.
    case cover
    /// No copiar el archivo.
    case skip
    /// Copiarlo tal cual.
    case copy
    public var id: String { rawValue }
}

public enum ContentStatus: Sendable, Equatable {
    /// Carpeta.
    case folder
    /// Se revisará al crear la copia (solo en la vista previa).
    case willReview
    /// Revisado: número de sustituciones hechas dentro.
    case reviewed(Int)
    /// PDF o imagen leído sin encontrar nombres.
    case scannedClean
    /// PDF o imagen con nombres tapados: dónde y cuántos.
    case covered([String], Int)
    /// PDF o imagen con nombres que no se tapan: dónde, y si se ha copiado.
    case flagged([String], copied: Bool)
    /// Copiado tal cual: la app no puede leer su contenido.
    case notReviewed(String)
    /// No se copió porque falló al procesarlo.
    case failed(String)
}

public struct FolderEntry: Identifiable, Sendable {
    public let id: String
    public let originalPath: String
    public let newPath: String
    public let isDirectory: Bool
    public var content: ContentStatus
    public var warnings: [String] = []
    public var renamed: Bool { (originalPath as NSString).lastPathComponent != (newPath as NSString).lastPathComponent }
}

public struct FolderReport: Sendable {
    public var rootOriginalName = ""
    public var rootNewName = ""
    public var entries: [FolderEntry] = []
    /// Nombres que se añaden a la bóveda por primera vez.
    public var learnedNames: [String] = []
    public var restoredFromBackup = 0
    public var foreign = false
    public var unreadableBackup = false
    public var contentReplacements = 0
    public var personalData = 0
    public var codesUsed = Set<String>()
    /// Datos tapados con número: etiqueta y lo que había debajo.
    public var hiddenUsed: [String: String] = [:]
    public var unknownCodes: [String] = []
    /// PDF e imágenes en los que se ha vuelto a poner lo tapado.
    public var restoredScans = 0
    public var skippedLinks = 0
    public var skippedHidden = 0
    public var findings: [Finding] = []
    public var left = 0
    public var outputURL: URL?

    public var renamedCount: Int { entries.filter(\.renamed).count + (rootOriginalName != rootNewName ? 1 : 0) }
    public var notReviewed: [FolderEntry] { entries.filter { if case .notReviewed = $0.content { return true } else { return false } } }
    public var flagged: [FolderEntry] { entries.filter { if case .flagged = $0.content { return true } else { return false } } }
    public var covered: [FolderEntry] { entries.filter { if case .covered = $0.content { return true } else { return false } } }
    public var scannedClean: [FolderEntry] { entries.filter { $0.content == .scannedClean } }
    public var failures: [FolderEntry] { entries.filter { if case .failed = $0.content { return true } else { return false } } }
    public var withWarnings: [FolderEntry] { entries.filter { !$0.warnings.isEmpty } }
}

public enum FileKind: Sendable {
    case spreadsheet, officeText, plainText, scannable, other

    public init(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "xlsx", "xlsm", "csv", "tsv": self = .spreadsheet
        case "docx", "docm", "dotx", "pptx", "pptm", "ppsx", "potx": self = .officeText
        case "txt", "md", "markdown", "text": self = .plainText
        case "pdf": self = .scannable
        default: self = DocumentScanner.imageExtensions.contains(ext) ? .scannable : .other
        }
    }

    /// Formatos que no se pueden leer y que suelen guardar dónde se grabaron.
    static func carriesLocation(_ u: URL) -> Bool {
        ["mov", "mp4", "m4v", "avi", "mkv", "3gp", "mpg", "mpeg", "webm", "m4a", "mp3", "wav", "aac", "dng", "cr2", "cr3", "nef", "arw", "orf", "rw2", "raf"]
            .contains(u.pathExtension.lowercased())
    }
}

/// Recorrido común de la carpeta: crea la copia con los nombres cambiados y procesa cada archivo.
enum FolderWalker {
    static let manifestName = ".respaldo_cifrado.json"

    struct Manifest: Codable {
        var formato = "anonimizador-alumnos-carpeta"
        var cabecera: String
        var entradas: [String: String]
    }

    static func children(_ dir: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey], options: []
        ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func isHidden(_ u: URL) -> Bool {
        u.lastPathComponent.hasPrefix(".") || (try? u.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true
            || u.lastPathComponent.hasPrefix("~$")
    }

    static func isFolder(_ u: URL) -> Bool {
        let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    static func isPackage(_ u: URL) -> Bool {
        let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage == true
    }

    static func isLink(_ u: URL) -> Bool {
        (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    static func allFiles(_ dir: URL) -> [URL] {
        guard let items = try? children(dir) else { return [] }
        return items.flatMap { u -> [URL] in
            if isLink(u) || isHidden(u) { return [] }
            return isFolder(u) ? allFiles(u) : [u]
        }
    }

    static func validate(source: URL, destination: URL) throws {
        let s = source.standardizedFileURL.resolvingSymlinksInPath().path
        let d = destination.standardizedFileURL.resolvingSymlinksInPath().path
        if d == s || d.hasPrefix(s + "/") {
            throw AnonError.invalidFile(tr("La copia no puede guardarse encima ni dentro del original. Elige otro sitio."))
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            throw AnonError.invalidFile(tr("Ya existe «%@» en ese sitio. Elige otro nombre para no sobrescribir nada.", destination.lastPathComponent))
        }
    }

    static func sanitize(_ name: String) -> String {
        var n = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if n.hasPrefix(".") { n = "_" + n.dropFirst() }
        return n.isEmpty ? "_" : n
    }

    static func unique(_ name: String, isDirectory: Bool, used: inout Set<String>) -> String {
        var candidate = name
        var i = 2
        let ext = isDirectory ? "" : (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        while used.contains(candidate.lowercased()) {
            candidate = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
            i += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    /// Cambia el nombre conservando la extensión (salvo en las imágenes que hay que guardar en otro formato).
    static func rename(_ url: URL, isDirectory: Bool, convert: Bool = false, _ replace: (String) -> String) -> String {
        let name = url.lastPathComponent
        let ext = url.pathExtension
        let stem = (name as NSString).deletingPathExtension
        // «Examen. María López» no tiene extensión: lo que sigue al punto es parte del nombre.
        if isDirectory || ext.isEmpty || ext.count > 5 || ext.contains(" ") { return sanitize(replace(name)) }
        return sanitize(replace(stem)) + "." + (convert ? ImageFile.outputExtension(ext) : ext)
    }

    struct Outcome {
        var status: ContentStatus
        var warnings: [String] = []
        var changes: Int {
            switch status {
            case .reviewed(let n), .covered(_, let n): return n
            default: return 0
            }
        }
    }

    /// Recorre `src` y, si `dst` no es nil, crea la copia.
    static func walk(_ src: URL, _ dst: URL?, relative: String, newRelative: String, convert: Bool = false, progress: (String) throws -> Void,
                     rename replace: (String, String) -> String, content: (URL, URL?, String) throws -> Outcome, report: inout FolderReport) throws {
        var used = Set<String>()
        for child in try children(src) {
            if isLink(child) { report.skippedLinks += 1; continue }
            if isHidden(child) {
                if ![".DS_Store", ".localized", manifestName].contains(child.lastPathComponent) { report.skippedHidden += 1 }
                continue
            }
            let dir = isFolder(child)
            let origRel = relative.isEmpty ? child.lastPathComponent : relative + "/" + child.lastPathComponent
            try progress(origRel)
            let newName = unique(rename(child, isDirectory: dir, convert: convert) { replace($0, origRel) }, isDirectory: dir, used: &used)
            let newRel = newRelative.isEmpty ? newName : newRelative + "/" + newName
            let target = dst?.appendingPathComponent(newName, isDirectory: dir)
            if dir {
                if let target { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false) }
                report.entries.append(FolderEntry(id: origRel, originalPath: origRel, newPath: newRel, isDirectory: true, content: .folder))
                try walk(child, target, relative: origRel, newRelative: newRel, convert: convert, progress: progress, rename: replace, content: content, report: &report)
            } else {
                let o = try content(child, target, origRel)
                report.contentReplacements += o.changes
                report.entries.append(FolderEntry(id: origRel, originalPath: origRel, newPath: newRel, isDirectory: false,
                                                  content: o.status, warnings: o.warnings))
            }
        }
    }

    static func copy(_ src: URL, _ dst: URL) throws {
        try FileManager.default.copyItem(at: src, to: dst)
        Shell.stripExtendedAttributes(dst)
    }
}

// MARK: - Anonimizar

public enum FolderAnonymizer {
    /// Analiza todo sin escribir nada ni guardar la bóveda.
    public static func preview(source: URL, vault: Vault, options: FolderOptions,
                               progress: @escaping (String) throws -> Void = { _ in }) throws -> FolderReport {
        try process(source: source, destination: nil, vault: vault.simulationCopy(), options: options, progress: progress)
    }

    public static func run(source: URL, destination: URL, vault: Vault, options: FolderOptions,
                           progress: @escaping (String) throws -> Void = { _ in }) throws -> FolderReport {
        try FolderWalker.validate(source: source, destination: destination)
        var created = false
        do {
            var r = try process(source: source, destination: destination, vault: vault, options: options, progress: progress, created: &created)
            try vault.save()
            r.outputURL = destination
            return r
        } catch {
            // Una copia a medias podría confundirse con una terminada.
            if created { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
    }

    /// Añade a la bóveda los alumnos de las subcarpetas y de las listas. Devuelve los planes de cada lista.
    private static func learn(_ source: URL, vault: Vault, options o: FolderOptions,
                              progress: (String) throws -> Void = { _ in }) throws -> [String: [Int: SheetPlan]] {
        let isFolder = FolderWalker.isFolder(source)
        var plans: [String: [Int: SheetPlan]] = [:]
        if isFolder, o.subfoldersAreStudents {
            for c in try FolderWalker.children(source) where FolderWalker.isFolder(c) && !FolderWalker.isLink(c) && !FolderWalker.isHidden(c) {
                let n = Vault.cleanName(stripNumbering(c.lastPathComponent).replacingOccurrences(of: "_", with: " "))
                let code = vault.codeRegex().firstMatch(in: n, range: NSRange(n.startIndex..., in: n))
                if !Tokenizer.words(n).isEmpty, code == nil { vault.code(forName: n, group: o.group) }
            }
        }
        if o.learnFromSpreadsheets, o.processContents {
            for f in isFolder ? FolderWalker.allFiles(source) : [source] where FileKind(f) == .spreadsheet {
                try progress(f.lastPathComponent)
                guard let doc = try? DocumentLoader.load(f) else { continue }
                let p = vault.plans(for: doc)
                guard !p.isEmpty else { continue }
                plans[f.path] = p
                for n in Anonymizer.extractNames(from: doc, plans: p, vault: vault) { vault.code(for: n, group: o.group) }
            }
        }
        return plans
    }

    /// Quita numeraciones como «01 - » o «3. » del principio.
    static func stripNumbering(_ s: String) -> String {
        s.replacingOccurrences(of: "^\\s*[0-9]+\\s*[-._)]*\\s*", with: "", options: .regularExpression)
    }

    private static func process(source: URL, destination: URL?, vault: Vault, options: FolderOptions,
                                progress: @escaping (String) throws -> Void) throws -> FolderReport {
        var c = false
        return try process(source: source, destination: destination, vault: vault, options: options, progress: progress, created: &c)
    }

    private static func process(source: URL, destination: URL?, vault: Vault, options o: FolderOptions,
                                progress: @escaping (String) throws -> Void, created: inout Bool) throws -> FolderReport {
        var report = FolderReport()
        let isFolder = FolderWalker.isFolder(source)
        let before = vault.students.count
        var codes = Set<String>()

        // 1. Aprender nombres.
        let plans = try learn(source, vault: vault, options: o, progress: progress)
        report.learnedNames = vault.students.dropFirst(before).map(\.name)

        // 2. Copiar con los nombres sustituidos.
        let redactor = vault.redactor(policy: o.policy, decisions: o.decisions)
        let rename: (String, String) -> String = { name, rel in
            redactor.at(tr("nombre del archivo o carpeta"), source: rel).replace(in: name).0
        }

        let content: (URL, URL?, String) throws -> FolderWalker.Outcome = { src, dst, rel in
            redactor.source = rel
            redactor.place = ""
            let kind = FileKind(src)
            do {
                if FolderWalker.isPackage(src) || kind == .other || (kind != .scannable && !o.processContents) {
                    if let dst { try FolderWalker.copy(src, dst) }
                    return .init(status: .notReviewed(FileKind.carriesLocation(src) ? tr("vídeo, audio o foto sin procesar: puede llevar dentro la ubicación u otros datos")
                                                      : tr("formato que la app no puede leer")))
                }
                switch kind {
                case .spreadsheet:
                    let doc = try DocumentLoader.load(src)
                    var n = 0
                    var warnings: [String] = []
                    if let p = plans[src.path] {
                        let opt = AnonymizeOptions(plans: p, addBackupColumn: false, policy: o.policy, group: o.group, decisions: o.decisions)
                        let rep = try Anonymizer.anonymize(doc, vault: vault, options: opt, redactor: redactor)
                        codes.formUnion(rep.codesUsed)
                        n = rep.rowsProcessed + rep.replaced + rep.clearedCells + rep.agedCells
                        warnings = rep.warnings
                    } else {
                        n = try Anonymizer.redactAll(doc, redactor: redactor, policy: o.policy)
                        warnings = doc.warnings
                    }
                    if let dst { try doc.write(to: dst) }
                    return try verified(dst, n, warnings, vault)
                case .officeText:
                    let r = try OOXMLText.redact(src: src, dst: dst, redactor: redactor, policy: o.policy)
                    return try verified(dst, r.count, r.warnings, vault)
                case .plainText:
                    let (text, n) = redactor.at(tr("texto")).replace(in: try TextFile.decode(Data(contentsOf: src)))
                    if let dst { try Data(text.utf8).write(to: dst) }
                    return try verified(dst, n, [], vault)
                case .scannable:
                    return try scan(src, dst, o, redactor, vault) { try progress(rel + " · " + $0) }
                case .other:
                    return .init(status: .notReviewed(""))
                }
            } catch {
                // Nunca se copia el original si no se pudo revisar: podría llevar nombres.
                if let dst { try? FileManager.default.removeItem(at: dst) }
                if error is CancellationError { throw error }
                return .init(status: .failed(error.localizedDescription))
            }
        }

        report.rootOriginalName = source.lastPathComponent
        report.rootNewName = FolderWalker.rename(source, isDirectory: isFolder, convert: true) { rename($0, source.lastPathComponent) }
        if isFolder {
            if let destination {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                created = true
            }
            try FolderWalker.walk(source, destination, relative: "", newRelative: "", convert: true, progress: progress, rename: rename, content: content, report: &report)
        } else {
            try progress(source.lastPathComponent)
            created = destination != nil
            let out = try content(source, destination, source.lastPathComponent)
            if destination != nil, case .failed(let msg) = out.status { throw AnonError.invalidFile(msg) }
            report.contentReplacements += out.changes
            report.entries = [FolderEntry(id: source.lastPathComponent, originalPath: source.lastPathComponent, newPath: report.rootNewName,
                                          isDirectory: false, content: out.status, warnings: out.warnings)]
            report.rootOriginalName = report.rootNewName
        }
        codes.formUnion(redactor.usedCodes)
        report.codesUsed = codes
        report.findings = redactor.findings
        report.personalData = redactor.piiTotal
        report.left = redactor.findings.filter { o.decisions[$0.id] == nil || o.decisions[$0.id] == .ignore }.count

        report.hiddenUsed = redactor.usedHidden
        // 3. Respaldo cifrado: permite revelar la carpeta aunque se pierda la bóveda.
        if isFolder, let destination { try writeManifest(codes, report.hiddenUsed, vault, in: destination) }
        return report
    }

    private static func writeManifest(_ codes: Set<String>, _ hidden: [String: String], _ vault: Vault, in folder: URL) throws {
        guard !codes.isEmpty || !hidden.isEmpty else { return }
        var entries: [String: String] = [:]
        for c in codes { if let n = vault.name(forCode: c) { entries[c] = try vault.encryptForBackup(code: c, name: n) } }
        // Los datos tapados con número también: así se revelan aunque se pierda la bóveda.
        for (label, value) in hidden { entries[label] = try vault.encryptForBackup(code: label, name: value) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(FolderWalker.Manifest(cabecera: vault.backupHeader, entradas: entries)).write(to: folder.appendingPathComponent(FolderWalker.manifestName))
    }

    /// Última comprobación sobre el archivo ya escrito. Si quedan nombres, no se entrega.
    private static func verified(_ dst: URL?, _ n: Int, _ warnings: [String], _ vault: Vault) throws -> FolderWalker.Outcome {
        if let dst {
            let left = LeakScanner.scan(dst, students: vault.students, terms: vault.terms)
            if !left.isEmpty {
                throw AnonError.invalidFile(tr("la verificación final ha encontrado nombres en: %@", left.prefix(4).joined(separator: ", ")))
            }
        }
        return .init(status: .reviewed(n), warnings: warnings)
    }

    // MARK: PDF e imágenes

    private static func scan(_ src: URL, _ dst: URL?, _ o: FolderOptions, _ redactor: Redactor, _ vault: Vault,
                             _ progress: (String) throws -> Void) throws -> FolderWalker.Outcome {
        let pdf = src.pathExtension.lowercased() == "pdf"
        let data = try Data(contentsOf: src, options: .mappedIfSafe)
        let res = try DocumentScanner.read(data, pdf: pdf, progress: progress)
        if o.scanMode != .copy, let why = res.incomplete { throw AnonError.invalidFile(why) }
        // Solo al tapar se sustituye algo; si no, se usa un buscador aparte para no preguntar por lo que no se va a cambiar.
        let plan = ScanCover.plan(res, o.scanMode == .cover ? redactor : vault.redactor(policy: o.policy))
        func write(_ plan: ScanCover.Plan) throws {
            guard let dst else { return }
            try writeScan(data, src.pathExtension, dst, res, plan, [:], vault, o, progress)
        }
        switch o.scanMode {
        case .cover:
            try write(plan)
            if plan.count > 0 || (dst == nil && plan.found) { return .init(status: .covered(plan.places, plan.count), warnings: res.warnings) }
            return .init(status: plan.found ? .reviewed(0) : .scannedClean, warnings: res.warnings)
        case .skip:
            if plan.found { return .init(status: .flagged(plan.places, copied: false)) }
            try write(plan)
            return .init(status: .scannedClean, warnings: res.warnings)
        case .copy:
            guard plan.found || res.incomplete != nil else {
                try write(plan)
                return .init(status: .scannedClean, warnings: res.warnings)
            }
            if pdf || ImageFile.open(data) == nil {
                if let dst { try FolderWalker.copy(src, dst) }
            } else if let dst {
                // Aun sin tapar nada, una foto no tiene por qué llevar dentro dónde se hizo.
                try ImageFile.rewrite(data, ext: src.pathExtension, to: dst)
            }
            return .init(status: res.incomplete.map { .notReviewed($0) } ?? .flagged(plan.places, copied: true))
        }
    }

    private static func writeScan(_ data: Data, _ ext: String, _ dst: URL, _ res: DocumentScanner.Result, _ plan: ScanCover.Plan,
                                  _ manual: [Int: [CoverBox]], _ vault: Vault, _ o: FolderOptions, _ progress: (String) throws -> Void) throws {
        let checker = vault.redactor(policy: RedactionPolicy(hidePII: o.policy.hidePII))
        // Lo que se tapa viaja cifrado dentro del archivo, para poder revelarlo.
        let sealer = o.policy.coverBackup ? vault.sealer : nil
        if ext.lowercased() == "pdf" {
            try ScanCover.writePDF(data, to: dst, result: res, plan: plan, manual: manual, checker: checker, sealer: sealer, progress: progress)
        } else {
            try ScanCover.writeImage(data, ext: ext, to: dst, plan: plan, manual: manual, checker: checker, sealer: sealer)
        }
    }

    /// Vuelve a tapar archivos de una copia ya hecha, con recuadros dibujados a mano.
    /// `manual`: por ruta original, los recuadros de cada página.
    public static func addBoxes(_ manual: [String: [Int: [CoverBox]]], to report: inout FolderReport, source: URL, copy: URL, vault: Vault,
                                options o: FolderOptions, progress: (String) throws -> Void = { _ in }) throws {
        let isFolder = FolderWalker.isFolder(source)
        for (rel, boxes) in manual.sorted(by: { $0.key < $1.key }) where boxes.values.contains(where: { !$0.isEmpty }) {
            guard let k = report.entries.firstIndex(where: { $0.originalPath == rel }) else { continue }
            let src = isFolder ? source.appendingPathComponent(rel) : source
            let dst = isFolder ? copy.appendingPathComponent(report.entries[k].newPath) : copy
            let data = try Data(contentsOf: src, options: .mappedIfSafe)
            let res = try DocumentScanner.read(data, pdf: src.pathExtension.lowercased() == "pdf") { try progress(rel + " · " + $0) }
            let redactor = vault.redactor(policy: o.policy, decisions: o.decisions).at("", source: rel)
            let plan = o.scanMode == .cover ? ScanCover.plan(res, redactor) : ScanCover.Plan()
            let tmp = dst.deletingLastPathComponent().appendingPathComponent(".anon-\(UUID().uuidString)." + dst.pathExtension)
            defer { try? FileManager.default.removeItem(at: tmp) }
            try writeScan(data, src.pathExtension, tmp, res, plan, boxes, vault, o) { try progress(rel + " · " + $0) }
            if FileManager.default.fileExists(atPath: dst.path) {
                _ = try FileManager.default.replaceItemAt(dst, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: dst)
            }
            let all = boxes.values.flatMap { $0 }
            report.contentReplacements += all.count
            var places = plan.places
            for n in boxes.keys.sorted() where !boxes[n]!.isEmpty {
                places.append((res.count > 1 ? tr("página %d", n + 1) : tr("imagen")) + ": " + tr("%d a mano", boxes[n]!.count))
            }
            report.entries[k].content = .covered(places, plan.count + all.count)
            report.codesUsed.formUnion(all.map(\.label).filter { vault.student(forCode: $0) != nil })
        }
        if isFolder { try writeManifest(report.codesUsed, report.hiddenUsed, vault, in: copy) }
    }
}

// MARK: - Revelar

public enum FolderRevealer {
    public static func preview(source: URL, vault: Vault, otherPassword: String? = nil) throws -> FolderReport {
        var c = false
        return try process(source: source, destination: nil, vault: vault.simulationCopy(), otherPassword: otherPassword, created: &c)
    }

    public static func run(source: URL, destination: URL, vault: Vault, otherPassword: String? = nil) throws -> FolderReport {
        try FolderWalker.validate(source: source, destination: destination)
        var created = false
        do {
            var r = try process(source: source, destination: destination, vault: vault, otherPassword: otherPassword, created: &created)
            try vault.save()
            r.outputURL = destination
            return r
        } catch {
            if created { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
    }

    private static func process(source: URL, destination: URL?, vault: Vault, otherPassword: String?, created: inout Bool) throws -> FolderReport {
        var report = FolderReport()
        let isFolder = FolderWalker.isFolder(source)
        // 1. Respaldo cifrado de la carpeta.
        var map = BackupMap()
        var blind = false
        var hiddenMap: [String: String] = [:]
        let manifestURL = (isFolder ? source : source.deletingLastPathComponent()).appendingPathComponent(FolderWalker.manifestName)
        if let data = try? Data(contentsOf: manifestURL), let m = try? JSONDecoder().decode(FolderWalker.Manifest.self, from: data) {
            let own = vault.ownsBackup(header: m.cabecera)
            let all = m.entradas.sorted { $0.key < $1.key }.compactMap { code, token in
                vault.decryptBackup(token, header: m.cabecera, otherPassword: otherPassword).map { (code, $0) }
            }
            // Las entradas entre corchetes son datos tapados; las demás, alumnos.
            let entries = all.filter { !$0.0.hasPrefix("[") }
            for (label, content) in all where label.hasPrefix("[") {
                hiddenMap[label] = content.name
                let ns = label as NSString
                if own, let m = Redactor.numberedPattern.firstMatch(in: label, range: NSRange(location: 0, length: ns.length)), let n = Int(ns.substring(with: m.range(at: 2))),
                   vault.hiddenValue(label: ns.substring(with: m.range(at: 1)), number: n) == nil {
                    vault.restoreHidden(label: ns.substring(with: m.range(at: 1)), number: n, value: content.name)
                }
            }
            map = BackupMap.build(entries, own: own, vault: vault)
            blind = !own && entries.isEmpty && !m.entradas.isEmpty
            report.unreadableBackup = blind
            report.foreign = map.foreign
            report.restoredFromBackup = map.restored
        }

        // 2. Copiar cambiando códigos por nombres.
        let fileRenamer = CodeReplacer(vault: vault, overrides: map.names, foreign: map.foreign || blind, hidden: hiddenMap)
        fileRenamer.safeForFileNames = true
        let textReplacer = CodeReplacer(vault: vault, overrides: map.names, foreign: map.foreign || blind, hidden: hiddenMap)
        var unknown = Set<String>()
        var codes = Set<String>()
        let rename: (String, String) -> String = { name, _ in fileRenamer.replace(in: name).0 }

        textReplacer.otherPassword = otherPassword
        var scanBlind = false
        var scanRestored = 0
        let content: (URL, URL?, String) -> FolderWalker.Outcome = { src, dst, _ in
            let kind = FileKind(src)
            do {
                if FolderWalker.isPackage(src) || kind == .other {
                    if let dst { try FileManager.default.copyItem(at: src, to: dst) }
                    return .init(status: .notReviewed(tr("formato que la app no puede leer")))
                }
                if kind == .scannable {
                    // Lo tapado vuelve tal cual si viaja cifrado dentro; si no, el nombre va encima de cada código.
                    let r = try ScanReveal.reveal(src, to: dst, vault: vault, replacer: textReplacer, otherPassword: otherPassword)
                    if r.unreadable { scanBlind = true }
                    if r.restored, dst != nil { scanRestored += 1 }
                    return .init(status: dst == nil ? .willReview : .reviewed(r.count))
                }
                guard let dst else { return .init(status: .willReview) }
                switch kind {
                case .spreadsheet:
                    let doc = try DocumentLoader.load(src)
                    let inherit = map.foreign || blind ? textReplacer : nil
                    let rep = try Revealer.reveal(doc, vault: vault, options: RevealOptions(otherPassword: otherPassword), inherited: inherit)
                    unknown.formUnion(rep.unknownCodes)
                    codes.formUnion(rep.codes)
                    try doc.write(to: dst)
                    return .init(status: .reviewed(rep.replacements))
                case .officeText:
                    return .init(status: .reviewed(try OOXMLText.reveal(src: src, dst: dst, replacer: textReplacer)))
                default:
                    let (text, n) = textReplacer.replace(in: try TextFile.decode(Data(contentsOf: src)))
                    try Data(text.utf8).write(to: dst)
                    return .init(status: .reviewed(n))
                }
            } catch {
                // Al revelar no hay riesgo de exponer nombres: se copia el original.
                if let dst {
                    try? FileManager.default.removeItem(at: dst)
                    try? FileManager.default.copyItem(at: src, to: dst)
                }
                return .init(status: .failed(error.localizedDescription))
            }
        }

        report.rootOriginalName = source.lastPathComponent
        report.rootNewName = FolderWalker.rename(source, isDirectory: isFolder) { rename($0, "") }
        if isFolder {
            if let destination {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                created = true
            }
            try FolderWalker.walk(source, destination, relative: "", newRelative: "", progress: { _ in }, rename: rename, content: content, report: &report)
        } else {
            created = destination != nil
            let out = content(source, destination, "")
            report.contentReplacements += out.changes
            report.entries = [FolderEntry(id: source.lastPathComponent, originalPath: source.lastPathComponent, newPath: report.rootNewName,
                                          isDirectory: false, content: out.status)]
            report.rootOriginalName = report.rootNewName
        }
        if scanBlind { report.unreadableBackup = true }
        report.restoredScans = scanRestored
        unknown.formUnion(fileRenamer.unknownCodes)
        unknown.formUnion(textReplacer.unknownCodes)
        codes.formUnion(fileRenamer.usedCodes)
        codes.formUnion(textReplacer.usedCodes)
        report.codesUsed = codes
        report.unknownCodes = unknown.sorted()
        return report
    }
}
