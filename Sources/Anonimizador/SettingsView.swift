import AnonCore
import AppKit
import LocalAuthentication
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirming = false
    @State private var search = ""

    private var rows: [HistoryEntry] {
        _ = model.revision
        let all = (model.vault?.history ?? []).reversed()
        return search.isEmpty ? Array(all) : all.filter { e in
            e.item.localizedCaseInsensitiveContains(search) || e.codes.contains { $0.localizedCaseInsensitiveContains(search) }
                || e.codes.contains { model.vault?.name(forCode: $0)?.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Historial")).font(.headline)
                    Text(tr("Qué has anonimizado y revelado. Se guarda cifrado dentro de la bóveda y solo contiene códigos.")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                TextField(tr("Buscar archivo o alumno"), text: $search).textFieldStyle(.roundedBorder).frame(width: 220)
            }
            Table(rows) {
                TableColumn(tr("Fecha")) { Text($0.date, format: .dateTime.day().month().year().hour().minute()) }.width(min: 130, ideal: 150, max: 190)
                TableColumn(tr("Acción")) { Text($0.action.label) }.width(min: 120, ideal: 150, max: 190)
                TableColumn(tr("Archivo")) { Text($0.item.isEmpty ? "—" : $0.item).lineLimit(1).truncationMode(.middle) }
                TableColumn(tr("Alumnos")) { e in
                    Text("\(e.codes.count)").help(e.codes.map { c in c + (model.vault?.name(forCode: c).map { " — " + $0 } ?? "") }.joined(separator: "\n"))
                }.width(min: 60, ideal: 70, max: 90)
                TableColumn(tr("Dudosos sin tapar")) { Text($0.pending == 0 ? "—" : "\($0.pending)") }.width(min: 90, ideal: 120, max: 140)
            }
            .overlay { if rows.isEmpty { Text(tr("Todavía no hay nada.")).foregroundStyle(.secondary) } }
            HStack {
                Spacer()
                Button(tr("Borrar historial…"), role: .destructive) { confirming = true }.disabled(rows.isEmpty || model.busy > 0)
            }
        }
        .padding(20)
        .confirmationDialog(tr("¿Borrar todo el historial?"), isPresented: $confirming) {
            Button(tr("Borrar"), role: .destructive) { try? model.edit { try $0.clearHistory() } }
        } message: { Text(tr("Los alumnos y sus códigos no se tocan. No se puede deshacer.")) }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("autoLockMinutes") private var autoLock = 10
    @AppStorage("menuBar") private var menuBar = true
    @AppStorage("hotKeys") private var hotKeys = true
    @AppStorage("backupFolder") private var backupFolder = ""
    @AppStorage("backupDays") private var backupDays = 7
    @AppStorage("backupKeep") private var backupKeep = 8
    @AppStorage("backupLast") private var backupLast = 0.0
    @AppStorage("keepHidden") private var keepHidden = true
    @State private var confirmingHidden = false
    @State private var touch = false
    @State private var prefix = ""
    @State private var message: String?
    @State private var error: String?
    @State private var changing = false

    var body: some View {
        Form {
            Section(tr("Seguridad")) {
                Toggle(isOn: Binding(get: { touch }, set: setTouch)) {
                    Text(tr("Desbloquear con Touch ID"))
                    Text(BiometricStore.available ? tr("La contraseña se guarda cifrada con una clave del chip de seguridad de este Mac que solo se usa con tu huella. Si cambian las huellas registradas, se desactiva.")
                         : tr("Este Mac no tiene Touch ID o no está configurado."))
                }
                .disabled(!BiometricStore.available)
                Picker(tr("Bloquear tras no usarla"), selection: $autoLock) {
                    ForEach([1, 5, 10, 15, 30, 60], id: \.self) { Text($0 == 1 ? tr("1 minuto") : tr("%d minutos", $0)).tag($0) }
                    Text(tr("Nunca")).tag(0)
                }
                Text(tr("Siempre se bloquea al bloquear la pantalla, al dormir el Mac o al cambiar de usuario.")).font(.callout).foregroundStyle(.secondary)
                LabeledContent(tr("Contraseña de la bóveda")) { Button(tr("Cambiar…")) { changing = true }.disabled(model.busy > 0) }
            }
            Section(tr("Copias de seguridad automáticas")) {
                LabeledContent(tr("Carpeta")) {
                    HStack {
                        Text(backupFolder.isEmpty ? tr("Desactivadas") : (backupFolder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button(tr("Elegir…")) {
                            if let u = Panels.chooseFolder(tr("Elige dónde guardar las copias cifradas (por ejemplo, en iCloud Drive o un USB)")) {
                                backupFolder = u.path
                                model.backupIfDue(force: true)
                            }
                        }
                        if !backupFolder.isEmpty { Button(tr("Desactivar")) { backupFolder = ""; model.backupError = nil } }
                    }
                }
                if !backupFolder.isEmpty {
                    Picker(tr("Cada"), selection: $backupDays) {
                        Text(tr("día")).tag(1)
                        Text(tr("semana")).tag(7)
                        Text(tr("mes")).tag(30)
                    }
                    Stepper(tr("Conservar las últimas %d", backupKeep), value: $backupKeep, in: 1...52)
                    LabeledContent(tr("Última copia")) {
                        HStack {
                            Text(backupLast == 0 ? "—" : Date(timeIntervalSince1970: backupLast).formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                            Button(tr("Copiar ahora")) { model.backupIfDue(force: true) }
                        }
                    }
                }
                Text(tr("Las copias siguen cifradas con tu contraseña. Una copia se abre con la contraseña que tenías cuando se hizo.")).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(tr("Exportar copia…"), action: export)
                    Button(tr("Restaurar…")) {
                        message = tr("Para restaurar una copia, bloquea la bóveda (⌘L) y elige «Restaurar desde una copia de seguridad».")
                    }
                    Button(tr("Mostrar en Finder")) { if let u = model.vault?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                }
            }
            Section(tr("Acceso rápido")) {
                Toggle(isOn: $menuBar) {
                    Text(tr("Icono en la barra de menús"))
                    Text(tr("La app sigue abierta al cerrar la ventana."))
                }
                Toggle(isOn: $hotKeys) {
                    Text(tr("Atajos de teclado en cualquier app"))
                    Text(tr("⌃⌥⌘A anonimiza el portapapeles · ⌃⌥⌘R lo revela"))
                }
                .onChange(of: hotKeys) { _ in HotKeys.shared.update() }
                Text(tr("También puedes seleccionar texto en otra app y elegir Servicios › Anonimizar texto. Si no aparece, actívalo en Ajustes del Sistema › Teclado › Funciones rápidas de teclado › Servicios › Texto.")).font(.callout).foregroundStyle(.secondary)
            }
            Section(tr("Datos tapados")) {
                Toggle(isOn: $keepHidden) {
                    Text(tr("Poder revelar los datos tapados"))
                    Text(tr("Cada teléfono, DNI, correo, IBAN, fecha de nacimiento o nombre tapado lleva su número, como [TELÉFONO-1], y se guarda cifrado en la bóveda para poder revelarlo."))
                }
                LabeledContent(tr("Guardados en la bóveda")) {
                    HStack {
                        Text("\(model.hiddenCount)").monospacedDigit()
                        Button(tr("Borrar…")) { confirmingHidden = true }.disabled(model.hiddenCount == 0 || model.busy > 0)
                    }
                }
            }
            Section(tr("Códigos")) {
                LabeledContent(tr("Prefijo de los códigos nuevos")) {
                    HStack {
                        TextField("", text: $prefix).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80)
                        Button(tr("Guardar")) {
                            do {
                                try model.edit { try $0.setPrefix(prefix) }
                                prefix = model.vault?.prefix ?? prefix
                                error = nil
                            } catch { self.error = error.localizedDescription }
                        }
                        .disabled(prefix.uppercased() == model.vault?.prefix || model.busy > 0)
                    }
                }
                Text(tr("Los códigos que ya existen no cambian.")).font(.callout).foregroundStyle(.secondary)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if let error { ErrorBanner(message: error) }
        }
        .formStyle(.grouped)
        .onAppear {
            prefix = model.vault?.prefix ?? "ALU"
            touch = model.biometrics.isEnrolled
        }
        .confirmationDialog(tr("¿Borrar los datos tapados guardados?"), isPresented: $confirmingHidden) {
            Button(tr("Borrar"), role: .destructive) { try? model.edit { try $0.clearHidden() } }
        } message: {
            Text(tr("Las etiquetas de los archivos que ya hayas anonimizado dejarán de poder revelarse. Los números no se vuelven a usar. No se puede deshacer."))
        }
        .sheet(isPresented: $changing) {
            PasswordSheet { touch = model.biometrics.isEnrolled; message = $0 }.environmentObject(model)
        }
    }

    private func setTouch(_ on: Bool) {
        error = nil
        guard on else {
            model.biometrics.disable()
            touch = false
            return
        }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = ""
        Task {
            do {
                guard try await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: tr("activar el desbloqueo con Touch ID")) else { return }
                try model.vault?.enableBiometrics(model.biometrics)
                touch = true
            } catch {
                touch = false
                if (error as? LAError)?.code != .userCancel { self.error = error.localizedDescription }
            }
        }
    }

    private func export() {
        guard let src = model.vault?.url,
              let dst = Panels.save("boveda-alumnos-\(Date().formatted(.iso8601.year().month().day())).json", nextTo: nil, message: tr("Guarda una copia cifrada de tu bóveda")) else { return }
        do {
            guard !Panels.same(src, dst) else { return }
            try Data(contentsOf: src).write(to: dst, options: .atomic)
            message = tr("Copia guardada en %@.", dst.path)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct PasswordSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let done: (String) -> Void
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Cambiar la contraseña")).font(.title3.weight(.semibold))
            SecureField(tr("Contraseña actual"), text: $current)
            SecureField(tr("Contraseña nueva (8 caracteres o más)"), text: $new)
            SecureField(tr("Repite la contraseña nueva"), text: $again)
            Text(tr("Los archivos y copias que ya hayas creado siguen protegidos con la contraseña anterior: no la olvides del todo. Mientras tengas esta bóveda, la app los abre sin pedírtela.")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { ErrorBanner(message: error) }
            HStack {
                Button(tr("Cancelar")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button(tr("Cambiar"), action: change).keyboardShortcut(.defaultAction).disabled(working || new.count < 8 || new != again || current.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20).frame(width: 440)
    }

    private func change() {
        guard let v = model.vault else { return }
        guard v.isPassword(current) else {
            error = AnonError.wrongPassword.localizedDescription
            return
        }
        working = true
        do {
            let had = model.biometrics.isEnrolled
            try model.edit { try $0.changePassword(to: new) }
            // La huella guardaba la contraseña anterior.
            if had { try? v.enableBiometrics(model.biometrics) }
            done(tr("Contraseña cambiada. Haz una copia de seguridad nueva."))
            dismiss()
        } catch { self.error = error.localizedDescription }
        working = false
    }
}
