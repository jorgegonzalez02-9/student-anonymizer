import AnonCore
import AppKit
import SwiftUI

@MainActor
final class RevealModel: ObservableObject {
    @Published var url: URL?
    @Published var removeBackup = true
    @Published var otherPassword = ""
    @Published var needsPassword = false
    @Published var preview: FolderReport?
    @Published var report: RevealReport?
    @Published var result: FolderReport?
    @Published var saved: URL?
    @Published var error: String?
    @Published var working = false

    var isSheet: Bool { url.map { !$0.isFolder && FileKind($0) == .spreadsheet } ?? false }

    func reset() {
        url = nil
        otherPassword = ""
        needsPassword = false
        clear()
    }

    private func clear() {
        preview = nil
        report = nil
        result = nil
        saved = nil
        error = nil
    }

    func load(_ u: URL, model: AppModel) {
        guard !working else { return }
        reset()
        let ext = u.pathExtension.lowercased()
        guard u.isFolder || [.spreadsheet, .officeText, .plainText, .scannable].contains(FileKind(u)) else {
            error = tr("La app no puede revelar archivos .%@. Usa Excel, CSV, Word, PowerPoint, texto, PDF o imágenes.", ext)
            return
        }
        url = u
        if !isSheet { analyze(model) }
    }

    func analyze(_ model: AppModel) {
        guard let u = url else { return }
        let pw = otherPassword
        working = true
        clear()
        Task {
            defer { working = false }
            do {
                let p = try await model.analyze { try FolderRevealer.preview(source: u, vault: $0, otherPassword: pw.isEmpty ? nil : pw) }
                needsPassword = p.unreadableBackup
                preview = p
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func run(_ model: AppModel) {
        guard let u = url else { return }
        let pw = otherPassword.isEmpty ? nil : otherPassword
        let opts = RevealOptions(removeBackupColumn: removeBackup, otherPassword: pw)
        let sheet = isSheet
        working = true
        clear()
        Task {
            defer { working = false }
            do {
                if sheet {
                    // Antes de guardar, se comprueba que el respaldo se puede leer.
                    let pre = try await model.analyze { v in try Revealer.reveal(try DocumentLoader.load(u), vault: v, options: opts) }
                    if pre.unreadableBackup {
                        needsPassword = true
                        return
                    }
                    needsPassword = false
                    guard let out = Panels.save(outName(u, ""), nextTo: u, message: tr("Guardar la copia con los nombres reales")) else { return }
                    guard !Panels.same(out, u) else {
                        error = tr("Elige otro nombre: ese es el archivo original.")
                        return
                    }
                    let r = try await model.perform({ v -> (RevealReport, String) in
                        let doc = try DocumentLoader.load(u)
                        let r = try Revealer.reveal(doc, vault: v, options: opts)
                        try doc.write(to: out)
                        return (r, SafeName.of(u.lastPathComponent, vault: v))
                    }, log: { HistoryEntry(action: .revealFile, item: $0.1, codes: $0.0.codes.sorted()) })
                    report = r.0
                    saved = out
                } else {
                    let p = try await model.analyze { try FolderRevealer.preview(source: u, vault: $0, otherPassword: pw) }
                    preview = p
                    needsPassword = p.unreadableBackup
                    if p.unreadableBackup { return }
                    let folder = u.isFolder
                    guard let out = Panels.save(outName(u, p.rootNewName), nextTo: u, message: tr("Guardar la copia con los nombres reales"), folder: folder) else { return }
                    if !folder, !Panels.same(out, u), FileManager.default.fileExists(atPath: out.path) {
                        try FileManager.default.trashItem(at: out, resultingItemURL: nil)
                    }
                    let r = try await model.perform({ v -> (FolderReport, String) in
                        let r = try FolderRevealer.run(source: u, destination: out, vault: v, otherPassword: pw)
                        return (r, SafeName.of(u.lastPathComponent, vault: v))
                    }, log: { HistoryEntry(action: folder ? .revealFolder : .revealFile, item: $0.1, codes: $0.0.codesUsed.sorted()) })
                    result = r.0
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func outName(_ u: URL, _ name: String) -> String {
        let full = name.isEmpty ? u.lastPathComponent : name
        let ext = u.isFolder ? "" : u.pathExtension
        var base = ext.isEmpty ? full : (full as NSString).deletingPathExtension
        if base.hasSuffix("_anonimo") { base = String(base.dropLast("_anonimo".count)) }
        return base + "_revelado" + (ext.isEmpty ? "" : "." + ext)
    }
}

struct RevealView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: RevealModel

    var body: some View {
        if let u = m.url {
            VStack(spacing: 0) {
                SourceHeader(icon: u.isFolder ? "folder.fill" : m.isSheet ? "tablecells" : FileKind(u) == .scannable ? "doc.richtext" : "doc.text", title: u.lastPathComponent,
                             subtitle: u.isFolder ? tr("Carpeta") : tr("Archivo"), onChange: { m.load($0, model: model) }, onClose: m.reset)
                    .disabled(m.working)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(tr("La app buscará los códigos (ALU-001, ALU-002…) en nombres de archivos, hojas, celdas, textos, PDF e imágenes, aunque la IA los haya escrito con otro guion, y los cambiará por el nombre real. Lo que se tapó en un PDF o una imagen vuelve a verse tal cual si viaja cifrado dentro."))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if m.isSheet {
                            GroupBox {
                                OptionToggle(isOn: $m.removeBackup, title: tr("Quitar la columna de respaldo cifrada"),
                                             detail: tr("Ya no hace falta en la versión con nombres. Antes de quitarla se usa para recuperar los alumnos que falten en la bóveda."))
                                    .padding(6)
                            }
                        }
                        if m.needsPassword { password }
                        if m.working { ProgressView(tr("Analizando…")).frame(maxWidth: .infinity) }
                        if let p = m.preview, m.result == nil { FolderPreview(report: p, revealing: true, subfolders: false) }
                        if let e = m.error { ErrorBanner(message: e) }
                        HStack {
                            Spacer()
                            Button { m.run(model) } label: { Label(tr("Revelar nombres y guardar…"), systemImage: "eye") }
                                .buttonStyle(.borderedProminent).controlSize(.large).disabled(m.working)
                        }
                        if let r = m.report { sheetResult(r) }
                        if let r = m.result { FolderResultCard(report: r, revealing: true) }
                    }
                    .padding(20)
                }
            }
        } else {
            VStack(spacing: 0) {
                if let e = m.error { ErrorBanner(message: e).padding([.horizontal, .top], 24) }
                DropZone(title: tr("Arrastra aquí lo que te devolvió la IA"),
                         subtitle: tr("Excel, CSV, Word, PowerPoint, texto, PDF, imágenes o una carpeta con códigos como ALU-001. Se guardará una copia con los nombres reales.")) { m.load($0, model: model) }
            }
        }
    }

    private var password: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(tr("Este material se anonimizó con otra bóveda o con una contraseña anterior."), systemImage: "key.fill")
                .foregroundStyle(.orange).font(.subheadline.weight(.semibold))
            Text(tr("Para no poner nombres equivocados, escribe la contraseña que usabas entonces."))
                .font(.callout).foregroundStyle(.secondary)
            SecureField(tr("Contraseña anterior"), text: $m.otherPassword).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                .onSubmit { m.run(model) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
    }

    private func sheetResult(_ r: RevealReport) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if r.replacements == 0 {
                    Label(tr("No se encontró ningún código conocido en el archivo."), systemImage: "questionmark.circle.fill").font(.headline).foregroundStyle(.orange)
                } else {
                    Label(tr("Nombres revelados"), systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(.green)
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ReportRow(tr("Códigos sustituidos"), "\(r.replacements)")
                    ReportRow(tr("Alumnos distintos"), "\(r.codes.count)")
                    if r.restoredFromBackup > 0 { ReportRow(tr("Recuperados del respaldo cifrado"), "\(r.restoredFromBackup)") }
                }
                RevealNotes(unknown: r.unknownCodes, foreign: r.foreign)
                if let s = m.saved {
                    HStack {
                        Text(s.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(tr("Abrir")) { NSWorkspace.shared.open(s) }
                        Button(tr("Mostrar en Finder")) { NSWorkspace.shared.activateFileViewerSelecting([s]) }
                    }
                }
            }
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct RevealNotes: View {
    let unknown: [String]
    let foreign: Bool

    var body: some View {
        if foreign {
            Label(tr("Este material se anonimizó con otra bóveda: los nombres se han tomado de su propio respaldo cifrado."), systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if !unknown.isEmpty {
            Divider()
            WarningList(title: tr("Códigos que no están en tu bóveda (se han dejado igual). Puede que la IA se haya inventado alguno:"), items: [unknown.joined(separator: ", ")])
        }
    }
}
