#if DEBUG
import AnonCore
import AppKit
import SwiftUI

/// Solo en compilaciones de depuración: dibuja las pantallas en PNG para revisarlas.
/// Uso: ANON_SNAPSHOT_DIR=/carpeta ANON_SNAPSHOT_FILE=/ruta/notas.xlsx ANON_SNAPSHOT_FOLDER=/ruta/carpeta .build/debug/Anonimizador
@MainActor
enum Snapshot {
    static func runIfRequested() -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard let dirPath = env["ANON_SNAPSHOT_DIR"], let file = env["ANON_SNAPSHOT_FILE"].map({ URL(fileURLWithPath: $0) }),
              let folder = env["ANON_SNAPSHOT_FOLDER"].map({ URL(fileURLWithPath: $0) }) else { return false }
        let dir = URL(fileURLWithPath: dirPath)
        let vaultURL = dir.appendingPathComponent("vault/boveda.json")
        try? FileManager.default.removeItem(at: vaultURL.deletingLastPathComponent())
        let size = CGSize(width: 900, height: 760)
        func png(_ n: String) -> URL { dir.appendingPathComponent(n + ".png") }

        let m = AppModel(vaultURL: vaultURL)
        render(LockView().environmentObject(m), size, to: png("01-bloqueo"))
        wait(m) { try await m.create(password: "snapshot-1234") }
        try? m.edit { v in
            for n in ["López García, María", "Fernández Rodríguez, José Antonio", "Gil Moreno, Ana"] { v.code(forName: n, group: "3ºB 2026-27") }
            for n in ["López Ruiz, María", "Pérez Soto, Lucía", "Peres Soto, Lucía"] { v.code(forName: n, group: "4ºA 2026-27") }
            try v.update(code: "ALU-002", name: "Fernández Rodríguez, José Antonio", aliases: ["Pepe"], groups: ["3ºB 2026-27"])
            try v.log(HistoryEntry(action: .anonymizeFile, item: "Notas ALU-001_anonimo.xlsx", codes: ["ALU-001", "ALU-002"]))
            try v.log(HistoryEntry(action: .anonymizeText, item: "", codes: ["ALU-003"], pending: 1))
        }
        func main(_ s: AppSection, _ n: String, dark: Bool = false, wait w: TimeInterval = 1, size sz: CGSize? = nil) {
            m.section = s
            render(ContentView().environmentObject(m), sz ?? size, dark: dark, to: png(n), wait: w)
        }
        main(.anonymize, "02-anonimizar-vacio")
        m.anonymize.load(file, model: m)
        pump(2)
        main(.anonymize, "03-anonimizar-hoja", size: CGSize(width: 900, height: 980))
        main(.anonymize, "04-anonimizar-hoja-oscuro", dark: true)
        let o = AnonymizeOptions(plans: m.anonymize.usedPlans)
        wait(m) {
            let (j, st) = try await m.analyze { v -> (FileJob, [Student]) in (try FileJob.run(file, vault: v, options: o), v.students) }
            render(ReviewSheet(review: Review(j.report.findings, students: st), onAccept: { _ in }, onCancel: {}).environmentObject(m),
                   CGSize(width: 820, height: 560), to: png("05-revision"))
            var rep = j.report
            render(SheetReportCard(report: rep, saved: file).environmentObject(m).padding(20), CGSize(width: 860, height: 420), to: png("06-informe"))
            rep.leftovers = ["xl/comments1.xml"]
            render(SheetReportCard(report: rep, saved: file).environmentObject(m).padding(20), CGSize(width: 860, height: 420), to: png("06-informe-fuga"))
        }
        // Comparación de una hoja y perfiles.
        var compared: CompareModel?
        wait(m) {
            let stage = try Stage()
            let staged = stage.dir.appendingPathComponent("copia." + file.pathExtension)
            let st = try await m.draft { v -> [Student] in
                try FileJob.run(file, vault: v, options: o).doc.write(to: staged)
                return v.students
            }.value
            compared = CompareModel.single(file, copy: staged, name: "Notas_anonimo.csv", leftovers: [], students: st, stage: stage)
            try m.anonymize.saveProfile("Notas de la plataforma", m)
        }
        if let c = compared { render(CompareSheet(m: c) { _ in }.environmentObject(m), CGSize(width: 1180, height: 700), to: png("06b-comparar-hoja"), wait: 2) }
        main(.anonymize, "06c-perfil", size: CGSize(width: 900, height: 700))
        render(ProfilesSheet().environmentObject(m), CGSize(width: 520, height: 380), to: png("06d-perfiles"))
        try? m.edit { v in
            try v.addTerm(.hide, "IES Miguel de Cervantes", label: "centro")
            try v.addTerm(.hide, "Pitu", label: "ALU-003")
            try v.addTerm(.hide, "Calle Mayor, 3")
            try v.addTerm(.keep, "Miguel de Cervantes")
            try v.addTerm(.keep, "Rosa")
        }
        main(.words, "06e-palabras")
        m.anonymize.reset()
        m.anonymize.load(folder, model: m)
        for _ in 0..<90 where m.anonymize.working { pump(1) }
        main(.anonymize, "07-carpeta", size: CGSize(width: 900, height: 1500))
        // Comparación de una carpeta.
        var report: FolderReport?
        compared = nil
        wait(m) {
            guard let pre = m.anonymize.preview else { return print("SIN VISTA PREVIA") }
            let stage = try Stage()
            let staged = stage.dir.appendingPathComponent("copia")
            var fo = FolderOptions()
            fo.decisions = Dictionary(pre.findings.map { ($0.id, ReviewDefaults.decision(for: $0)) }, uniquingKeysWith: { a, _ in a })
            let final = fo
            let d = try await m.draft { v in (try FolderAnonymizer.run(source: folder, destination: staged, vault: v, options: final), v.students) }.value
            report = d.0
            compared = CompareModel.folder(d.0, source: folder, copy: staged, students: d.1, canCover: true, boxes: [:], stage: stage)
        }
        if let c = compared, let r = report {
            for i in c.items {
                c.selection = i.id
                let sheet = CompareSheet(m: c) { _ in }.environmentObject(m)
                render(sheet, CGSize(width: 1180, height: 760), dark: i.id.hasSuffix("jpg"), to: png("07b-comparar-" + i.id.replacingOccurrences(of: "/", with: "_")), wait: 4)
                if i.id.hasSuffix("Gil.pdf") {
                    c.boxes = [i.id: [0: [CoverBox(rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.05), label: "ALU-002"), CoverBox(rect: CGRect(x: 0.5, y: 0.1, width: 0.3, height: 0.05))]]]
                    render(sheet, CGSize(width: 1180, height: 1300), to: png("07b-recuadros"), wait: 4)
                }
            }
            render(FolderResultCard(report: r, revealing: false).environmentObject(m).padding(20), CGSize(width: 860, height: 620), to: png("07c-resultado"))
        }
        main(.reveal, "08-revelar-vacio")
        m.text.start("María López García ha mejorado mucho. Habla con María y con Pepe. Su correo es maria@cole.es y su teléfono 612 34 56 78.", mode: .anonymize, model: m)
        main(.text, "09-texto")
        main(.text, "10-texto-oscuro", dark: true)
        m.text.start("ALU-001 debe repasar. ALU‑002 va bien y ALU-099 no existe.", mode: .reveal, model: m)
        main(.text, "11-texto-revelar")
        main(.students, "12-alumnos")
        render(StudentEditor(student: m.students[1]).environmentObject(m), CGSize(width: 480, height: 320), to: png("13-editar"))
        render(DuplicatesSheet().environmentObject(m), CGSize(width: 620, height: 460), to: png("14-duplicados"))
        render(DeleteSheet(deletion: .group("3ºB 2026-27")) {}.environmentObject(m), CGSize(width: 500, height: 300), to: png("15-borrar"))
        main(.history, "16-historial")
        main(.settings, "17-ajustes", size: CGSize(width: 900, height: 1250))
        render(PasswordSheet { _ in }.environmentObject(m), CGSize(width: 460, height: 330), to: png("18-contrasena"))
        check(m)
        flows(m, file, folder, dir)
        NSApp.terminate(nil)
        return true
    }

    /// Comprobaciones rápidas del modelo (portapapeles, bloqueo…).
    private static func check(_ m: AppModel) {
        var ok = true
        func expect(_ c: Bool, _ what: String) { if !c { ok = false; print("FALLO:", what) } }
        if case .done(let s) = m.quickAnonymize("Nota de María López García") { expect(s == "Nota de ALU-001", "texto rápido") } else { expect(false, "texto rápido") }
        if case .review = m.quickAnonymize("Habla con María") {} else { expect(false, "lo dudoso debe revisarse") }
        if case .done(let s) = m.quickReveal("ALU-001") { expect(s == "María López García", "revelar rápido") } else { expect(false, "revelar rápido") }
        if case .nothing = m.quickAnonymize("sin nombres") {} else { expect(false, "sin cambios") }
        let before = m.vault!.history.count
        wait(m) { _ = try? await m.perform({ _ -> Int in throw CancellationError() }, log: { _ in HistoryEntry(action: .revealFile, item: "x", codes: []) }) }
        expect(m.vault!.history.count == before && m.busy == 0, "una operación fallida no deja rastro")
        m.text.start("María", mode: .anonymize, model: m)
        m.lock()
        expect(m.vault == nil && m.text.input.isEmpty && m.anonymize.batchURL == nil, "bloquear limpia la pantalla")
        if case .locked = m.quickReveal("ALU-001") {} else { expect(false, "bloqueada") }
        wait(m) { try await m.unlock(password: "snapshot-1234") }
        expect(m.vault?.students.count == 6, "reabrir")
        expect(m.vault?.terms.count == 5 && m.vault?.profiles.count == 1, "las listas y los perfiles se guardan")
        // Un trabajo a medias no cambia nada hasta que se acepta, y no pisa lo que se haga mientras tanto.
        wait(m) {
            let d = try await m.draft { v -> Int in v.code(forName: "Nuevo Alumno Prueba"); return 1 }
            expect(m.vault!.students.count == 6, "preparar no guarda")
            try m.edit { try $0.addTerm(.keep, "Palabra nueva") }
            try m.commit(d.vault)
            expect(m.vault!.students.count == 7 && m.vault!.terms.count == 6, "aceptar guarda las dos cosas")
        }
        print(ok ? "COMPROBACIONES CORRECTAS" : "HAY FALLOS")
    }

    /// Recorre el camino completo (analizar, revisar, comparar, guardar) como lo haría una persona.
    private static func flows(_ m: AppModel, _ file: URL, _ folder: URL, _ dir: URL) {
        var ok = true
        func expect(_ c: Bool, _ what: String) { if !c { ok = false; print("FALLO:", what) } }
        func until(_ what: String, _ done: () -> Bool) {
            let end = Date().addingTimeInterval(120)
            while !done(), Date() < end { pump(0.05) }
            expect(done(), "tiempo agotado: " + what)
        }
        let fm = FileManager.default
        let outDir = dir.appendingPathComponent("guardados")
        try? fm.removeItem(at: outDir)
        try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        func saved() -> [String] { ((try? fm.contentsOfDirectory(atPath: outDir.path)) ?? []).sorted() }
        func temps() -> Int { ((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("anon-") }.count }
        let a = m.anonymize
        let before = temps()

        // Hoja de cálculo.
        a.load(file, model: m)
        until("abrir") { a.doc != nil }
        expect(a.profileID != nil, "el perfil se aplica solo")
        let students = m.vault!.students.count, history = m.vault!.history.count
        a.runSheet(m)
        until("revisión") { a.gate.review != nil }
        a.gate.answer(a.gate.review!.decisions)
        until("comparación") { a.compareGate.model != nil }
        expect(m.vault!.students.count == students && saved().isEmpty && m.vault!.history.count == history, "antes de aceptar no se guarda nada")
        wait(m) { await a.compareGate.model!.load(a.compareGate.model!.items[0]) }
        if case .sheets(let p, _)? = a.compareGate.model!.loaded.values.first { expect(p[0].after.text(1, 0).hasPrefix("ALU-"), "la comparación enseña la copia") } else { expect(false, "comparación cargada") }
        try? m.edit { try $0.addTerm(.hide, "Se distrae", label: "nota") }
        a.compareGate.answer(.redo([:]))
        until("comparación otra vez") { a.compareGate.model != nil }
        Panels.testSave = { _ in nil }
        a.compareGate.answer(.save([:]))
        until("cancelar el guardado vuelve a la comparación") { a.compareGate.model != nil }
        Panels.testSave = { outDir.appendingPathComponent($0) }
        a.compareGate.answer(.save([:]))
        until("guardar") { !a.working }
        expect(a.error == nil && a.report != nil && a.saved != nil, "hoja guardada: \(a.error ?? "")")
        expect(saved().count == 1 && m.vault!.history.count == history + 1, "un archivo y una línea en el historial")
        let text = a.saved.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        expect(text.contains("[NOTA]") && !text.contains("Se distrae") && !text.contains("López"), "la palabra añadida se ha tapado")

        // Cancelar no deja rastro.
        let n = m.vault!.students.count
        a.runSheet(m)
        until("revisión") { a.gate.review != nil || a.compareGate.model != nil }
        if let r = a.gate.review { a.gate.answer(r.decisions) }
        until("comparación") { a.compareGate.model != nil }
        a.compareGate.answer(.cancel)
        until("cancelado") { !a.working }
        expect(saved().count == 1 && m.vault!.students.count == n, "cancelar no guarda")

        // Sin comparación.
        Pref.d.set(false, forKey: "compareFirst")
        a.runSheet(m)
        until("revisión") { a.gate.review != nil }
        a.gate.answer(a.gate.review!.decisions)
        until("guardar directo") { !a.working }
        expect(a.error == nil && a.report != nil, "guardar sin comparar")
        Pref.d.set(true, forKey: "compareFirst")

        // Carpeta con un recuadro a mano.
        a.load(folder, model: m)
        until("analizar carpeta") { !a.working }
        a.runBatch(m)
        until("revisión o comparación") { a.gate.review != nil || a.compareGate.model != nil }
        if let r = a.gate.review { a.gate.answer(r.decisions) }
        until("comparación de carpeta") { a.compareGate.model != nil }
        let pdf = a.compareGate.model!.items.first { $0.id.hasSuffix("Gil.pdf") }!
        a.compareGate.answer(.save([pdf.id: [0: [CoverBox(rect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05), label: "ALU-001")]]]))
        until("guardar carpeta") { !a.working }
        expect(a.error == nil && a.result != nil, "carpeta guardada: \(a.error ?? "")")
        let out = a.result?.outputURL
        expect(out.map { fm.fileExists(atPath: $0.appendingPathComponent("acta.txt").path) } == true, "la carpeta está en su sitio")
        expect(a.result?.covered.contains { if case .covered(let p, _) = $0.content { return p.contains { $0.contains(tr("%d a mano", 1)) } } else { return false } } == true, "recuadro aplicado")

        // Bloquear a mitad.
        a.load(file, model: m)
        until("abrir") { a.doc != nil }
        a.runSheet(m)
        until("revisión") { a.gate.review != nil }
        a.gate.answer(a.gate.review!.decisions)
        until("comparación") { a.compareGate.model != nil }
        let files = saved().count
        m.lock()
        until("bloqueo") { !a.working }
        expect(m.vault == nil && a.compareGate.model == nil && saved().count == files, "bloquear cierra la comparación sin guardar")
        pump(0.5)
        expect(temps() <= before, "no quedan carpetas temporales (\(temps()) / \(before))")
        Panels.testSave = nil
        print(ok ? "RECORRIDOS CORRECTOS" : "HAY FALLOS EN LOS RECORRIDOS")
    }

    private static func pump(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }

    private static func wait(_ m: AppModel, _ work: @escaping @MainActor () async throws -> Void) {
        var done = false
        Task { @MainActor in
            do { try await work() } catch { print("ERROR:", error.localizedDescription) }
            done = true
        }
        while !done { pump(0.05) }
    }

    static func render<V: View>(_ view: V, _ size: CGSize, dark: Bool = false, to url: URL, wait: TimeInterval = 0.8) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        let win = NSWindow(contentRect: NSRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        win.contentView = host
        win.orderFrontRegardless()
        pump(wait)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        win.orderOut(nil)
    }
}
#endif
