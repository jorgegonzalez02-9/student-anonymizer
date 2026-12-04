import AnonCore
import AppKit
import SwiftUI

struct StudentsView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var group = ""
    @State private var selection = Set<Student.ID>()
    @State private var order = [KeyPathComparator(\Student.code)]
    @State private var editing: Student?
    @State private var adding = false
    @State private var duplicates = false
    @State private var assigning = false
    @State private var newGroup = ""
    @State private var deletion: Deletion?
    @State private var error: String?

    private var visible: [Student] {
        model.students.filter { s in
            (group.isEmpty || (group == "\u{0}" ? s.groups.isEmpty : s.groups.contains(group)))
                && (search.isEmpty || ([s.name, s.code] + s.aliases).contains { $0.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil })
        }.sorted(using: order)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Tu bóveda")).font(.headline)
                    Text(tr("Alumnos: %d · cifrada con AES-256 · solo en este Mac", model.students.count)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Picker(tr("Clase"), selection: $group) {
                    Text(tr("Todas las clases")).tag("")
                    ForEach(model.groups, id: \.self) { Text($0).tag($0) }
                    Text(tr("Sin clase")).tag("\u{0}")
                }
                .frame(maxWidth: 230)
                TextField(tr("Buscar"), text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
            }

            Table(visible, selection: $selection, sortOrder: $order) {
                TableColumn(tr("Código"), value: \.code) { Text($0.code).font(.system(.body, design: .monospaced)) }.width(min: 80, ideal: 95, max: 140)
                TableColumn(tr("Nombre"), value: \.name) { s in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(s.name)
                        if !s.aliases.isEmpty || !s.aliasCodes.isEmpty {
                            Text((s.aliases + s.aliasCodes).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                TableColumn(tr("Clases"), value: \.groupsText).width(min: 90, ideal: 150)
                TableColumn(tr("Añadido"), value: \.added) { Text($0.added, format: .dateTime.day().month().year()) }.width(min: 90, ideal: 110, max: 140)
            }
            .contextMenu(forSelectionType: Student.ID.self) { ids in
                if ids.count == 1, let s = model.vault?.student(forCode: ids.first!) { Button(tr("Editar…")) { editing = s } }
                if !ids.isEmpty {
                    Button(tr("Asignar a una clase…")) { selection = ids; assigning = true }
                    if ids.count == 2 { Button(tr("Son el mismo alumno: unir")) { merge(ids) } }
                    Divider()
                    Button(tr("Borrar…"), role: .destructive) { deletion = .students(ids) }
                }
            } primaryAction: { ids in
                if ids.count == 1 { editing = model.vault?.student(forCode: ids.first!) }
            }
            .overlay {
                if model.students.isEmpty {
                    Text(tr("Todavía no hay alumnos. Anonimiza tu primera lista y aparecerán aquí.")).foregroundStyle(.secondary)
                }
            }
            if let error { ErrorBanner(message: error) }

            HStack {
                Button { adding = true } label: { Label(tr("Añadir"), systemImage: "plus") }
                Button(tr("Editar…")) { editing = selection.first.flatMap { model.vault?.student(forCode: $0) } }.disabled(selection.count != 1)
                Button(tr("Asignar a una clase…")) { assigning = true }.disabled(selection.isEmpty)
                Button(tr("Borrar…"), role: .destructive) { deletion = .students(selection) }.disabled(selection.isEmpty)
                Spacer()
                Button(tr("Buscar duplicados…")) { duplicates = true }.disabled(model.students.count < 2)
                if !group.isEmpty, group != "\u{0}" {
                    Button(tr("Borrar la clase…"), role: .destructive) { deletion = .group(group) }
                }
            }
            .disabled(model.busy > 0)
        }
        .padding(20)
        .sheet(item: $editing) { s in StudentEditor(student: s).environmentObject(model) }
        .sheet(isPresented: $adding) { StudentEditor(student: nil, group: group == "\u{0}" ? "" : group).environmentObject(model) }
        .sheet(isPresented: $duplicates) { DuplicatesSheet().environmentObject(model) }
        .sheet(item: $deletion) { d in DeleteSheet(deletion: d) { selection = []; if case .group = d { group = "" } }.environmentObject(model) }
        .sheet(isPresented: $assigning) {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("Asignar a una clase")).font(.title3.weight(.semibold))
                GroupField(group: $newGroup)
                HStack {
                    Button(tr("Cancelar")) { assigning = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(tr("Asignar")) {
                        attempt { try $0.assign(codes: selection, toGroup: newGroup) }
                        assigning = false
                    }
                    .keyboardShortcut(.defaultAction).disabled(newGroup.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20).frame(width: 420)
        }
    }

    private func attempt(_ change: (Vault) throws -> Void) {
        do { try model.edit(change); error = nil } catch { self.error = error.localizedDescription }
    }

    private func merge(_ ids: Set<String>) {
        let s = ids.sorted()
        attempt { try $0.merge(keep: s[0], drop: s[1]) }
        selection = []
    }
}

enum Deletion: Identifiable {
    case students(Set<String>), group(String)
    var id: String {
        switch self {
        case .students(let s): return "s" + s.sorted().joined()
        case .group(let g): return "g" + g
        }
    }
}

struct DeleteSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let deletion: Deletion
    let done: () -> Void
    @State private var backups = false
    @State private var error: String?

    private var copies: Int { Pref.backupFolder.map { AutoBackup.existing(in: $0).count } ?? 0 }

    private var title: String {
        switch deletion {
        case .students(let s): return s.count == 1 ? tr("¿Borrar 1 alumno?") : tr("¿Borrar %d alumnos?", s.count)
        case .group(let g): return tr("¿Borrar la clase «%@»?", g)
        }
    }

    private var detail: String {
        switch deletion {
        case .students: return tr("Sus códigos dejarán de poder revelarse con esta bóveda. No se puede deshacer.")
        case .group(let g):
            let gone = model.vault?.studentsOnly(inGroup: g).count ?? 0
            let total = model.students.filter { $0.groups.contains(g) }.count
            return tr("Alumnos que se borrarán (solo están en esta clase): %d. Alumnos que siguen en la bóveda, en sus otras clases: %d. Los códigos borrados dejarán de poder revelarse. No se puede deshacer.", gone, total - gone)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: "trash").font(.title3.weight(.semibold))
            Text(detail).fixedSize(horizontal: false, vertical: true)
            if copies > 0 {
                OptionToggle(isOn: $backups, title: tr("Borrar también las copias automáticas anteriores (%d)", copies),
                             detail: tr("Si no, los alumnos borrados seguirán dentro de esas copias cifradas. Después se hace una copia nueva."))
            }
            Text(tr("Los archivos anonimizados con columna o carpeta de respaldo, y las copias que hayas exportado tú, también conservan sus nombres cifrados."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { ErrorBanner(message: error) }
            HStack {
                Button(tr("Cancelar")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Borrar"), role: .destructive) {
                    do {
                        try model.edit { v in
                            switch deletion {
                            case .students(let s): try v.delete(codes: s)
                            case .group(let g): try v.deleteGroup(g)
                            }
                        }
                        if backups { try model.deleteOldBackups() }
                        done()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        .padding(20).frame(width: 480)
    }
}

struct StudentEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let student: Student?
    @State private var name: String
    @State private var aliases: String
    @State private var groups: String
    @State private var error: String?

    init(student: Student?, group: String = "") {
        self.student = student
        _name = State(initialValue: student?.name ?? "")
        _aliases = State(initialValue: student?.aliases.joined(separator: ", ") ?? "")
        _groups = State(initialValue: student?.groupsText ?? group)
    }

    private func list(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(student.map { tr("Editar %@", $0.code) } ?? tr("Añadir alumno")).font(.title3.weight(.semibold))
            Form {
                TextField(tr("Nombre"), text: $name)
                TextField(tr("También se le llama"), text: $aliases, prompt: Text(tr("Pepe, Mª José (separados por comas)")))
                TextField(tr("Clases"), text: $groups, prompt: Text(tr("3ºB 2026-27 (separadas por comas)")))
            }
            Text(tr("El código no cambia. Escribe «Apellidos, Nombre» si quieres indicar cuál es cuál.")).font(.callout).foregroundStyle(.secondary)
            if let error { ErrorBanner(message: error) }
            HStack {
                Button(tr("Cancelar")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Guardar")) {
                    do {
                        try model.edit { v in
                            let code = try student?.code ?? v.addStudent(name).code
                            try v.update(code: code, name: name, aliases: list(aliases), groups: list(groups))
                        }
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 460)
    }
}

struct DuplicatesSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    private var pairs: [Vault.DuplicatePair] {
        _ = model.revision
        return model.vault?.possibleDuplicates() ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Posibles duplicados")).font(.title3.weight(.semibold))
            Text(tr("Al unir dos alumnos, los dos códigos siguen funcionando y se revelan con el nombre que elijas.")).foregroundStyle(.secondary)
            if pairs.isEmpty {
                Label(tr("No se ha encontrado ninguno."), systemImage: "checkmark.circle").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(pairs) { p in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading) {
                                    Text("\(p.a.code) — \(p.a.name)")
                                    Text("\(p.b.code) — \(p.b.name)")
                                }
                                Spacer()
                                Menu(tr("Unir")) {
                                    Button(tr("Conservar «%@»", p.a.name)) { run { try $0.merge(keep: p.a.code, drop: p.b.code) } }
                                    Button(tr("Conservar «%@»", p.b.name)) { run { try $0.merge(keep: p.b.code, drop: p.a.code) } }
                                }.fixedSize()
                                Button(tr("Son distintos")) { run { try $0.dismissDuplicate(p) } }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
                        }
                    }
                }
            }
            if let error { ErrorBanner(message: error) }
            HStack { Spacer(); Button(tr("Cerrar")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 600, height: 440)
    }

    private func run(_ change: (Vault) throws -> Void) {
        do { try model.edit(change); error = nil } catch { self.error = error.localizedDescription }
    }
}
