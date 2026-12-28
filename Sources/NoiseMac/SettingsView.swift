import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import ServiceManagement
import NoiseCore

@MainActor
struct SettingsView: View {
    let model: AppModel
    @State private var modelRevision=0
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
    @State private var tab = "General"
    @State private var loginStatus:SMAppService.Status?
    @State private var loginBusy=false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @Namespace private var tabAnimation
    private var colors:NoiseColors{NoiseColors(model:model,scheme:scheme)}
    private var motion:Animation?{systemReduceMotion || disableMotion ? nil:.easeInOut(duration:0.22)}
    private let tabs=[("General","gearshape"),("Cuenta","person.crop.circle"),("Apariencia","paintbrush"),("Audio","waveform"),("Servicios","link"),("Acerca de","info.circle")]
    @State private var editingProfile=false
    @State private var appearanceSection="General"
    @AppStorage("noiseLanguage") private var language="es"
    @AppStorage("noiseReferenceBase") private var referenceBase="https://crissmzs.github.io/sonora/"
    var body: some View {
        let _=modelRevision
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:7){
                HStack(spacing:8){
                    NoiseMark().frame(width:26,height:26).foregroundStyle(colors.accent)
                    Text("Ajustes").font(.title2.bold())
                }.padding(.horizontal,10).padding(.bottom,18)
                ForEach(tabs.indices,id:\.self){index in
                    let entry=tabs[index]
                    Button{tab=entry.0}label:{
                        HStack(spacing:10){
                            Image(systemName:entry.1).frame(width:22)
                            Text(LocalizedStringKey(entry.0=="Audio" ? "Audio y descargas":entry.0)).font(.system(size:13,weight:.semibold))
                            Spacer(minLength:0)
                        }.foregroundStyle(tab==entry.0 ? colors.text:colors.muted)
                            .padding(11).frame(maxWidth:.infinity,alignment:.leading)
                            .background{
                                if tab==entry.0{
                                    RoundedRectangle(cornerRadius:10).fill(colors.selected)
                                        .matchedGeometryEffect(id:"selectedSettingsTab",in:tabAnimation)
                                }
                            }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab==entry.0 ? .isSelected:[])
                }
                Spacer()
                Text("NøiseCore · "+(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.83.9")).font(.caption).foregroundStyle(colors.muted).padding(10)
            }.padding(14).frame(width:200).background(colors.panel).animation(motion,value:tab)
            Rectangle().fill(colors.line).frame(width:1)
            VStack(alignment:.leading,spacing:0){
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text(LocalizedStringKey(tab=="Audio" ? "Audio y descargas":tab)).font(.system(size:25,weight:.bold))
                        Text(tabSubtitle).font(.callout).foregroundStyle(colors.muted)
                    }
                    Spacer()
                    ActivityCloudButton(model:model,color:colors.muted,onNavigate:{dismiss()})
                    IconButton(symbol:"xmark.circle.fill",label:"Cerrar",color:colors.muted){dismiss()}
                }.padding(22)
                Rectangle().fill(colors.line).frame(height:1)
                ScrollView{
                    if tab=="Audio"{
                        // Direct lazy children, not an eager stack inside an
                        // animated transition. Offscreen cards mount as needed.
                        SettingsAudioContent(model:model,colors:colors).equatable().padding(20)
                    }else{
                    VStack(alignment:.leading,spacing:16){
                        if tab=="General"{generalTab}
                        else if tab=="Cuenta"{settingsCard{accountTab}}
                        else if tab=="Apariencia"{appearanceTab}
                        else if tab=="Servicios"{
                            settingsCard{Text("Nøise").font(.headline);TextField("URL pública de Nøise",text:$referenceBase).textFieldStyle(.roundedBorder);MacAlertsView(inbox:model.inbox,owner:model.approvals?.admin==true)}
                            settingsCard{SpotifySettings(model:model)}
                            if model.telegram.owner{settingsCard{Button{model.navigate(.telegram);dismiss()}label:{Label("Vincular Telegram",systemImage:"paperplane")}}}
                            settingsCard{DJServiceSettings(model:model)}
                            settingsCard{Toggle("Tienda integrada",isOn:Binding(get:{model.storeEnabled},set:{model.setStoreEnabled($0)}))}
                        }else{settingsCard{aboutTab}}
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
                    }
                }.id(tab)
                Rectangle().fill(colors.line).frame(height:1)
                HStack{
                    if !notice.isEmpty{Text(notice).font(.caption).foregroundStyle(colors.muted).textSelection(.enabled)}
                    Spacer()
                    Button("Listo"){dismiss()}.buttonStyle(.borderedProminent)
                }.padding(15)
            }.background(colors.background)
        }.frame(width:760,height:570).foregroundStyle(colors.text).tint(colors.accent)
        .overlayPreferenceValue(ActivityCloudAnchor.self){anchor in
            ActivityAttentionOverlay(model:model,telegram:model.telegram,anchor:anchor,onNavigate:{dismiss()})
        }
        .onAppear{populate()}
        .onReceive(model.settingsChanges){_ in if tab != "Audio"{modelRevision+=1}}
        .onReceive(model.artworkChanges){_ in modelRevision+=1}
        .task(id:tab){if tab=="General"{await refreshLoginStatus()}}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in
            if tab=="General"{Task{await refreshLoginStatus()}}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                try model.importConfiguration(url); populate(); notice = "Credenciales importadas."
            } catch { notice = error.localizedDescription }
        }
    }
    private func refreshLoginStatus()async{
        guard !loginBusy else{return}
        let status=await Task.detached(priority:.utility){SMAppService.mainApp.status}.value
        guard !Task.isCancelled,!loginBusy else{return}
        loginStatus=status
    }
    private var tabSubtitle:LocalizedStringKey{
        switch tab{
        case "General":return "Comportamiento de Nøise en tu Mac"
        case "Cuenta":return "Perfil, sesión y sincronización"
        case "Apariencia":return "Personaliza tu experiencia"
        case "Audio":return "Reproducción, letras y almacenamiento"
        case "Servicios":return "Integraciones y notificaciones"
        default:return "Cliente nativo de macOS"
        }
    }
    private func settingsCard<Content:View>(@ViewBuilder content:()->Content)->some View{
        VStack(alignment:.leading,spacing:13,content:content)
            .frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(colors.raised,in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(colors.line,lineWidth:1))
    }
    private var generalTab:some View{
        VStack(alignment:.leading,spacing:16){
        settingsCard{
            Label("Inicio y ventana",systemImage:"macwindow").font(.headline)
            Toggle("Abrir al iniciar",isOn:Binding(get:{loginStatus == .enabled || loginStatus == .requiresApproval},set:{enabled in
                guard !loginBusy else{return}
                loginBusy=true
                Task{
                    let result=await Task.detached(priority:.utility){()->(SMAppService.Status,String?) in
                        do{
                            if enabled{try SMAppService.mainApp.register()}else{try SMAppService.mainApp.unregister()}
                            return (SMAppService.mainApp.status,nil)
                        }catch{return (SMAppService.mainApp.status,error.localizedDescription)}
                    }.value
                    loginStatus=result.0;notice=result.1 ?? "";loginBusy=false
                }
            })).toggleStyle(.switch).disabled(loginStatus==nil || loginBusy)
            if loginStatus==nil || loginBusy{ProgressView().controlSize(.small)}
            Text("Abre Nøise cuando inicias sesión en macOS. Al cerrar la ventana, la reproducción continúa en la barra de menús.").font(.caption).foregroundStyle(colors.muted)
            if loginStatus == .requiresApproval{
                Button("Autorizar en Ajustes del Sistema"){SMAppService.openSystemSettingsLoginItems()}
            }else if loginStatus == .notFound{
                Text("Instala la aplicación en Aplicaciones para activar el inicio automático.").font(.caption).foregroundStyle(colors.muted)
            }
        }
        if model.account != nil{
            settingsCard{
                Label("Biblioteca y catálogo",systemImage:"music.note.list").font(.headline)
                Button{model.navigate(.store);dismiss()}label:{Label("Tienda",systemImage:"magnifyingglass.circle")}.buttonStyle(.bordered)
                Button{model.navigate(.imports);dismiss()}label:{Label("Añadir música",systemImage:"arrow.up.circle")}.buttonStyle(.bordered)
            }
        }
        if model.annualPreviewOwner && AnnualWindow.previewAllowed(){settingsCard{Label("Pruebas",systemImage:"testtube.2").font(.headline);Toggle("Mostrar Wrapped anual",isOn:Binding(get:{model.annualPreview},set:{model.annualPreview=$0;modelRevision+=1}))}}
        }
    }
    private var accountTab: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let user = model.account {
                HStack(spacing: 12) {
                    if let person=model.socialDirectory?.profile{Button{model.navigate(.person(person.id));dismiss()}label:{ZStack(alignment:.bottomTrailing){Avatar(model:model,person:person,size:58);ProfileStreakBadge(model:model).offset(x:6,y:4)}}.buttonStyle(.plain).help("Ver perfil")}else{Image(systemName: "person.crop.circle.fill").font(.system(size: 42)).foregroundStyle(model.color)}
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
                settingsCard{
                    Label("Translúcido",systemImage:"rectangle.on.rectangle").font(.headline)
                    Text("Diseño de macOS · apariencia única").font(.caption).foregroundStyle(colors.muted)
                }
                // Temporarily hide previous theme/accent controls without removing
                // their implementation or existing stored preferences.
                /*
                Text("Modo de apariencia").font(.headline)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:10)],spacing:10){
                    ForEach(ThemeMode.allCases){theme in
                        Button{model.theme=theme}label:{
                            VStack(alignment:.leading,spacing:8){
                                HStack{
                                    Image(systemName:theme == .light ? "sun.max":theme == .system ? "circle.lefthalf.filled":"moon.fill")
                                    Spacer()
                                    if model.theme==theme{Image(systemName:"checkmark.circle.fill")}
                                }
                                Text(LocalizedStringKey(theme.label)).font(.caption.bold())
                            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                                .background(colors.raised,in:RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(model.theme==theme ? colors.accent:colors.line,lineWidth:1))
                        }.buttonStyle(.plain)
                    }
                }
                if model.theme != .monochrome{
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
                }
                */
                Picker("Idioma",selection:$language){Text("Español").tag("es");Text("English").tag("en")}.pickerStyle(.segmented)
            }else if appearanceSection=="Diseño"{
                // CollectionDesignSettings() // single collection header for now
                HomeSettings(model:model)
            }else if appearanceSection=="Animaciones"{
                Toggle("Portadas animadas",isOn:Binding(get:{model.animatedArtworkEnabled},set:{model.animatedArtworkEnabled=$0;modelRevision+=1}))
                PlayerAppearance(section:"Animaciones")
            }else{
                PlayerAppearance(section:"Reproducción")
                MomentPreviewSettings()
            }
        }.animation(motion,value:appearanceSection)
    }
    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                NoiseMark().frame(width: 55, height: 55).foregroundStyle(model.color)
                VStack(alignment: .leading) { Text("NøiseCore").font(.title.bold()); Text("0.83.9 · Cliente nativo de macOS").foregroundStyle(.secondary) }
            }
            ReleaseStrip(permanent:true)
            Text("Compilación de desarrollo; la paridad completa, el motor de mezclas, los servicios sociales y las demás experiencias están pendientes de validación.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func saveConfig() throws { try model.configure(Deployment(supabaseUrl: supabase, supabaseKey: key, workerUrl: worker, ownerId: owner)) }
    private func populate() { if let c = model.config { supabase = c.supabaseUrl; key = c.supabaseKey; worker = c.workerUrl; owner = c.ownerId } }
}


/// An identity-stable subtree; progress updates above the sheet cannot rebuild
/// six audio cards or restart their disk scans.
@MainActor
private struct SettingsAudioContent:View,Equatable{
    let model:AppModel
    let colors:NoiseColors
    nonisolated let identity:ObjectIdentifier
    nonisolated let styleKey:String
    init(model:AppModel,colors:NoiseColors){
        self.model=model;self.colors=colors;identity=ObjectIdentifier(model)
        styleKey=model.theme.rawValue+"|"+model.paletteID+"|"+String(colors.dark)+"|"+model.coverColors.map{String($0)}.joined(separator:",")
    }
    nonisolated static func ==(lhs:Self,rhs:Self)->Bool {
        lhs.identity==rhs.identity && lhs.styleKey==rhs.styleKey
    }
    var body:some View{
        LazyVStack(alignment:.leading,spacing:16){
            card{AudioSettingsPanel(player:model.player)}
            card{OfflineSettingsPanel(model:model)}
            card{LyricSettingsPanel(model:model)}
            card{AutoplaySettingsPanel(model:model)}
            card{KaraokePanel(model:model,player:model.player,service:model.karaoke)}
            card{KaraokeRelaySettings(model:model,relay:model.karaokeRelay)}
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func card<Content:View>(@ViewBuilder content:()->Content)->some View{
        VStack(alignment:.leading,spacing:13,content:content)
            .frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(colors.raised,in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(colors.line,lineWidth:1))
    }
}
