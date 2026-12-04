import AnonCore
import AppKit
import SwiftUI

@MainActor
final class TextModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable, Sendable {
        case anonymize, reveal
        var id: String { rawValue }
        var label: String { self == .anonymize ? tr("Anonimizar") : tr("Revelar") }
    }

    @Published var mode: Mode = .anonymize
    @Published var input = ""
    @Published private(set) var output = ""
    @Published private(set) var review: Review?
    @Published private(set) var unknown: [String] = []
    @Published private(set) var hidden = 0
    private(set) var codes = Set<String>()

    func start(_ text: String, mode: Mode, model: AppModel) {
        self.mode = mode
        input = text
        update(model)
    }

    func clear() {
        input = ""
        output = ""
        review = nil
        unknown = []
        hidden = 0
        codes = []
    }

    /// Recalcula el resultado con las decisiones tomadas hasta ahora.
    func update(_ model: AppModel, rebuild: Bool = true) {
        guard let vault = model.vault, !input.isEmpty else {
            clear()
            return
        }
        if mode == .reveal {
            let r = CodeReplacer(vault: vault)
            output = r.replace(in: input).0
            unknown = r.unknownCodes.sorted()
            codes = r.usedCodes
            review = nil
            hidden = 0
            return
        }
        // Mientras se escribe se trabaja con una copia: los datos tapados se guardan en la bóveda al copiar.
        if rebuild {
            let scan = vault.simulationCopy().redactor(policy: Pref.policy)
            _ = scan.replace(in: input)
            review = scan.findings.isEmpty ? nil : Review(scan.findings, students: vault.students, previous: review?.decisions ?? [:])
        }
        let r = vault.simulationCopy().redactor(policy: Pref.policy, decisions: review?.decisions ?? [:])
        output = r.replace(in: input).0
        codes = r.usedCodes
        hidden = r.piiTotal
        unknown = []
    }

    func copy(_ model: AppModel) {
        let pending = review?.decisions.values.filter { $0 == .ignore }.count ?? 0
        var text = output
        var c = codes.sorted()
        let decisions = review?.decisions ?? [:]
        let anonymize = mode == .anonymize
        try? model.edit { v in
            if anonymize {
                // Ahora sí con la bóveda de verdad, para que los datos tapados se puedan revelar.
                let r = v.redactor(policy: Pref.policy, decisions: decisions)
                text = r.replace(in: input).0
                c = r.usedCodes.sorted()
            }
            try v.log(HistoryEntry(action: anonymize ? .anonymizeText : .revealText, item: "", codes: c, pending: pending))
        }
        Clipboard.copy(text, sensitive: mode == .reveal)
        HUD.show(tr("Copiado"), symbol: "checkmark.circle")
    }
}

struct TextView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: TextModel
    @AppStorage("hidePII") private var hidePII = true
    @AppStorage("detectPeople") private var detectPeople = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(tr("Modo"), selection: $m.mode) { ForEach(TextModel.Mode.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 240)
                Spacer()
                if m.mode == .anonymize {
                    Toggle(tr("Ocultar datos personales"), isOn: $hidePII)
                    Toggle(tr("Buscar otras personas"), isOn: $detectPeople)
                }
            }
            HSplitView {
                pane(tr("Texto original"), trailing: {
                    Button(tr("Pegar")) {
                        m.input = NSPasteboard.general.string(forType: .string) ?? ""
                    }
                    Button(tr("Borrar")) { m.clear() }.disabled(m.input.isEmpty)
                }) {
                    TextEditor(text: $m.input).font(.body).accessibilityLabel(tr("Texto original"))
                }
                pane(m.mode == .anonymize ? tr("Para la IA") : tr("Con nombres"), trailing: {
                    Button { m.copy(model) } label: { Label(tr("Copiar"), systemImage: "doc.on.doc") }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .disabled(m.output.isEmpty)
                }) {
                    ScrollView {
                        Text(m.output.isEmpty ? tr("Aquí aparecerá el resultado.") : m.output)
                            .foregroundStyle(m.output.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(6)
                    }
                }
            }
            .frame(minHeight: 200)
            footer
        }
        .padding(20)
        .onChange(of: m.input) { _ in m.update(model) }
        .onChange(of: m.mode) { _ in m.update(model) }
        .onChange(of: hidePII) { _ in m.update(model) }
        .onChange(of: detectPeople) { _ in m.update(model) }
        .onChange(of: model.revision) { _ in m.update(model) }
    }

    @ViewBuilder
    private var footer: some View {
        if let r = m.review, m.mode == .anonymize {
            TextReview(review: r) { m.update(model, rebuild: false) }
        } else if !m.unknown.isEmpty {
            WarningList(title: tr("Códigos que no están en tu bóveda (se han dejado igual). Puede que la IA se haya inventado alguno:"), items: [m.unknown.joined(separator: ", ")])
        }
        HStack {
            if m.mode == .anonymize {
                if m.hidden > 0 { Text(tr("Datos personales ocultados: %d", m.hidden)).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                PromptButton()
            } else {
                Text(tr("El texto con nombres se copia solo en este Mac, sin pasar por el portapapeles universal."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func pane<T: View, C: View>(_ title: String, @ViewBuilder trailing: () -> T, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title).font(.headline); Spacer(); trailing() }
            content()
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
        }
        .padding(.horizontal, 4)
        .frame(minWidth: 280)
    }
}

private struct TextReview: View {
    @ObservedObject var review: Review
    let changed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(tr("Revisa los nombres dudosos"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline.weight(.semibold))
            ScrollView { ReviewList(review: review, allowAdd: true) }.frame(maxHeight: 190)
        }
        .onChange(of: review.decisions) { _ in changed() }
    }
}
