import AnonCore
import AppKit
import SwiftUI

@main
struct AnonimizadorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared
    @AppStorage("menuBar") private var menuBar = true

    init() { Pref.register() }

    var body: some Scene {
        Window(tr("Anonimizador de Alumnos"), id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 820, minHeight: 600)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button(tr("Ajustes") + "…") { model.showWindow(.settings) }.keyboardShortcut(",").disabled(model.vault == nil)
            }
            CommandMenu(tr("Bóveda")) {
                Button(tr("Bloquear")) { model.lock() }
                    .keyboardShortcut("l", modifiers: [.command])
                    .disabled(model.vault == nil || model.busy > 0)
                Divider()
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { i, s in
                    Button(s.label) { model.section = s }
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [.command])
                        .disabled(model.vault == nil)
                }
            }
        }
        MenuBarExtra(isInserted: $menuBar) {
            MenuBarContent(model: model)
        } label: {
            Image(systemName: "graduationcap")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let autoLock = AutoLock()
    private let services = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Snapshot.runIfRequested() { return }
        #endif
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        HotKeys.shared.update()
        autoLock.start(AppModel.shared)
        DispatchQueue.global(qos: .utility).async { Stage.cleanStale() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Pref.d.bool(forKey: "menuBar") }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { AppModel.shared.showWindow() }
        return true
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model.vault == nil {
                LockView()
            } else {
                VStack(spacing: 0) {
                    Picker(tr("Sección"), selection: $model.section) {
                        ForEach(AppSection.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 780)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                    Divider()
                    if let e = model.backupError {
                        ErrorBanner(message: e).padding([.horizontal, .top], 16)
                    }
                    switch model.section {
                    case .anonymize: AnonymizeView(m: model.anonymize)
                    case .reveal: RevealView(m: model.reveal)
                    case .text: TextView(m: model.text)
                    case .students: StudentsView()
                    case .words: WordsView()
                    case .history: HistoryView()
                    case .settings: SettingsView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.lock() } label: { Label(tr("Bloquear"), systemImage: "lock") }
                            .help(tr("Bloquear la bóveda") + " (⌘L)")
                            .disabled(model.busy > 0)
                    }
                }
            }
        }
        .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }
}
