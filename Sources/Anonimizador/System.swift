import AnonCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Aviso breve que aparece sobre cualquier app.
@MainActor
enum HUD {
    private static var panel: NSPanel?
    private static var generation = 0

    static func show(_ text: String, symbol: String) {
        panel?.orderOut(nil)
        let view = Label(text, systemImage: symbol)
            .font(.title3.weight(.medium))
            .padding(.horizontal, 22).padding(.vertical, 16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient]
        p.contentView = host
        if let f = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + f.height * 0.18)) }
        p.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        panel = p
        generation += 1
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            MainActor.assumeIsolated { if g == generation { panel?.orderOut(nil); panel = nil } }
        }
    }
}

/// Atajos globales: ⌃⌥⌘A anonimiza el portapapeles y ⌃⌥⌘R lo revela.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func update() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        guard Pref.d.bool(forKey: "hotKeys") else { return }
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                let mode: TextModel.Mode = id.id == 1 ? .anonymize : .reveal
                DispatchQueue.main.async { MainActor.assumeIsolated { AppModel.shared.clipboard(mode) } }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        for (id, key) in [(UInt32(1), kVK_ANSI_A), (UInt32(2), kVK_ANSI_R)] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey),
                                             EventHotKeyID(signature: OSType(0x414E_4F4E), id: id), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) }
        }
    }
}

/// Servicios de macOS: clic derecho sobre un texto › Servicios.
@MainActor
final class ServiceProvider: NSObject {
    @objc func anonymizeText(_ pb: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        run(pb, error) { AppModel.shared.quickAnonymize($0) }
    }

    @objc func revealText(_ pb: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        run(pb, error) { AppModel.shared.quickReveal($0) }
    }

    private func run(_ pb: NSPasteboard, _ error: AutoreleasingUnsafeMutablePointer<NSString>, _ work: (String) -> AppModel.QuickResult) {
        guard let t = pb.string(forType: .string), !t.isEmpty else {
            error.pointee = tr("No hay texto seleccionado.") as NSString
            return
        }
        switch work(t) {
        case .done(let s):
            pb.clearContents()
            pb.setString(s, forType: .string)
        case .review:
            AppModel.shared.showWindow(.text)
            error.pointee = tr("Hay nombres dudosos: revísalos en la app") as NSString
        case .locked:
            AppModel.shared.showWindow()
            error.pointee = tr("La bóveda está bloqueada.") as NSString
        case .nothing:
            HUD.show(tr("No hay nada que cambiar en el texto"), symbol: "info.circle")
            error.pointee = tr("No hay nada que cambiar en el texto") as NSString
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button(tr("Anonimizar portapapeles") + "  ⌃⌥⌘A") { model.clipboard(.anonymize) }
        Button(tr("Revelar portapapeles") + "  ⌃⌥⌘R") { model.clipboard(.reveal) }
        Button(tr("Copiar instrucciones para la IA")) { model.copyPrompt(backupColumn: false) }
        Divider()
        Button(tr("Abrir Anonimizador")) { model.showWindow() }
        Button(tr("Bloquear")) { model.lock() }.disabled(model.vault == nil)
        Divider()
        Button(tr("Salir")) { NSApp.terminate(nil) }
    }
}
