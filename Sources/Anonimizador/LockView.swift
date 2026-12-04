import AnonCore
import SwiftUI
import UniformTypeIdentifiers

struct LockView: View {
    @EnvironmentObject var model: AppModel
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var working = false
    @State private var restoring: URL?
    private static var promptedTouch = false

    private var creating: Bool { !model.vaultExists && restoring == nil }
    private var canTouch: Bool { restoring == nil && model.vaultExists && model.biometrics.isEnrolled && BiometricStore.available }

    private var canSubmit: Bool {
        if working || password.isEmpty { return false }
        return creating ? password.count >= 8 && password == confirm : true
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill").font(.system(size: 56)).foregroundStyle(.tint).accessibilityHidden(true)
            Text(restoring != nil ? tr("Restaurar una copia") : creating ? tr("Crea tu bóveda") : tr("Desbloquea tu bóveda")).font(.title.weight(.semibold))
            Text(restoring.map { tr("Escribe la contraseña de «%@». Si ya había una bóveda en este Mac, se guarda aparte.", $0.lastPathComponent) }
                 ?? (creating ? tr("La bóveda guarda, cifrada y solo en este Mac, qué código corresponde a cada alumno. Elige una contraseña segura.")
                     : tr("Introduce tu contraseña para trabajar con los nombres de tus alumnos.")))
                .multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                SecureField(tr("Contraseña"), text: $password)
                if creating { SecureField(tr("Repite la contraseña"), text: $confirm) }
            }
            .textFieldStyle(.roundedBorder)
            .onSubmit(submit)

            if creating {
                VStack(alignment: .leading, spacing: 6) {
                    hint(password.count >= 8, tr("Al menos 8 caracteres"))
                    hint(password.count >= 14, tr("Mejor una frase de 14 o más"))
                    hint(!confirm.isEmpty && password == confirm, tr("Las dos contraseñas coinciden"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Label(tr("Si olvidas la contraseña no habrá forma de recuperar los nombres. Apúntala en un lugar seguro."), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let error { ErrorBanner(message: error) }

            Button(action: submit) {
                HStack {
                    if working { ProgressView().controlSize(.small) }
                    Text(restoring != nil ? tr("Restaurar") : creating ? tr("Crear bóveda") : tr("Desbloquear"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(!canSubmit)

            if canTouch {
                Button { touchID() } label: { Label(tr("Usar Touch ID"), systemImage: "touchid") }.disabled(working)
            }
            Button(restoring != nil ? tr("Cancelar") : tr("Restaurar desde una copia de seguridad…")) {
                error = nil
                password = ""
                if restoring != nil { restoring = nil } else { restoring = Panels.chooseFile(tr("Elige la copia de la bóveda (.json)"), types: [.json]) }
            }
            .buttonStyle(.link).disabled(working)
        }
        .frame(width: 400)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // Solo al abrir la app; tras un bloqueo automático no se pide la huella sin que nadie la espere.
            if canTouch, !Self.promptedTouch { touchID() }
            Self.promptedTouch = true
        }
    }

    private func hint(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? .green : .secondary).font(.callout)
    }

    private func submit() {
        guard canSubmit else { return }
        let pw = password
        run {
            if let r = restoring { try await model.restore(from: r, password: pw) }
            else if creating { try await model.create(password: pw) }
            else { try await model.unlock(password: pw) }
        }
    }

    private func touchID() {
        run(quiet: true) { try await model.unlockWithTouchID() }
    }

    private func run(quiet: Bool = false, _ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            do {
                try await work()
                password = ""
                confirm = ""
            } catch {
                if !quiet || (error as? AnonError) != nil { self.error = error.localizedDescription }
                else { self.error = tr("No se ha podido usar Touch ID. Escribe la contraseña.") }
            }
            working = false
        }
    }
}
