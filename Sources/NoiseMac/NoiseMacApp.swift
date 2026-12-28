import SwiftUI
import Combine
import AppKit
import NoiseCore

@main
@MainActor
struct NoiseMacApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor(MenuBarLifecycle.self) private var lifecycle
    @AppStorage("noiseLanguage") private var language="es"
    var body: some Scene {
        Window("Nøise", id: MenuBarLifecycle.windowID) {
            MacWindowHost(model:model,presentation:model.presentation)
                .frame(minWidth:1000,minHeight:530)
                .environment(\.locale,Locale(identifier:language=="en" ? "en":"es"))
                .background(MenuBarWindowProbe(lifecycle:lifecycle))
                .onAppear { lifecycle.start(model) }
        }
        .defaultSize(width: 1340, height: 780)
        .noiseLaunchWindow()
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Ajustes de Nøise…") { model.settings = true }.keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Reproducción") {
                Button("Reproducir / Pausar") { model.player.toggle() }.keyboardShortcut(" ", modifiers: [])
                Button("Siguiente") { model.player.next() }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Anterior") { model.player.previous() }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Salir de pantalla completa") { model.closeExpandedPlayer() }.keyboardShortcut(.escape,modifiers:[])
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

/// Only window presentation and real theme changes affect this wrapper.
/// AppModel's high-frequency notifications do not recreate the scene or sheet.
@MainActor
final class MacPresentationState:ObservableObject {
    @Published var visualsActive=true
    @Published var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published var windowParked=false
    @Published var windowContentRevision:UInt=0
    @Published var settings=false
    @Published var mix:MixEditorContext?
}
@MainActor
private struct MacWindowHost:View{
    let model:AppModel
    @ObservedObject var presentation:MacPresentationState
    @State private var themeRevision=0
    var body:some View{
        let _=themeRevision
        // A parked/occluded window is not an empty view. SwiftUI may retain
        // this host across close/reopen; the content must be mountable even
        // before the native window has reported its first visible frame.
        MainView(model:model).equatable()
            .id(presentation.windowContentRevision)
            .preferredColorScheme(.dark)
            .tint(model.color)
            .sheet(isPresented:$presentation.settings){SettingsView(model:model)}
            .sheet(item:$presentation.mix){context in MixEditorView(model:model,context:context)}
            .onReceive(model.artworkChanges){_ in themeRevision+=1}
            .environment(\.noiseVisualsActive,presentation.visualsActive && !presentation.lowPower)
            .environment(\.noiseWindowVisible,presentation.visualsActive)
            .environment(\.noiseWindowContentActive,!presentation.windowParked)
    }
}

private extension Scene{
    func noiseLaunchWindow()->some Scene{
        if #available(macOS 15.0, *){
            return self.defaultLaunchBehavior(.presented).restorationBehavior(.disabled)
        }else{return self}
    }
}
