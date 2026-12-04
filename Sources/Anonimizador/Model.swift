import AnonCore
import AppKit
import SwiftUI

/// Preferencias (no contienen datos de alumnos).
enum Pref {
    static let d = UserDefaults.standard
    static func register() {
        d.register(defaults: ["autoLockMinutes": 10, "menuBar": true, "hotKeys": true, "hidePII": true, "detectPeople": false,
                              "scanMode": ScanMode.cover.rawValue, "compareFirst": true, "coverBackup": true, "keepHidden": true, "backupFolder": "", "backupDays": 7, "backupKeep": 8, "backupLast": 0.0])
    }
    static var policy: RedactionPolicy {
        RedactionPolicy(hidePII: d.bool(forKey: "hidePII"), detectPeople: d.bool(forKey: "detectPeople"), coverBackup: d.bool(forKey: "coverBackup"),
                        keepHidden: d.bool(forKey: "keepHidden"))
    }
    static var scanMode: ScanMode { ScanMode(rawValue: d.string(forKey: "scanMode") ?? "") ?? .cover }
    static var compareFirst: Bool { d.bool(forKey: "compareFirst") }
    static var backupFolder: URL? {
        let p = d.string(forKey: "backupFolder") ?? ""
        return p.isEmpty ? nil : URL(fileURLWithPath: p)
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case anonymize, reveal, text, students, words, history, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .anonymize: return tr("Anonimizar")
        case .reveal: return tr("Revelar")
        case .text: return tr("Texto")
        case .students: return tr("Alumnos")
        case .words: return tr("Palabras")
        case .history: return tr("Historial")
        case .settings: return tr("Ajustes")
        }
    }
}

struct LockedError: LocalizedError {
    var errorDescription: String? { tr("La bóveda está bloqueada.") }
}

/// Progreso y cancelación de los procesos largos.
final class Job: ObservableObject, @unchecked Sendable {
    @MainActor @Published var current = ""
    private let lock = NSLock()
    private var stop = false
    private var last = Date.distantPast

    func cancel() { lock.withLock { stop = true } }

    func report(_ text: String) throws {
        let (cancelled, show) = lock.withLock { () -> (Bool, Bool) in
            let s = Date().timeIntervalSince(last) > 0.1
            if s { last = Date() }
            return (stop, s)
        }
        if cancelled { throw CancellationError() }
        if show { DispatchQueue.main.async { MainActor.assumeIsolated { self.current = text } } }
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var vault: Vault?
    /// Se incrementa cada vez que cambia el contenido de la bóveda, para refrescar las vistas.
    @Published private(set) var revision = 0
    @Published private(set) var busy = 0
    @Published var section: AppSection = .anonymize
    @Published var backupError: String?

    let vaultURL: URL
    let biometrics: BiometricStore
    @Published private(set) var anonymize = AnonymizeModel()
    @Published private(set) var reveal = RevealModel()
    @Published private(set) var text = TextModel()
    var openMainWindow: (() -> Void)?
    var lastActivity = Date()

    init(vaultURL: URL = Vault.defaultURL) {
        self.vaultURL = vaultURL
        biometrics = BiometricStore(vaultURL: vaultURL)
    }

    var vaultExists: Bool { Vault.exists(at: vaultURL) }
    var students: [Student] {
        _ = revision
        return vault?.students ?? []
    }
    var groups: [String] {
        _ = revision
        return vault?.groups ?? []
    }
    var terms: [CustomTerm] {
        _ = revision
        return vault?.terms ?? []
    }
    var hiddenCount: Int {
        _ = revision
        return vault?.hiddenCount ?? 0
    }
    var profiles: [ColumnProfile] {
        _ = revision
        return (vault?.profiles ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Abrir y cerrar

    func unlock(password: String) async throws {
        let url = vaultURL
        didOpen(try await Task.detached(priority: .userInitiated) { try Vault.open(at: url, password: password) }.value)
    }

    func create(password: String) async throws {
        let url = vaultURL
        didOpen(try await Task.detached(priority: .userInitiated) { try Vault.create(at: url, password: password) }.value)
    }

    func unlockWithTouchID() async throws {
        let store = biometrics
        let pw = try await Task.detached(priority: .userInitiated) { try store.unlock(reason: tr("desbloquear la bóveda de alumnos")) }.value
        do { try await unlock(password: pw) } catch AnonError.wrongPassword {
            // La bóveda se restauró o cambió por otra: la huella guardada ya no vale.
            store.disable()
            throw AnonError.wrongPassword
        }
    }

    func restore(from copy: URL, password: String) async throws {
        let url = vaultURL
        let v = try await Task.detached(priority: .userInitiated) { try AutoBackup.restore(from: copy, to: url, password: password) }.value
        biometrics.disable()
        didOpen(v)
    }

    private func didOpen(_ v: Vault) {
        lastActivity = Date()
        vault = v
        revision += 1
        backupIfDue()
    }

    /// Cierra la bóveda y olvida todo lo que hubiera en pantalla.
    func lock() {
        guard vault != nil, busy == 0 else { return }
        anonymize.gate.answer(nil)
        anonymize.compareGate.answer(.cancel)
        vault = nil
        anonymize = AnonymizeModel()
        reveal = RevealModel()
        text = TextModel()
        DocumentScanner.clearCache()
        revision += 1
    }

    func touch() { lastActivity = Date() }

    // MARK: - Trabajo con la bóveda

    /// Analiza con una copia de la bóveda: no cambia nada.
    func analyze<T: Sendable>(_ work: @escaping @Sendable (Vault) throws -> T) async throws -> T {
        guard let vault else { throw LockedError() }
        busy += 1
        defer { busy -= 1; touch() }
        let copy = vault.simulationCopy()
        return try await Task.detached(priority: .userInitiated) { try work(copy) }.value
    }

    /// Trabaja con una copia de la bóveda y la devuelve sin guardar nada: para eso está `commit`.
    func draft<T: Sendable>(on previous: Vault? = nil, _ work: @escaping @Sendable (Vault) throws -> T) async throws -> (vault: Vault, value: T) {
        guard let vault else { throw LockedError() }
        busy += 1
        defer { busy -= 1; touch() }
        let copy = previous ?? vault.simulationCopy()
        return (copy, try await Task.detached(priority: .userInitiated) { try work(copy) }.value)
    }

    /// Guarda los cambios de una copia.
    func commit(_ copy: Vault) throws {
        guard let vault else { throw LockedError() }
        try vault.adopt(copy)
        changed()
    }

    func log(_ e: HistoryEntry) { try? edit { try $0.log(e) } }

    /// Trabaja con una copia y, solo si todo ha ido bien, guarda los cambios.
    func perform<T: Sendable>(_ work: @escaping @Sendable (Vault) throws -> T, log: (T) -> HistoryEntry?) async throws -> T {
        let d = try await draft(work)
        if let e = log(d.value) { try d.vault.log(e) }
        try commit(d.vault)
        return d.value
    }

    /// Cambios directos (editar alumnos, ajustes…).
    func edit(_ change: (Vault) throws -> Void) throws {
        guard let vault else { throw LockedError() }
        try change(vault)
        changed()
    }

    private func changed() {
        revision += 1
        backupIfDue()
    }

    // MARK: - Copias automáticas

    func backupIfDue(force: Bool = false) {
        guard let folder = Pref.backupFolder, vaultExists else { return }
        let days = max(1, Pref.d.integer(forKey: "backupDays"))
        let age = Date().timeIntervalSince1970 - Pref.d.double(forKey: "backupLast")
        guard force || age > Double(days) * 86_400 else { return }
        do {
            try AutoBackup.run(vault: vaultURL, folder: folder, keep: Pref.d.integer(forKey: "backupKeep"))
            Pref.d.set(Date().timeIntervalSince1970, forKey: "backupLast")
            backupError = nil
        } catch {
            backupError = tr("No se pudo hacer la copia automática: %@", error.localizedDescription)
        }
    }

    func deleteOldBackups() throws {
        guard let folder = Pref.backupFolder else { return }
        for u in AutoBackup.existing(in: folder) { try FileManager.default.removeItem(at: u) }
        backupIfDue(force: true)
    }

    // MARK: - Portapapeles, Servicio y barra de menús

    func showWindow(_ s: AppSection? = nil) {
        if let s { section = s }
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true && ($0.isVisible || $0.isMiniaturized) }) {
            w.deminiaturize(nil)
            w.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
    }

    enum QuickResult { case done(String), review, locked, nothing }

    /// Anonimiza un texto sin abrir la app. Si queda algo dudoso, no lo entrega: hay que revisarlo.
    func quickAnonymize(_ t: String) -> QuickResult {
        touch()
        guard let vault else { return .locked }
        let r = vault.redactor(policy: Pref.policy)
        let (out, n) = r.replace(in: t)
        if !r.findings.isEmpty {
            text.start(t, mode: .anonymize, model: self)
            return .review
        }
        if n == 0 { return .nothing }
        try? edit { try $0.log(HistoryEntry(action: .anonymizeText, item: "", codes: r.usedCodes.sorted())) }
        return .done(out)
    }

    func quickReveal(_ t: String) -> QuickResult {
        touch()
        guard let vault else { return .locked }
        let r = CodeReplacer(vault: vault)
        let (out, n) = r.replace(in: t)
        if n == 0 { return .nothing }
        try? edit { try $0.log(HistoryEntry(action: .revealText, item: "", codes: r.usedCodes.sorted())) }
        return .done(out)
    }

    func clipboard(_ mode: TextModel.Mode) {
        guard let t = NSPasteboard.general.string(forType: .string), !t.isEmpty else {
            HUD.show(tr("El portapapeles no contiene texto"), symbol: "doc.on.clipboard")
            return
        }
        switch mode == .anonymize ? quickAnonymize(t) : quickReveal(t) {
        case .done(let s):
            Clipboard.copy(s, sensitive: mode == .reveal)
            HUD.show(mode == .anonymize ? tr("Texto anonimizado en el portapapeles") : tr("Nombres revelados en el portapapeles"), symbol: "checkmark.circle")
        case .review:
            showWindow(.text)
            HUD.show(tr("Hay nombres dudosos: revísalos en la app"), symbol: "exclamationmark.triangle")
        case .locked:
            showWindow()
        case .nothing:
            HUD.show(mode == .anonymize ? tr("No hay ningún alumno conocido en el texto") : tr("No hay ningún código conocido en el texto"), symbol: "info.circle")
        }
    }

    func copyPrompt(backupColumn: Bool) {
        Clipboard.copy(AIPrompt.text(prefix: vault?.prefix ?? "ALU", backupColumn: backupColumn))
        HUD.show(tr("Instrucciones copiadas"), symbol: "checkmark.circle")
    }
}

enum Clipboard {
    static func copy(_ s: String, sensitive: Bool = false) {
        let pb = NSPasteboard.general
        // Los nombres no deben viajar por el portapapeles universal a otros dispositivos.
        if sensitive { pb.prepareForNewContents(with: .currentHostOnly) } else { pb.clearContents() }
        pb.setString(s, forType: .string)
        if sensitive { pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
    }
}

/// Bloqueo por inactividad, al bloquear la pantalla y al dormir el Mac.
@MainActor
final class AutoLock {
    private var timer: Timer?
    private var monitor: Any?

    func start(_ model: AppModel) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { e in
            MainActor.assumeIsolated { model.touch() }
            return e
        }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            MainActor.assumeIsolated {
                let m = Pref.d.integer(forKey: "autoLockMinutes")
                if m > 0, Date().timeIntervalSince(model.lastActivity) > Double(m) * 60 { model.lock() }
            }
        }
        let lock: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { model.lock() } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lock)
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main, using: lock)
    }
}
