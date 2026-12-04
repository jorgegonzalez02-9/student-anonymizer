import AnonCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension URL {
    var isFolder: Bool {
        let v = try? resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }
}

enum Panels {
    /// Elige un archivo o una carpeta.
    @MainActor
    static func open() -> URL? {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.message = tr("Elige un archivo o una carpeta")
        p.prompt = tr("Elegir")
        return p.runModal() == .OK ? p.url : nil
    }

    @MainActor
    static func chooseFolder(_ message: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.message = message
        p.prompt = tr("Elegir")
        return p.runModal() == .OK ? p.url : nil
    }

    @MainActor
    static func chooseFile(_ message: String, types: [UTType]) -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = types
        p.message = message
        return p.runModal() == .OK ? p.url : nil
    }

    #if DEBUG
    /// En las comprobaciones automáticas, contesta por el panel de guardar.
    @MainActor static var testSave: ((String) -> URL?)?
    #endif

    @MainActor
    static func save(_ name: String, nextTo source: URL?, message: String, folder: Bool = false) -> URL? {
        #if DEBUG
        if let t = testSave { return t(name) }
        #endif
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        p.directoryURL = source?.deletingLastPathComponent()
        p.message = message
        p.canCreateDirectories = true
        if folder {
            p.prompt = tr("Crear")
        } else if let t = UTType(filenameExtension: (name as NSString).pathExtension) {
            p.allowedContentTypes = [t]
        }
        return p.runModal() == .OK ? p.url : nil
    }

    static func same(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath() == b.standardizedFileURL.resolvingSymlinksInPath()
    }
}

/// Zona para arrastrar un archivo o elegirlo con un botón.
struct DropZone: View {
    let title: String
    let subtitle: String
    let onFile: (URL) -> Void
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            Text(subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
            Button(tr("Elegir…")) { if let u = Panels.open() { onFile(u) } }.controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.4))
                .background(RoundedRectangle(cornerRadius: 16).fill(targeted ? Color.accentColor.opacity(0.06) : .clear))
        )
        .padding(24)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            onFile(u)
            return true
        } isTargeted: { targeted = $0 }
    }
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.08)))
    }
}

struct OptionToggle: View {
    @Binding var isOn: Bool
    let title: String
    let detail: String

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SourceHeader: View {
    let icon: String
    let title: String
    let subtitle: String
    let onChange: (URL) -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button(tr("Cambiar…")) { if let u = Panels.open() { onChange(u) } }
            Button(tr("Cerrar"), action: onClose)
        }
        .padding(16)
    }
}

/// Clase o curso: se puede elegir una existente o escribir otra.
struct GroupField: View {
    @EnvironmentObject var model: AppModel
    @Binding var group: String

    var body: some View {
        HStack {
            TextField(tr("Clase (opcional), p. ej. 3ºB 2026-27"), text: $group)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
            if !model.groups.isEmpty {
                Menu(tr("Elegir")) {
                    ForEach(model.groups, id: \.self) { g in Button(g) { group = g } }
                }
                .fixedSize()
            }
        }
    }
}

struct ReportRow: View {
    let key: String
    let value: String
    init(_ k: String, _ v: String) { key = k; value = v }
    var body: some View {
        GridRow {
            Text(key).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium).textSelection(.enabled)
        }
    }
}

struct WarningList: View {
    let title: String
    var symbol = "exclamationmark.triangle.fill"
    var color = Color.orange
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol)
                .foregroundStyle(color).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(items.prefix(100).enumerated()), id: \.offset) { _, w in
                Text("• " + w).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if items.count > 100 { Text(tr("… y %d más.", items.count - 100)).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct BusyRow: View {
    @ObservedObject var job: Job
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(job.current.isEmpty ? tr("Analizando…") : job.current).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer()
            Button(tr("Cancelar")) { job.cancel() }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }
}

struct PromptButton: View {
    @EnvironmentObject var model: AppModel
    var backupColumn = false
    var body: some View {
        Button { model.copyPrompt(backupColumn: backupColumn) } label: { Label(tr("Copiar instrucciones para la IA"), systemImage: "text.quote") }
    }
}

// MARK: - Revisión de hallazgos

/// Decisiones sobre los hallazgos, agrupados por palabra.
@MainActor
final class Review: ObservableObject {
    struct Group: Identifiable {
        let id: String
        let findings: [Finding]
        var word: String { findings[0].word }
        var kind: Finding.Kind { findings[0].kind }
        var candidates: [String] {
            var seen = Set<String>()
            return findings.flatMap(\.candidates).filter { seen.insert($0).inserted }
        }
    }

    let groups: [Group]
    /// Alumnos tal como quedarán, incluidos los que se aprenden del propio archivo.
    let students: [Student]
    @Published var decisions: [String: Decision] = [:]

    init(_ findings: [Finding], students: [Student], previous: [String: Decision] = [:]) {
        self.students = students
        var order: [String] = []
        var map: [String: [Finding]] = [:]
        var d: [String: Decision] = [:]
        for f in findings {
            if map[f.groupKey] == nil { order.append(f.groupKey) }
            map[f.groupKey, default: []].append(f)
            d[f.id] = previous[f.id] ?? ReviewDefaults.decision(for: f)
        }
        groups = order.map { Group(id: $0, findings: map[$0]!) }
            .sorted { ($0.kind == .loose ? 0 : 1, -$0.findings.count) < ($1.kind == .loose ? 0 : 1, -$1.findings.count) }
        decisions = d
    }

    func decision(_ g: Group) -> Decision? {
        let all = Set(g.findings.compactMap { decisions[$0.id] })
        return all.count == 1 ? all.first : nil
    }

    func set(_ d: Decision, _ findings: [Finding]) {
        for f in findings { decisions[f.id] = d }
    }

    func setAll(_ d: Decision) { groups.forEach { set(d, $0.findings) } }
}

struct DecisionMenu: View {
    @EnvironmentObject var model: AppModel
    let students: [Student]
    let current: Decision?
    let candidates: [String]
    let word: String
    let allowAdd: Bool
    /// Ofrece llevar la palabra a las listas propias.
    var allowLists = false
    let choose: (Decision) -> Void

    private func label(_ code: String) -> String {
        students.first { $0.code == code }.map { "\(code) — \($0.name)" } ?? code
    }

    private var title: String {
        switch current {
        case .code(let c): return tr("Sustituir por %@", c)
        case .mask: return tr("Tapar con %@", Redactor.mask)
        case .ignore: return tr("Dejar como está")
        case .none: return tr("Varias decisiones")
        }
    }

    var body: some View {
        Menu {
            ForEach(candidates.prefix(40), id: \.self) { c in Button(label(c)) { choose(.code(c)) } }
            if !candidates.isEmpty { Divider() }
            Button(tr("Tapar con %@", Redactor.mask)) { choose(.mask) }
            Button(tr("Dejar como está")) { choose(.ignore) }
            let others = students.filter { !candidates.contains($0.code) }
            if !others.isEmpty {
                Menu(tr("Es otro alumno")) {
                    ForEach(others.prefix(300)) { s in Button("\(s.code) — \(s.name)") { choose(.code(s.code)) } }
                }
            }
            if allowAdd, model.busy == 0 {
                Divider()
                Button(tr("Añadir «%@» a la bóveda", word)) {
                    var code: String?
                    try? model.edit { code = try $0.addStudent(word).code }
                    if let code { choose(.code(code)) }
                }
            }
            if allowLists, model.busy == 0 {
                Divider()
                Button(tr("No volver a preguntar por «%@»", word)) { list(.keep, .ignore) }
                Button(tr("Tapar siempre «%@»", word)) { list(.hide, .mask) }
            }
        } label: {
            Text(title)
        }
        .fixedSize()
    }

    private func list(_ kind: CustomTerm.Kind, _ d: Decision) {
        do {
            try model.edit { try $0.addTerm(kind, word) }
            choose(d)
        } catch {
            HUD.show(error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }
}

struct ReviewList: View {
    @ObservedObject var review: Review
    /// Solo con texto suelto: al revisar archivos, añadir alumnos cambiaría los códigos ya propuestos.
    var allowAdd = false
    @State private var open: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            ForEach(review.groups) { g in
                row(g)
                if g.id != review.groups.last?.id { Divider() }
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
    }

    @ViewBuilder
    private func row(_ g: Review.Group) -> some View {
        let isOpen = open.contains(g.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: g.kind == .loose ? "person.crop.circle.badge.questionmark" : "person.crop.circle")
                    .foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.word).fontWeight(.semibold)
                    Text(subtitle(g)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                DecisionMenu(students: review.students, current: review.decision(g), candidates: g.candidates, word: g.word,
                             allowAdd: allowAdd && g.kind == .person, allowLists: true) {
                    review.set($0, g.findings)
                }
            }
            ForEach(isOpen ? Array(g.findings.prefix(200)) : Array(g.findings.prefix(2))) { f in
                HStack(alignment: .firstTextBaseline) {
                    (Text((f.before.isEmpty ? "" : "…") + f.before).foregroundColor(.secondary) + Text(f.word).bold()
                        + Text(f.after + (f.after.isEmpty ? "" : "…")).foregroundColor(.secondary))
                        .font(.callout).lineLimit(2).textSelection(.enabled)
                    Spacer(minLength: 10)
                    Text([f.source, f.place].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .trailing)
                    if isOpen && g.findings.count > 1 {
                        DecisionMenu(students: review.students, current: review.decisions[f.id], candidates: f.candidates, word: f.word, allowAdd: false) { review.set($0, [f]) }
                            .controlSize(.small)
                    }
                }
                .padding(.leading, 28)
            }
            if g.findings.count > 1 {
                Button(isOpen ? tr("Ver menos") : tr("Ver los %d y decidir uno a uno", g.findings.count)) {
                    if isOpen { open.remove(g.id) } else { open.insert(g.id) }
                }
                .buttonStyle(.link).font(.callout).padding(.leading, 28)
            }
        }
        .padding(10)
    }

    private func subtitle(_ g: Review.Group) -> String {
        let times = g.findings.count == 1 ? tr("1 vez") : tr("%d veces", g.findings.count)
        if g.kind == .person { return tr("persona que no está en la bóveda") + " · " + times }
        if g.findings.allSatisfy(\.approximate) { return tr("se parece al nombre de un alumno (leído de una imagen)") + " · " + times }
        return (g.candidates.count == 1 ? tr("puede ser 1 alumno") : tr("puede ser %d alumnos", g.candidates.count)) + " · " + times
    }
}

struct ReviewSheet: View {
    @ObservedObject var review: Review
    @AppStorage("keepHidden") private var keepHidden = true
    let onAccept: ([String: Decision]) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Revisa los nombres dudosos")).font(.title2.weight(.semibold))
            Text(keepHidden ? tr("La app no puede estar segura de estos casos. Elige qué hacer con cada uno. Lo que tapes lleva su número, como [NOMBRE-1], y se puede revelar después.")
                 : tr("La app no puede estar segura de estos casos. Elige qué hacer con cada uno. En Excel, Word y texto, lo que tapes con %@ no se podrá revelar después; en los PDF y las imágenes, sí.", Redactor.mask))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(tr("Para todos:")).foregroundStyle(.secondary)
                Button(tr("Tapar")) { review.setAll(.mask) }
                Button(tr("Dejar como están")) { review.setAll(.ignore) }
                Button(tr("Propuesta de la app")) { review.groups.flatMap(\.findings).forEach { review.decisions[$0.id] = ReviewDefaults.decision(for: $0) } }
                Spacer()
            }
            ScrollView { ReviewList(review: review) }
            HStack {
                Button(tr("Cancelar"), action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Aplicar y guardar…")) { onAccept(review.decisions) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 820, minHeight: 460, idealHeight: 600)
    }
}

/// Espera la decisión de la persona antes de seguir.
@MainActor
final class ReviewGate: ObservableObject {
    @Published var review: Review?
    private var cont: CheckedContinuation<[String: Decision]?, Never>?

    func ask(_ findings: [Finding], students: [Student]) async -> [String: Decision]? {
        if findings.isEmpty { return [:] }
        answer(nil)
        return await withCheckedContinuation { c in
            cont = c
            review = Review(findings, students: students)
        }
    }

    func answer(_ d: [String: Decision]?) {
        review = nil
        cont?.resume(returning: d)
        cont = nil
    }
}

extension View {
    func reviewSheet(_ gate: ReviewGate) -> some View { modifier(ReviewSheetModifier(gate: gate)) }
}

private struct ReviewSheetModifier: ViewModifier {
    @ObservedObject var gate: ReviewGate
    @EnvironmentObject var model: AppModel

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { gate.review != nil }, set: { if !$0, gate.review != nil { gate.answer(nil) } })) {
            if let r = gate.review {
                ReviewSheet(review: r, onAccept: { gate.answer($0) }, onCancel: { gate.answer(nil) }).environmentObject(model)
            }
        }
    }
}
