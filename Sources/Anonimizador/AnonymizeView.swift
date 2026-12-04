import AnonCore
import AppKit
import SwiftUI

@MainActor
final class AnonymizeModel: ObservableObject {
    @Published var sheetURL: URL?
    @Published var doc: TabularDocument?
    @Published var batchURL: URL?
    @Published var plans: [Int: SheetPlan] = [:]
    @Published var sheetIndex = 0
    @Published var group = ""
    @Published var addBackup = true
    @Published var report: AnonymizeReport?
    @Published var saved: URL?
    @Published var error: String?
    @Published var working = false
    // Carpetas y archivos sueltos
    @Published var options = FolderOptions()
    @Published var preview: FolderReport?
    @Published var result: FolderReport?
    @Published var job = Job()
    /// Perfil aplicado a las columnas.
    @Published var profileID: UUID?
    let gate = ReviewGate()
    let compareGate = CompareGate()
    private var generation = 0

    func reset() {
        job.cancel()
        generation += 1
        sheetURL = nil
        doc = nil
        batchURL = nil
        plans = [:]
        report = nil
        saved = nil
        error = nil
        preview = nil
        result = nil
        profileID = nil
        working = false
    }

    func load(_ url: URL, model: AppModel) {
        guard !working else { return }
        reset()
        let ext = url.pathExtension.lowercased()
        if url.isFolder || (![.spreadsheet, .other].contains(FileKind(url))) {
            batchURL = url
            options = FolderOptions()
            analyze(model)
            return
        }
        working = true
        Task {
            do {
                let d = try await Task.detached { try DocumentLoader.load(url) }.value
                doc = d
                sheetURL = url
                if let p = ColumnProfile.best(for: d, in: model.vault?.profiles ?? []) { apply(p) } else { applySuggestion() }
            } catch {
                self.error = ["xls", "numbers"].contains(ext) || FileKind(url) == .spreadsheet ? error.localizedDescription
                    : tr("La app no puede leer archivos .%@. Usa Excel, CSV, Word, PowerPoint, PDF, texto o imágenes.", ext)
            }
            working = false
        }
    }

    private var cleanGroup: String? {
        let g = group.trimmingCharacters(in: .whitespaces)
        return g.isEmpty ? nil : g
    }

    // MARK: Hoja de cálculo

    var usedPlans: [Int: SheetPlan] { plans.filter { !$0.value.roles.isEmpty } }
    var hasNames: Bool { plans.values.contains { !$0.columns(.name).isEmpty } }

    private func showFirstList() {
        report = nil
        sheetIndex = plans.sorted { $0.key < $1.key }.first { !$0.value.columns(.name).isEmpty }?.key ?? 0
    }

    func applySuggestion() {
        guard let d = doc else { return }
        profileID = nil
        plans = Dictionary(uniqueKeysWithValues: d.sheets.enumerated().map { ($0, Anonymizer.suggestPlan(for: $1)) })
        showFirstList()
    }

    func apply(_ p: ColumnProfile) {
        guard let d = doc else { return }
        profileID = p.id
        plans = p.plans(for: d)
        addBackup = p.addBackup
        if !p.group.isEmpty { group = p.group }
        showFirstList()
    }

    /// Guarda lo marcado como perfil (o actualiza el que se llame igual).
    func saveProfile(_ name: String, _ model: AppModel) throws {
        guard let d = doc else { return }
        let p = ColumnProfile(name: name, doc: d, plans: usedPlans, addBackup: addBackup, group: cleanGroup ?? "")
        try model.edit { try $0.saveProfile(p) }
        profileID = p.id
    }

    func runSheet(_ model: AppModel) {
        guard let url = sheetURL else { return }
        let base = AnonymizeOptions(plans: usedPlans, addBackupColumn: addBackup, policy: Pref.policy, group: cleanGroup)
        working = true
        error = nil
        report = nil
        saved = nil
        Task {
            defer { working = false }
            do {
                let (findings, students) = try await model.analyze { v in (try FileJob.run(url, vault: v, options: base).report.findings, v.students) }
                guard let decisions = await gate.ask(findings, students: students) else { return }
                var o = base
                o.decisions = decisions
                let final = o
                prepare: while true {
                    // La copia se hace aparte y solo se lleva a su sitio cuando se acepta.
                    let stage = try Stage()
                    let staged = stage.dir.appendingPathComponent("copia." + url.pathExtension)
                    let d = try await model.draft { v -> (AnonymizeReport, String, [Student]) in
                        let j = try FileJob.run(url, vault: v, options: final)
                        try j.doc.write(to: staged)
                        var rep = j.report
                        rep.leftovers = LeakScanner.scan(staged, students: v.students, terms: v.terms)
                        return (rep, j.name, v.students)
                    }
                    let name = d.value.1 + "_anonimo." + url.pathExtension
                    let compare = Pref.compareFirst ? CompareModel.single(url, copy: staged, name: name, leftovers: d.value.0.leftovers, students: d.value.2, stage: stage) : nil
                    while true {
                        if let compare {
                            switch await compareGate.ask(compare) {
                            case .cancel: return
                            case .redo: continue prepare
                            case .save: try? await Task.sleep(nanoseconds: 350_000_000)
                            }
                        }
                        guard let out = Panels.save(name, nextTo: url, message: tr("Guardar la copia anonimizada")) else {
                            if compare != nil { continue }
                            return
                        }
                        guard !Panels.same(out, url) else {
                            error = tr("Elige otro nombre: ese es el archivo original.")
                            return
                        }
                        // Primero la bóveda: una copia cuyos códigos no estuvieran guardados no se podría revelar.
                        try model.commit(d.vault)
                        try Stage.deliver(staged, to: out)
                        model.log(HistoryEntry(action: .anonymizeFile, item: SafeName.of(out.lastPathComponent, vault: d.vault),
                                               codes: d.value.0.codesUsed.sorted(), pending: d.value.0.left))
                        report = d.value.0
                        saved = out
                        return
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Carpetas, Word, PowerPoint, PDF…

    func analyze(_ model: AppModel) {
        guard let url = batchURL else { return }
        job.cancel()
        let j = Job()
        job = j
        generation += 1
        let g = generation
        preview = nil
        result = nil
        error = nil
        working = true
        var o = options
        o.policy = Pref.policy
        o.scanMode = Pref.scanMode
        let opts = o
        Task {
            do {
                let p = try await model.analyze { v in try FolderAnonymizer.preview(source: url, vault: v, options: opts) { try j.report($0) } }
                if g == generation { preview = p }
            } catch is CancellationError {
                if g == generation { error = tr("Análisis cancelado.") }
            } catch {
                if g == generation { self.error = error.localizedDescription }
            }
            if g == generation { working = false }
        }
    }

    func runBatch(_ model: AppModel) {
        guard let url = batchURL, let p = preview else { return }
        var base = options
        base.policy = Pref.policy
        base.scanMode = Pref.scanMode
        base.group = cleanGroup
        let start = base
        let j = Job()
        job = j
        working = true
        error = nil
        result = nil
        Task {
            defer { working = false }
            do {
                let students = try await model.analyze { v -> [Student] in
                    for n in p.learnedNames { v.code(forName: n) }
                    return v.students
                }
                guard let decisions = await gate.ask(p.findings, students: students) else { return }
                var o = start
                o.decisions = decisions
                let final = o
                let isFolder = url.isFolder
                var boxes: CompareModel.Boxes = [:]
                prepare: while true {
                    let stage = try Stage()
                    let staged = stage.dir.appendingPathComponent(isFolder ? "copia" : "copia." + url.pathExtension)
                    let d = try await model.draft { v -> (FolderReport, [Student]) in
                        (try FolderAnonymizer.run(source: url, destination: staged, vault: v, options: final) { try j.report($0) }, v.students)
                    }
                    var rep = d.value.0
                    let named = rep.rootNewName as NSString
                    let suggested = isFolder ? rep.rootNewName + "_anonimo" : named.deletingPathExtension + "_anonimo." + named.pathExtension
                    let compare = Pref.compareFirst ? CompareModel.folder(rep, source: url, copy: staged, students: d.value.1, canCover: final.scanMode == .cover, boxes: boxes, stage: stage) : nil
                    while true {
                        if let compare {
                            switch await compareGate.ask(compare) {
                            case .cancel: return
                            case .redo(let b):
                                boxes = b
                                continue prepare
                            case .save(let b):
                                boxes = b
                                try? await Task.sleep(nanoseconds: 350_000_000)
                            }
                        }
                        guard let out = Panels.save(suggested, nextTo: url, message: tr("Guardar la copia anonimizada"), folder: isFolder) else {
                            if compare != nil { continue }
                            return
                        }
                        guard !Panels.same(out, url) else {
                            error = tr("Elige otro nombre: ese es el archivo original.")
                            return
                        }
                        if isFolder { try Stage.check(source: url, destination: out) }
                        if boxes.values.contains(where: { $0.values.contains { !$0.isEmpty } }) {
                            let manual = boxes, before = rep
                            rep = try await model.draft(on: d.vault) { v -> FolderReport in
                                var r = before
                                try FolderAnonymizer.addBoxes(manual, to: &r, source: url, copy: staged, vault: v, options: final) { try j.report($0) }
                                return r
                            }.value
                        }
                        try model.commit(d.vault)
                        try Stage.deliver(staged, to: out)
                        rep.outputURL = out
                        model.log(HistoryEntry(action: isFolder ? .anonymizeFolder : .anonymizeFile, item: SafeName.of(out.lastPathComponent, vault: d.vault),
                                               codes: rep.codesUsed.sorted(), pending: rep.left))
                        result = rep
                        return
                    }
                }
            } catch is CancellationError {
                error = tr("Se ha cancelado. No se ha guardado ninguna copia.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct AnonymizeView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: AnonymizeModel

    var body: some View {
        Group {
            if m.batchURL != nil {
                BatchAnonymizePane(m: m)
            } else if m.doc != nil, m.sheetURL != nil {
                SheetAnonymizePane(m: m)
            } else {
                VStack(spacing: 0) {
                    if let e = m.error { ErrorBanner(message: e).padding([.horizontal, .top], 24) }
                    DropZone(title: tr("Arrastra aquí un archivo o una carpeta"),
                             subtitle: tr("Excel, CSV, Word, PowerPoint, texto, PDF, imágenes o una carpeta entera. Los nombres se sustituirán por códigos como ALU-001.")) {
                        m.load($0, model: model)
                    }
                    .overlay { if m.working { ProgressView() } }
                }
            }
        }
        .reviewSheet(m.gate)
        .compareSheet(m.compareGate)
    }
}

// MARK: - Perfiles

struct ProfileMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: AnonymizeModel
    @State private var naming = false
    @State private var managing = false
    @State private var name = ""
    @State private var error: String?

    private var current: ColumnProfile? { model.profiles.first { $0.id == m.profileID } }

    var body: some View {
        Menu {
            ForEach(model.profiles) { p in
                Button { m.apply(p) } label: {
                    if p.id == m.profileID { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                }
            }
            if !model.profiles.isEmpty { Divider() }
            Button(tr("Propuesta de la app")) { m.applySuggestion() }
            Divider()
            if let c = current { Button(tr("Actualizar «%@» con lo marcado", c.name)) { save(c.name) } }
            Button(tr("Guardar lo marcado como perfil…")) {
                name = ""
                error = nil
                naming = true
            }
            .disabled(!m.hasNames)
            if !model.profiles.isEmpty { Button(tr("Gestionar perfiles…")) { managing = true } }
        } label: {
            Label(current.map { tr("Perfil: %@", $0.name) } ?? tr("Perfil: ninguno"), systemImage: "list.bullet.rectangle")
        }
        .fixedSize()
        .help(tr("Recuerda qué hacer con las columnas de los archivos que se repiten"))
        .sheet(isPresented: $naming) {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("Guardar perfil")).font(.title3.weight(.semibold))
                Text(tr("La próxima vez que abras un archivo con las mismas columnas, aparecerán ya marcadas.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField(tr("Nombre del perfil, p. ej. Notas de la plataforma"), text: $name).textFieldStyle(.roundedBorder).onSubmit { save(name) }
                if let error { ErrorBanner(message: error) }
                HStack {
                    Button(tr("Cancelar")) { naming = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(tr("Guardar")) { save(name) }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20).frame(width: 440)
        }
        .sheet(isPresented: $managing) { ProfilesSheet().environmentObject(model) }
    }

    private func save(_ n: String) {
        guard !n.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            try m.saveProfile(n, model)
            naming = false
            HUD.show(tr("Perfil guardado"), symbol: "checkmark.circle")
        } catch { self.error = error.localizedDescription }
    }
}

struct ProfilesSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Perfiles")).font(.title3.weight(.semibold))
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.profiles) { p in ProfileRow(profile: p, error: $error) }
                }
            }
            .frame(minHeight: 160)
            if let error { ErrorBanner(message: error) }
            HStack { Spacer(); Button(tr("Cerrar")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 520, height: 380)
    }
}

private struct ProfileRow: View {
    @EnvironmentObject var model: AppModel
    let profile: ColumnProfile
    @Binding var error: String?
    @State private var name = ""

    private func list(_ role: ColumnRole) -> String {
        profile.sheets.flatMap(\.columns).filter { $0.role == role && !$0.header.isEmpty }.map(\.header).joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(tr("Nombre"), text: $name).textFieldStyle(.roundedBorder).onSubmit(rename)
                if name != profile.name { Button(tr("Cambiar nombre"), action: rename) }
                Button(role: .destructive) { try? model.edit { try $0.deleteProfile(profile.id) } } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).accessibilityLabel(tr("Borrar el perfil «%@»", profile.name))
            }
            ForEach(ColumnRole.allCases.filter { $0 != .keep }) { r in
                let l = list(r)
                if !l.isEmpty { Text(r.label + ": " + l).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
        .onAppear { name = profile.name }
    }

    private func rename() {
        do {
            try model.edit { try $0.renameProfile(profile.id, to: name) }
            error = nil
        } catch {
            self.error = error.localizedDescription
            name = profile.name
        }
    }
}

// MARK: - Excel y CSV

struct SheetAnonymizePane: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: AnonymizeModel
    @AppStorage("hidePII") private var hidePII = true
    @AppStorage("keepHidden") private var keepHidden = true
    @AppStorage("detectPeople") private var detectPeople = false

    private var sheet: SheetGrid? { m.doc.map { $0.sheets[min(m.sheetIndex, $0.sheets.count - 1)] } }
    private var plan: SheetPlan { m.plans[m.sheetIndex] ?? SheetPlan() }
    private var columnCount: Int { min(sheet?.colCount ?? 0, 200) }
    private func header(_ c: Int) -> String { sheet?.text(plan.headerRow, c) ?? "" }

    private func sample(_ c: Int) -> String {
        guard let s = sheet, s.rowCount > plan.headerRow + 1 else { return "" }
        for r in (plan.headerRow + 1)..<min(s.rowCount, plan.headerRow + 50) where !s.text(r, c).isEmpty { return s.text(r, c) }
        return ""
    }

    var body: some View {
        VStack(spacing: 0) {
            SourceHeader(icon: "tablecells", title: m.sheetURL?.lastPathComponent ?? "",
                         subtitle: tr("Filas de datos: %d · Columnas: %d", max(0, (sheet?.rowCount ?? 0) - plan.headerRow - 1), sheet?.colCount ?? 0),
                         onChange: { m.load($0, model: model) }, onClose: m.reset)
                .disabled(m.working)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 18) {
                        ProfileMenu(m: m)
                        if let d = m.doc, d.sheets.count > 1 {
                            Picker(tr("Hoja"), selection: $m.sheetIndex) {
                                ForEach(d.sheets.indices, id: \.self) { i in
                                    Text(d.sheets[i].name + ((m.plans[i]?.columns(.name).isEmpty ?? true) ? "" : " ✓")).tag(i)
                                }
                            }
                            .frame(maxWidth: 260)
                        }
                        Stepper(plan.headerRow < 0 ? tr("Sin encabezados") : tr("Fila de encabezados: %d", plan.headerRow + 1), value: Binding(
                            get: { plan.headerRow + 1 },
                            set: { r in
                                guard let s = sheet else { return }
                                let suggested = r == 0 ? [:] : Anonymizer.suggestRoles(headers: (0..<columnCount).map { s.text(r - 1, $0) })
                                // Si la fila no dice nada, se respeta lo que ya estuviera marcado.
                                m.plans[m.sheetIndex] = SheetPlan(headerRow: r - 1, roles: suggested.isEmpty ? plan.roles : suggested)
                            }), in: 0...max(1, min(60, sheet?.rowCount ?? 1)))
                            .fixedSize()
                        Spacer()
                        GroupField(group: $m.group)
                    }
                    columns
                    options
                    if let e = m.error { ErrorBanner(message: e) }
                    HStack {
                        CompareToggle()
                        Spacer()
                        Button { m.runSheet(model) } label: {
                            HStack {
                                if m.working { ProgressView().controlSize(.small) }
                                Label(tr("Anonimizar y guardar…"), systemImage: "eye.slash")
                            }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(!m.hasNames || m.working)
                    }
                    if let r = m.report { SheetReportCard(report: r, saved: m.saved) }
                }
                .padding(20)
            }
            .disabled(m.working)
        }
    }

    private var options: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                OptionToggle(isOn: $m.addBackup, title: tr("Añadir columna de respaldo cifrada"),
                             detail: tr("Guarda cada nombre cifrado con tu contraseña dentro del propio archivo. Si algún día pierdes la bóveda, la app puede recuperar los nombres con ella. La IA no puede leerla."))
                Divider()
                OptionToggle(isOn: $hidePII, title: tr("Ocultar DNI, teléfonos, correos, cuentas y fechas de nacimiento"),
                             detail: keepHidden ? tr("En todas las celdas, aunque la columna no se llame así. Cada dato lleva su número, como [TELÉFONO-1], y al revelar vuelve a ser el de antes.")
                                 : tr("En todas las celdas, aunque la columna no se llame así. No se pueden revelar después."))
                Divider()
                OptionToggle(isOn: $detectPeople, title: tr("Buscar también personas que no están en la bóveda"),
                             detail: tr("Padres, profesores o alumnos de otras clases. Puede equivocarse: siempre te pregunta."))
            }
            .padding(6)
        }
    }

    private var columns: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("¿Qué hago con cada columna?")).font(.headline)
            Text(tr("«Nombre» identifica al alumno (puedes marcar Nombre y Apellidos). «Vaciar» borra datos que la IA no necesita. «Edad» cambia una fecha de nacimiento por los años."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(0..<columnCount, id: \.self) { col in
                    HStack(spacing: 12) {
                        Text(columnLetters(col)).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(header(col).isEmpty ? tr("(sin encabezado)") : header(col)).fontWeight(.medium)
                                .foregroundStyle(header(col).isEmpty ? .secondary : .primary).lineLimit(1)
                            Text(sample(col).isEmpty ? " " : tr("ej.: %@", sample(col))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        Picker(header(col), selection: Binding(
                            get: { plan.roles[col] ?? .keep },
                            set: { role in
                                var p = plan
                                p.roles[col] = role == .keep ? nil : role
                                m.plans[m.sheetIndex] = p
                                m.report = nil
                            }
                        )) {
                            ForEach(ColumnRole.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 320)
                    }
                    .padding(.vertical, 7).padding(.horizontal, 10)
                    .background(color(col))
                    if col < columnCount - 1 { Divider() }
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
            if let s = sheet, let t = plan.suspiciousHeader(in: s) {
                Label(tr("«%@» parece un alumno, no un encabezado. Si la lista no tiene encabezados, baja la fila de encabezados a 0.", t), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            let names = plan.columns(.name)
            if names.count > 1 {
                Label(tr("Las columnas %@ se unirán en un solo nombre. El código irá en la columna %@ y las demás quedarán vacías.",
                         names.map(columnLetters).joined(separator: " + "), columnLetters(names[0])), systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func color(_ col: Int) -> Color {
        switch plan.roles[col] {
        case .name: return Color.accentColor.opacity(0.10)
        case .clear, .age: return Color.orange.opacity(0.10)
        default: return .clear
        }
    }
}

/// Enseñar el original y la copia antes de guardar.
struct CompareToggle: View {
    @AppStorage("compareFirst") private var compareFirst = true
    var body: some View {
        Toggle(isOn: $compareFirst) {
            VStack(alignment: .leading, spacing: 1) {
                Text(tr("Ver original y copia antes de guardar"))
                Text(tr("Se crea una copia. El original no se modifica.")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct SheetReportCard: View {
    let report: AnonymizeReport
    let saved: URL?

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if report.leftovers.isEmpty {
                    Label(tr("Archivo anonimizado y verificado"), systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(.green)
                } else {
                    WarningList(title: tr("No lo compartas todavía: la verificación final ha encontrado nombres en estas partes del archivo."),
                                symbol: "xmark.octagon.fill", color: .red, items: report.leftovers)
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ReportRow(tr("Alumnos en el archivo"), "\(report.studentsInFile)")
                    ReportRow(tr("Nuevos en la bóveda"), "\(report.newStudents)")
                    if report.replaced > 0 { ReportRow(tr("Cambios en otras celdas y partes"), "\(report.replaced)") }
                    if report.personalData > 0 { ReportRow(tr("Datos personales ocultados"), "\(report.personalData)") }
                    if report.clearedCells > 0 { ReportRow(tr("Celdas vaciadas"), "\(report.clearedCells)") }
                    if report.agedCells > 0 { ReportRow(tr("Fechas cambiadas por la edad"), "\(report.agedCells)") }
                    if report.left > 0 { ReportRow(tr("Nombres dudosos que has dejado"), "\(report.left)") }
                    if !report.backupColumns.isEmpty { ReportRow(tr("Columna de respaldo"), report.backupColumns.joined(separator: ", ")) }
                }
                if !report.warnings.isEmpty {
                    Divider()
                    WarningList(title: tr("Revisa esto antes de compartir el archivo:"), items: report.warnings)
                }
                if let saved {
                    HStack {
                        Text(saved.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        PromptButton(backupColumn: !report.backupColumns.isEmpty)
                        Button(tr("Mostrar en Finder")) { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Carpetas y archivos sueltos

struct BatchAnonymizePane: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: AnonymizeModel
    @AppStorage("hidePII") private var hidePII = true
    @AppStorage("keepHidden") private var keepHidden = true
    @AppStorage("detectPeople") private var detectPeople = false
    @AppStorage("scanMode") private var scanMode = ScanMode.cover
    @AppStorage("coverBackup") private var coverBackup = true

    private var isFolder: Bool { m.batchURL?.isFolder ?? false }

    var body: some View {
        VStack(spacing: 0) {
            SourceHeader(icon: isFolder ? "folder.fill" : "doc.text", title: m.batchURL?.lastPathComponent ?? "",
                         subtitle: m.preview.map { p in isFolder ? tr("Archivos: %d · Carpetas: %d", p.entries.filter { !$0.isDirectory }.count, p.entries.filter(\.isDirectory).count) : tr("Archivo") } ?? tr("Analizando…"),
                         onChange: { m.load($0, model: model) }, onClose: m.reset)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            if isFolder {
                                OptionToggle(isOn: $m.options.learnFromSpreadsheets, title: tr("Aprender nombres de las listas de Excel o CSV de la carpeta"),
                                             detail: tr("Si hay una lista con columnas como «Nombre» y «Apellidos», esos alumnos se añaden a la bóveda y la lista se anonimiza."))
                                Divider()
                                OptionToggle(isOn: $m.options.subfoldersAreStudents, title: tr("Cada subcarpeta es un alumno"),
                                             detail: tr("Para carpetas organizadas así: «María López García», «Juan Pérez»… El nombre de cada subcarpeta de primer nivel se añade a la bóveda."))
                                Divider()
                                OptionToggle(isOn: $m.options.processContents, title: tr("Revisar también el contenido de los archivos"),
                                             detail: tr("Cambia los nombres dentro de Excel, CSV, Word, PowerPoint y archivos de texto."))
                                Divider()
                            }
                            OptionToggle(isOn: $hidePII, title: tr("Ocultar DNI, teléfonos, correos, cuentas y fechas de nacimiento"),
                                         detail: keepHidden ? tr("En cualquier parte del archivo. Cada dato lleva su número, como [TELÉFONO-1], y al revelar vuelve a ser el de antes.")
                                             : tr("En cualquier parte del archivo. En los PDF y las imágenes se pueden revelar después; en lo demás, no."))
                            Divider()
                            OptionToggle(isOn: $detectPeople, title: tr("Buscar también personas que no están en la bóveda"),
                                         detail: tr("Padres, profesores o alumnos de otras clases. Puede equivocarse: siempre te pregunta."))
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Picker(tr("PDF e imágenes en los que se vean nombres"), selection: $scanMode) {
                                    Text(tr("Tapar los nombres")).tag(ScanMode.cover)
                                    Text(tr("No copiarlos")).tag(ScanMode.skip)
                                    Text(tr("Copiarlos tal cual")).tag(ScanMode.copy)
                                }
                                .pickerStyle(.segmented)
                                Text(scanDetail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            if scanMode == .cover {
                                Divider()
                                OptionToggle(isOn: $coverBackup, title: tr("Guardar cifrado lo que se tapa, para poder revelarlo"),
                                             detail: tr("Va dentro del propio PDF o imagen, cifrado con tu contraseña, como la columna de respaldo de Excel. La IA no puede leerlo. Al revelar, cada nombre vuelve a verse tal como estaba."))
                            }
                        }
                        .padding(6)
                    }
                    .disabled(m.working)
                    .onChange(of: m.options.learnFromSpreadsheets) { _ in m.analyze(model) }
                    .onChange(of: m.options.subfoldersAreStudents) { _ in m.analyze(model) }
                    .onChange(of: m.options.processContents) { _ in m.analyze(model) }
                    .onChange(of: hidePII) { _ in m.analyze(model) }
                    .onChange(of: detectPeople) { _ in m.analyze(model) }
                    .onChange(of: scanMode) { _ in m.analyze(model) }

                    if m.working { BusyRow(job: m.job) }
                    if let p = m.preview { FolderPreview(report: p, revealing: false, subfolders: m.options.subfoldersAreStudents) }
                    if let e = m.error { ErrorBanner(message: e) }

                    HStack {
                        CompareToggle().disabled(m.working)
                        Spacer()
                        GroupField(group: $m.group)
                        Button { m.runBatch(model) } label: { Label(tr("Crear copia anonimizada…"), systemImage: "eye.slash") }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .disabled(m.working || m.preview == nil || (!isFolder && onlyFlagged))
                    }
                    if let r = m.result { FolderResultCard(report: r, revealing: false) }
                }
                .padding(20)
            }
        }
    }

    private var scanDetail: String {
        switch scanMode {
        case .cover: return tr("Cada página se convierte en una imagen con los nombres cubiertos por su código, y lleva debajo el texto para que la IA pueda leerlo. Conserva sus enlaces, formularios y marcadores, con los nombres cambiados. De las fotos se quitan la ubicación y los demás datos ocultos.")
        case .skip: return tr("Esos archivos se quedan fuera de la copia. De las demás fotos se quitan la ubicación y los demás datos ocultos.")
        case .copy: return tr("Los nombres seguirán a la vista. De las fotos se quitan la ubicación y los demás datos ocultos.")
        }
    }

    /// Un PDF o imagen suelto con nombres: no hay copia que hacer.
    private var onlyFlagged: Bool {
        guard let e = m.preview?.entries.first else { return false }
        if case .flagged(_, let copied) = e.content { return !copied }
        if case .failed = e.content { return true }
        return false
    }
}

struct FolderPreview: View {
    let report: FolderReport
    let revealing: Bool
    let subfolders: Bool

    private var renamed: [FolderEntry] { report.entries.filter(\.renamed) }
    private var reviewed: Int {
        report.entries.filter { e in
            switch e.content {
            case .reviewed, .willReview, .covered: return true
            default: return false
            }
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Vista previa")).font(.headline)
            HStack(spacing: 8) {
                StatChip(value: report.renamedCount, label: tr("cambian de nombre"), symbol: "character.cursor.ibeam")
                StatChip(value: reviewed, label: tr("se revisan por dentro"), symbol: "doc.text.magnifyingglass")
                if !report.findings.isEmpty { StatChip(value: report.findings.count, label: tr("nombres dudosos"), symbol: "questionmark.circle") }
                if report.personalData > 0 { StatChip(value: report.personalData, label: tr("datos personales"), symbol: "person.text.rectangle") }
            }
            if !report.learnedNames.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(report.learnedNames.count == 1 ? tr("Se añadirá a la bóveda 1 alumno nuevo:") : tr("Se añadirán a la bóveda %d alumnos nuevos:", report.learnedNames.count),
                          systemImage: "person.badge.plus").font(.subheadline.weight(.semibold))
                    Text(report.learnedNames.joined(separator: " · ")).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if subfolders {
                        Text(tr("Comprueba que todos son alumnos: cualquier subcarpeta de primer nivel (por ejemplo «Material común») se trataría como un nombre."))
                            .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.07)))
            }
            let rows = (report.rootOriginalName == report.rootNewName ? [] : [(true, report.rootOriginalName, report.rootNewName)])
                + renamed.prefix(300).map { ($0.isDirectory, $0.originalPath, $0.newPath) }
            if rows.isEmpty {
                Label(revealing ? tr("No se ha encontrado ningún código conocido en los nombres.") : tr("Ningún nombre de archivo o carpeta contiene alumnos de la bóveda."),
                      systemImage: "info.circle").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        RenameRow(isDirectory: r.0, from: r.1, to: r.2)
                        if i < rows.count - 1 { Divider() }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
                if renamed.count > 300 { Text(tr("… y %d más.", renamed.count - 300)).font(.callout).foregroundStyle(.secondary) }
            }
            if !revealing { FolderNotes(report: report) }
        }
    }
}

/// Archivos que la persona tiene que mirar.
struct FolderNotes: View {
    let report: FolderReport

    private var flagged: (kept: [String], dropped: [String]) {
        var k: [String] = [], d: [String] = []
        for e in report.flagged {
            if case .flagged(let places, let copied) = e.content {
                let line = e.newPath + " — " + places.prefix(3).joined(separator: "; ") + (places.count > 3 ? "…" : "")
                if copied { k.append(line) } else { d.append(line) }
            }
        }
        return (k, d)
    }

    private func covered(_ e: FolderEntry) -> String {
        guard case .covered(let places, _) = e.content, !places.isEmpty else { return e.newPath }
        return e.newPath + " — " + places.prefix(3).joined(separator: "; ") + (places.count > 3 ? "…" : "")
    }

    private func reason(_ e: FolderEntry) -> String {
        switch e.content {
        case .notReviewed(let why): return e.newPath + (why.isEmpty ? "" : " — " + why)
        case .failed(let why): return e.originalPath + " — " + why
        default: return e.newPath
        }
    }

    var body: some View {
        let f = flagged
        VStack(alignment: .leading, spacing: 10) {
            if !report.covered.isEmpty {
                WarningList(title: report.outputURL == nil ? tr("PDF e imágenes en los que se taparán nombres:") : tr("PDF e imágenes con nombres tapados. Échales un vistazo: la letra manuscrita puede escaparse."), symbol: "eye.slash.fill", color: .accentColor, items: report.covered.map(covered))
            }
            if !f.dropped.isEmpty {
                WarningList(title: tr("Se ven nombres o datos personales en estos PDF o imágenes: no se copian."), symbol: "eye.trianglebadge.exclamationmark", items: f.dropped)
            }
            if !f.kept.isEmpty {
                WarningList(title: tr("Se ven nombres o datos personales en estos PDF o imágenes, y se copian porque así lo has elegido."), color: .red, items: f.kept)
            }
            if !report.notReviewed.isEmpty {
                WarningList(title: tr("Se copian sin poder revisarlos. Ábrelos y comprueba que no llevan nombres:"), items: report.notReviewed.map(reason))
            }
            if !report.scannedClean.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(report.scannedClean.prefix(200)) { Text("• " + $0.newPath).font(.callout) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Text(tr("PDF o imágenes sin nombres detectados: %d. La letra manuscrita o borrosa puede escaparse: échales un vistazo.", report.scannedClean.count))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !report.withWarnings.isEmpty {
                WarningList(title: tr("Detalles que conviene mirar:"), items: report.withWarnings.flatMap { e in e.warnings.map { e.newPath + " — " + $0 } })
            }
            if !report.failures.isEmpty {
                WarningList(title: tr("No se copian porque no se han podido revisar (podrían llevar nombres):"), symbol: "xmark.octagon.fill", color: .red, items: report.failures.map(reason))
            }
        }
    }
}

struct StatChip: View {
    let value: Int
    let label: String
    let symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("\(value)").fontWeight(.semibold)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.callout).padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.secondary.opacity(0.1)))
    }
}

struct RenameRow: View {
    let isDirectory: Bool
    let from: String
    let to: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isDirectory ? "folder" : "doc").foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
            Text(from).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            Text(to).fontWeight(.medium).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout).padding(.vertical, 6).padding(.horizontal, 10)
    }
}

struct FolderResultCard: View {
    let report: FolderReport
    let revealing: Bool

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label(revealing ? tr("Copia con nombres creada") : tr("Copia anonimizada y verificada"), systemImage: "checkmark.seal.fill")
                    .font(.headline).foregroundStyle(.green)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ReportRow(tr("Nombres de archivo o carpeta cambiados"), "\(report.renamedCount)")
                    ReportRow(tr("Cambios dentro de los archivos"), "\(report.contentReplacements)")
                    if report.personalData > 0 { ReportRow(tr("Datos personales ocultados"), "\(report.personalData)") }
                    if !report.learnedNames.isEmpty { ReportRow(tr("Nuevos en la bóveda"), "\(report.learnedNames.count)") }
                    if report.left > 0 { ReportRow(tr("Nombres dudosos que has dejado"), "\(report.left)") }
                    if report.restoredFromBackup > 0 { ReportRow(tr("Recuperados del respaldo cifrado"), "\(report.restoredFromBackup)") }
                    if report.restoredScans > 0 { ReportRow(tr("PDF e imágenes que vuelven a verse tal cual"), "\(report.restoredScans)") }
                    if report.skippedLinks > 0 { ReportRow(tr("Accesos directos omitidos"), "\(report.skippedLinks)") }
                    if report.skippedHidden > 0 { ReportRow(tr("Archivos ocultos omitidos"), "\(report.skippedHidden)") }
                }
                if !revealing {
                    FolderNotes(report: report)
                } else {
                    if !report.failures.isEmpty {
                        WarningList(title: tr("Se copiaron sin cambios porque no se pudieron procesar:"), items: report.failures.map(\.originalPath))
                    }
                    RevealNotes(unknown: report.unknownCodes, foreign: report.foreign)
                }
                if let out = report.outputURL {
                    HStack {
                        Text(out.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if !revealing { PromptButton() }
                        Button(tr("Mostrar en Finder")) { NSWorkspace.shared.activateFileViewerSelecting([out]) }
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
