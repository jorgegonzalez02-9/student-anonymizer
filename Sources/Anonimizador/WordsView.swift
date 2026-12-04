import AnonCore
import SwiftUI

/// Listas propias: lo que se tapa siempre y lo que no se tapa nunca.
struct WordsView: View {
    @EnvironmentObject var model: AppModel
    @State private var hide = ""
    @State private var label = ""
    @State private var keep = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Tus palabras")).font(.headline)
                Text(tr("Se aplican en todas partes: archivos, carpetas, PDF, imágenes y texto. Dan igual las mayúsculas, las tildes y los guiones. Se guardan cifradas en la bóveda."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error { ErrorBanner(message: error) }
            HStack(alignment: .top, spacing: 18) {
                column(.hide, tr("Tapar siempre"), "eye.slash", tr("El nombre del centro, un mote, una dirección… Escribe la etiqueta que verá la IA (por ejemplo, CENTRO) o el código de un alumno."))
                column(.keep, tr("No tapar nunca"), "eye", tr("Palabras que la app confunde con alumnos: un autor, una calle, el nombre del centro. El nombre completo de un alumno se tapa siempre."))
            }
        }
        .padding(20)
        .disabled(model.busy > 0)
    }

    private func column(_ kind: CustomTerm.Kind, _ title: String, _ symbol: String, _ detail: String) -> some View {
        let list = model.terms.filter { $0.kind == kind }.sorted { $0.text.localizedStandardCompare($1.text) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .topLeading)
            HStack(alignment: .top) {
                TextField(tr("Palabra o frase"), text: kind == .hide ? $hide : $keep, axis: .vertical).lineLimit(1...5)
                    .onSubmit { add(kind) }
                    .help(tr("Puedes pegar varias, una por línea"))
                if kind == .hide {
                    TextField(tr("Etiqueta"), text: $label).frame(width: 110).onSubmit { add(kind) }
                }
                Button(tr("Añadir")) { add(kind) }
                    .disabled((kind == .hide ? hide : keep).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { t in
                        TermRow(term: t, note: note(t), error: $error)
                        if t.id != list.last?.id { Divider() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
            .overlay { if list.isEmpty { Text(tr("Todavía no hay ninguna.")).foregroundStyle(.secondary) } }
        }
        .frame(maxWidth: .infinity)
    }

    /// Qué pasará con ella al revelar.
    private func note(_ t: CustomTerm) -> String {
        guard t.kind == .hide else { return "" }
        if let s = model.vault?.student(forCode: t.label) { return tr("Al revelar saldrá %@", s.name) }
        return model.vault?.revealableLabels[t.label] != nil ? tr("Se recupera al revelar") : tr("No se recupera: otra palabra usa la misma etiqueta")
    }

    private func add(_ kind: CustomTerm.Kind) {
        let lines = (kind == .hide ? hide : keep).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        var failed: [String] = []
        error = nil
        for l in lines {
            do { try model.edit { try $0.addTerm(kind, l, label: label) } } catch {
                self.error = error.localizedDescription
                failed.append(l)
            }
        }
        // Lo que no se ha podido añadir se queda escrito.
        if kind == .hide {
            hide = failed.joined(separator: "\n")
            if failed.isEmpty { label = "" }
        } else {
            keep = failed.joined(separator: "\n")
        }
    }
}

private struct TermRow: View {
    @EnvironmentObject var model: AppModel
    let term: CustomTerm
    let note: String
    @Binding var error: String?
    @State private var label = ""

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(term.text).textSelection(.enabled)
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            if term.kind == .hide {
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                TextField(tr("Etiqueta"), text: $label).textFieldStyle(.roundedBorder).font(.system(.callout, design: .monospaced)).frame(width: 130)
                    .onSubmit(save)
                if label != term.label { Button(tr("Guardar"), action: save).controlSize(.small) }
            }
            Button { try? model.edit { try $0.removeTerm(term.id) } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help(tr("Quitar de la lista")).accessibilityLabel(tr("Quitar «%@» de la lista", term.text))
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .onAppear { label = term.label }
        .onChange(of: term.label) { label = $0 }
    }

    private func save() {
        do {
            try model.edit { try $0.setLabel(label, forTerm: term.id) }
            error = nil
        } catch { self.error = error.localizedDescription }
        label = model.terms.first { $0.id == term.id }?.label ?? label
    }
}
