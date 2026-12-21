import SwiftUI
import UniformTypeIdentifiers
import NoiseCore

@MainActor
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var supabase = ""
    @State private var key = ""
    @State private var worker = ""
    @State private var owner = ""
    @State private var email = ""
    @State private var password = ""
    @State private var notice = ""
    @State private var signing = false
    @State private var importing = false
    @State private var tab = "Cuenta"
    @State private var editingProfile=false
    @State private var appearanceSection="General"
    @AppStorage("noiseLanguage") private var language="es"
    @AppStorage("noiseReferenceBase") private var referenceBase="https://crissmzs.github.io/sonora/"
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Ajustes").font(.title.bold())
                Spacer()
                IconButton(symbol: "xmark.circle.fill", label: "Cerrar") { dismiss() }
            }
            Picker("Ajustes", selection: $tab) {
                Text("Cuenta").tag("Cuenta")
                Text("Apariencia").tag("Apariencia")
                Text("Audio y descargas").tag("Audio")
                Text("Servicios").tag("Servicios")
                Text("Acerca de").tag("Acerca de")
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    if tab == "Cuenta" { accountTab }
                    else if tab == "Apariencia" { appearanceTab }
                    else if tab == "Audio" { KaraokePanel(model:model,player:model.player,service:model.karaoke);KaraokeRelaySettings(model:model,relay:model.karaokeRelay);Divider();AudioSettingsPanel(player:model.player);Divider();OfflineSettingsPanel(model:model);Divider();LyricSettingsPanel(model:model);Divider();AutoplaySettingsPanel(model:model) }
                    else if tab == "Servicios" { TextField("URL pública de Nøise",text:$referenceBase).textFieldStyle(.roundedBorder);Divider();MacAlertsView(inbox:model.inbox,owner:model.approvals?.admin==true);Divider();SpotifySettings(model:model);if model.telegram.owner { Divider();Button { model.navigate(.telegram);dismiss() } label: { Label("Vincular Telegram",systemImage:"paperplane") } };Divider();DJServiceSettings(model:model);Divider();Toggle("Tienda integrada",isOn:Binding(get:{model.storeEnabled},set:{model.setStoreEnabled($0)})) }
                    else { aboutTab }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
            }
            if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack { Spacer(); Button("Listo") { dismiss() }.buttonStyle(.borderedProminent) }
        }.padding(24).frame(width: 630, height: 560)
        .onAppear { populate() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                try model.importConfiguration(url); populate(); notice = "Credenciales importadas."
            } catch { notice = error.localizedDescription }
        }
    }
    private var accountTab: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let user = model.account {
                HStack(spacing: 12) {
                    if let person=model.socialDirectory?.profile{Avatar(model:model,person:person,size:48)}else{Image(systemName: "person.crop.circle.fill").font(.system(size: 42)).foregroundStyle(model.color)}
                    VStack(alignment: .leading, spacing: 4) { Text(model.socialDirectory?.profile.name ?? user.email ?? "Cuenta de Nøise").font(.headline); Text(model.syncStatus).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Sincronizar") { model.refresh() }.disabled(model.busy || model.isOffline)
                }.padding(12).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 13))
                FriendActivityPanel(model:model,activity:model.friendActivity)
                if model.socialDirectory != nil{Button("Editar perfil"){editingProfile=true}.disabled(model.isOffline || model.socialBusy)}
                Button { model.navigate(.approvals);dismiss() } label: { Label("Solicitudes y aprobaciones",systemImage:"checkmark.shield") }
                Button { model.navigate(.catalogManagement);dismiss() } label: { Label("Administrar catálogo",systemImage:"square.stack.badge.gearshape") }
                Button("Cerrar sesión", role: .destructive) { Task { await model.signOut(); notice = "Sesión cerrada." } }
                Text("Las descargas y cambios pendientes permanecen separados por cuenta.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Credenciales").font(.title3.bold())
                Text("Usa las credenciales públicas del mismo despliegue que tu Nøise actual. Puedes importar el JSON exportado desde la PWA.").font(.callout).foregroundStyle(.secondary)
                Group {
                    TextField("URL de Supabase", text: $supabase)
                    SecureField("Clave publishable o anon", text: $key)
                    TextField("URL del Worker R2", text: $worker)
                    TextField("UUID del propietario", text: $owner)
                }.textFieldStyle(.roundedBorder)
                HStack {
                    Button("Importar configuración…") { importing = true }
                    Spacer()
                    Button("Guardar credenciales") {
                        do { try saveConfig(); notice = "Configuración guardada." }
                        catch { notice = error.localizedDescription }
                    }.buttonStyle(.borderedProminent)
                }
                Divider()
                Text("Iniciar sesión").font(.title3.bold())
                TextField("Correo", text: $email).textFieldStyle(.roundedBorder)
                SecureField("Contraseña", text: $password).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    if signing { ProgressView().controlSize(.small) }
                    Button("Iniciar sesión") {
                        signing = true
                        Task {
                            defer { signing = false }
                            do {
                                try saveConfig()
                                try await model.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
                                password = ""; notice = "Sesión iniciada."; dismiss()
                            } catch { password = ""; notice = error.localizedDescription }
                        }
                    }.buttonStyle(.borderedProminent).disabled(signing || email.isEmpty || password.isEmpty)
                }
            }
        }.task(id:model.account?.id){await model.refreshSocialDirectory()}
        .sheet(isPresented:$editingProfile){if let person=model.socialDirectory?.profile{SocialProfileEditor(model:model,person:person)}}
    }
    private var appearanceTab: some View {
        VStack(alignment:.leading,spacing:17) {
            Picker("Apariencia",selection:$appearanceSection) {
                Text("General").tag("General")
                Text("Diseño").tag("Diseño")
                Text("Animaciones").tag("Animaciones")
                Text("Reproducción").tag("Reproducción")
            }.pickerStyle(.segmented).labelsHidden()
            if appearanceSection=="General" {
                Text("Modo de apariencia").font(.headline)
                Picker("Tema",selection:$model.theme){ForEach(ThemeMode.allCases){theme in Text(LocalizedStringKey(theme.label)).tag(theme)}}.pickerStyle(.segmented)
                Picker("Idioma",selection:$language){Text("Español").tag("es");Text("English").tag("en")}.pickerStyle(.segmented)
                Text("Color de acento").font(.headline)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:105),spacing:12)],spacing:12){
                    ForEach(Palette.all){palette in
                        Button{model.paletteID=palette.id}label:{
                            VStack(spacing:8){
                                RoundedRectangle(cornerRadius:12).fill(palette.color.opacity(0.23))
                                    .overlay{NoiseMark().foregroundStyle(palette.color).padding(14)}
                                    .overlay(alignment:.topTrailing){if model.paletteID==palette.id{Image(systemName:"checkmark.circle.fill").foregroundStyle(palette.color).padding(6)}}
                                    .frame(height:73)
                                Text(LocalizedStringKey(palette.label)).font(.caption)
                            }.padding(7).overlay(RoundedRectangle(cornerRadius:12).stroke(model.paletteID==palette.id ? palette.color:.clear,lineWidth:2))
                        }.buttonStyle(NoiseCardSurface())
                    }
                }
            }else if appearanceSection=="Diseño"{
                CollectionDesignSettings()
                HomeSettings(model:model)
            }else if appearanceSection=="Animaciones"{
                Toggle("Portadas animadas",isOn:$model.animatedArtworkEnabled)
                PlayerAppearance(section:"Animaciones")
            }else{
                PlayerAppearance(section:"Reproducción")
                MomentPreviewSettings()
            }
        }
    }
    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                NoiseMark().frame(width: 55, height: 55).foregroundStyle(model.color)
                VStack(alignment: .leading) { Text("NøiseCore").font(.title.bold()); Text("0.70.0 · Cliente nativo de macOS").foregroundStyle(.secondary) }
            }
            ReleaseStrip(permanent:true)
            Text("Compilación de desarrollo; la paridad completa, el motor de mezclas, los servicios sociales y las demás experiencias están pendientes de validación.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func saveConfig() throws { try model.configure(Deployment(supabaseUrl: supabase, supabaseKey: key, workerUrl: worker, ownerId: owner)) }
    private func populate() { if let c = model.config { supabase = c.supabaseUrl; key = c.supabaseKey; worker = c.workerUrl; owner = c.ownerId } }
}
