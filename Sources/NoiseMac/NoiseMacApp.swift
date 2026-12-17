import SwiftUI
import AppKit
import NoiseCore

@main
@MainActor
struct NoiseMacApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup("Nøise") {
            MainView(model: model)
                .frame(minWidth: 820, minHeight: 530)
                .preferredColorScheme(model.theme == .light ? .light : model.theme == .system ? nil : .dark)
                .tint(model.color)
                .task { await model.startup() }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in model.flushListening()}
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Ajustes de Nøise…") { model.settings = true }.keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Reproducción") {
                Button("Reproducir / Pausar") { model.player.toggle() }.keyboardShortcut(" ", modifiers: [])
                Button("Siguiente") { model.player.next() }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Anterior") { model.player.previous() }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Reproductor") { model.expandedPlayer.toggle() }.keyboardShortcut("p", modifiers: [.command, .shift])
            }
            CommandMenu("Biblioteca") {
                Button("Buscar música") { model.navigate(.search, topLevel: true) }.keyboardShortcut("f", modifiers: .command)
                Button("Actualizar catálogo") { model.refresh() }.keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}
