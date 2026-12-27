import SwiftUI
import AppKit
import NoiseCore

@main
@MainActor
struct NoiseMacApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor(MenuBarLifecycle.self) private var lifecycle
    @AppStorage("noiseLanguage") private var language="es"
    var body: some Scene {
        Window("Nøise", id: MenuBarLifecycle.windowID) {
            MainView(model: model)
                .frame(minWidth: 1000, minHeight: 530)
                .preferredColorScheme(model.theme == .light ? .light : model.theme == .system ? nil : .dark)
                .tint(model.color)
                .environment(\.locale,Locale(identifier:language=="en" ? "en":"es"))
                .background(MenuBarWindowProbe(lifecycle:lifecycle))
                .onAppear { lifecycle.start(model) }
        }
        .defaultSize(width: 1180, height: 780)
        .noiseLaunchWindow()
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Ajustes de Nøise…") { model.settings = true }.keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Reproducción") {
                Button("Reproducir / Pausar") { model.player.toggle() }.keyboardShortcut(" ", modifiers: [])
                Button("Siguiente") { model.player.next() }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Anterior") { model.player.previous() }.keyboardShortcut(.leftArrow, modifiers: .command)
            }
            CommandMenu("Biblioteca") {
                Button("Buscar música") { model.navigate(.search, topLevel: true) }.keyboardShortcut("f", modifiers: .command)
                Button("Actualizar catálogo") { model.refresh() }.keyboardShortcut("r", modifiers: .command)
            }
        }
        MenuBarExtra {
            NoiseTrayMenu(lifecycle: lifecycle)
        } label: {
            Image(nsImage: MenuBarLifecycle.statusIcon())
                .accessibilityLabel("Nøise")
        }
        .menuBarExtraStyle(.menu)
    }
}

private extension Scene{
    func noiseLaunchWindow()->some Scene{
        if #available(macOS 15.0, *){
            return self.defaultLaunchBehavior(.presented).restorationBehavior(.disabled)
        }else{return self}
    }
}
