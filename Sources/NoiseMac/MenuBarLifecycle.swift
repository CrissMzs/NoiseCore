import SwiftUI
import AppKit

/// The application (including its player and downloads) outlives its window.
/// Only an explicit quit terminates the process.
@MainActor
final class MenuBarLifecycle: NSObject, NSApplicationDelegate {
    static let windowID = "noise-main"
    private weak var model: AppModel?
    private weak var mainWindow: NSWindow?
    private var started = false
    private var closingToTray = false
    private var terminating = false
    private var restoreToken:UUID?

    func applicationWillFinishLaunching(_ notification:Notification){
        NSApp.setActivationPolicy(.regular)
    }
    func applicationShouldRestoreApplicationState(_ app:NSApplication)->Bool{false}
    func applicationShouldSaveApplicationState(_ app:NSApplication)->Bool{false}

    func start(_ model: AppModel) {
        self.model = model
        refreshVisibility()
        guard !started else { return }
        started = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        // This task is owned by the process, not the disposable window view.
        Task { await model.startup() }
    }

    func trackWindow(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        for name in Self.visibilityNotifications{NotificationCenter.default.removeObserver(self,name:name,object:nil)}
        mainWindow = window
        closingToTray = false
        window.isRestorable=false
        // NSVisualEffectView can blend the real desktop only through a
        // transparent native window. Keep AppKit traffic lights and resizing.
        window.isOpaque=false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent=false
        window.titleVisibility = .visible
        if NSApp.activationPolicy() != .regular{NSApp.setActivationPolicy(.regular)}
        if restoreToken != nil{model?.prepareWindowPresentation(rebuild:false)}
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: window)
        for name in Self.visibilityNotifications{NotificationCenter.default.addObserver(self,selector:#selector(windowVisibilityChanged(_:)),name:name,object:window)}
        DispatchQueue.main.async{[weak self] in self?.refreshVisibility()}
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        mainWindow = nil
        restoreToken=nil
        model?.setWindowVisibility(false,parked:true,closed:true)
        guard !terminating else { return }
        closingToTray = true
        // Let SwiftUI finish closing this window before removing the Dock icon.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.closingToTray, !self.terminating else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func show(openWindow: @escaping @MainActor () -> Void) {
        // SwiftUI's openWindow can attach its NSWindow on a later run-loop
        // pass. Treat the explicit Show intent as authoritative until then.
        let token=UUID()
        restoreToken=token
        closingToTray=false
        model?.prepareWindowPresentation(rebuild:mainWindow==nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        presentWindow(openWindow)
        NSApp.activate(ignoringOtherApps:true)
        refreshVisibility()

        // Reconcile the asynchronous scene attachment. Retry opening once
        // if it did not attach; neither a stale occlusion event nor the
        // accessory-policy transition should park the new window.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){[weak self] in
            guard let self,self.restoreToken==token,!self.terminating else{return}
            if self.mainWindow==nil || self.mainWindow?.isVisible==false{
                self.presentWindow(openWindow)
                NSApp.activate(ignoringOtherApps:true)
            }
            self.refreshVisibility()
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1.4){[weak self] in
            guard let self,self.restoreToken==token else{return}
            if let window=self.mainWindow,!window.isMiniaturized,!NSApp.isHidden{
                window.makeKeyAndOrderFront(nil)
                self.model?.prepareWindowPresentation(rebuild:false)
            }
            self.restoreToken=nil
            self.refreshVisibility()
        }
    }

    private func presentWindow(_ openWindow: @MainActor () -> Void){
        if let window=mainWindow{
            if window.isMiniaturized{window.deminiaturize(nil)}
            window.makeKeyAndOrderFront(nil)
            window.contentView?.needsLayout=true
            window.contentView?.needsDisplay=true
        }else{openWindow()}
    }
    private static let visibilityNotifications:[Notification.Name]=[
        NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,
        NSWindow.didDeminiaturizeNotification,NSWindow.didBecomeKeyNotification,NSWindow.didBecomeMainNotification,
        NSWindow.didResignKeyNotification
    ]
    @objc private func windowVisibilityChanged(_ notification:Notification){
        if notification.name==NSWindow.didMiniaturizeNotification{restoreToken=nil}
        DispatchQueue.main.async{[weak self] in self?.refreshVisibility()}
    }
    private func refreshVisibility(){
        guard let model else{return}
        let visible=mainWindow.map{!NSApp.isHidden && !$0.isMiniaturized && $0.isVisible && ($0.isKeyWindow || $0.occlusionState.contains(.visible) || $0.attachedSheet?.occlusionState.contains(.visible)==true)} ?? false
        if restoreToken != nil{
            // AppKit emits transient visibility/occlusion notifications after
            // switching activation policy. Keep the mounted tree for the
            // entire restore transaction, even after the first visible frame.
            if visible{model.setWindowVisibility(true,parked:false)}
            return
        }
        // A transient isVisible=false is not a close or a minimize. Only
        // explicit parking can replace the content with the suspended view.
        let parked=mainWindow.map{NSApp.isHidden || $0.isMiniaturized} ?? closingToTray
        model.setWindowVisibility(visible,parked:parked)
    }
    func applicationDidHide(_ notification:Notification){
        restoreToken=nil
        model?.setWindowVisibility(false,parked:true)
    }
    func applicationDidUnhide(_ notification:Notification){refreshVisibility()}
    func applicationDidBecomeActive(_ notification:Notification){refreshVisibility()}
    func applicationDidResignActive(_ notification:Notification){refreshVisibility()}

    func quit() {
        // Same termination path as Cmd-Q, including the existing offline
        // listening-statistics and Share abandonment persistence.
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        terminating = true
        restoreToken=nil
        closingToTray = false
        model?.share.rememberAbandon()
        model?.flushListening()
        model?.finishPendingStateWrites()
    }

    static func statusIcon() -> NSImage {
        // Nøise's five-bar mark, rendered as a native monochrome template.
        let image = NSImage(size: NSSize(width: 19, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            let heights: [CGFloat] = [5, 9, 14, 9, 5]
            for (index, height) in heights.enumerated() {
                let rect = NSRect(x: 2 + CGFloat(index) * 3.6, y: (16 - height) / 2, width: 1.8, height: height)
                NSBezierPath(roundedRect: rect, xRadius: 0.9, yRadius: 0.9).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Identify only the main SwiftUI window without replacing its native delegate
/// or intercepting the close/minimize buttons.
@MainActor
struct MenuBarWindowProbe: NSViewRepresentable {
    let lifecycle: MenuBarLifecycle
    final class Probe: NSView {
        weak var lifecycle: MenuBarLifecycle?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { lifecycle?.trackWindow(window) }
        }
    }
    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.lifecycle = lifecycle
        return view
    }
    func updateNSView(_ view: Probe, context: Context) {}
}

@MainActor
struct NoiseTrayMenu: View {
    let lifecycle: MenuBarLifecycle
    @Environment(\.openWindow) private var openWindow
    @AppStorage("noiseLanguage") private var language = "es"

    var body: some View {
        Button { lifecycle.show { openWindow(id: MenuBarLifecycle.windowID) } } label: {
            Text(verbatim: language == "en" ? "Show" : "Mostrar")
        }
        Button { lifecycle.quit() } label: {
            Text(verbatim: language == "en" ? "Quit" : "Cerrar")
        }
    }
}
