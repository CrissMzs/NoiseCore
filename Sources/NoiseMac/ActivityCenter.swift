import SwiftUI
import Combine
import NoiseCore

// The center observes the coordinators themselves, not just the current page.
struct ActivityCloudAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

private enum ActivityPhase: Int {
    case attention, running, pending, paused, failed
    var label: String {
        switch self {
        case .attention: return "Requiere atención"
        case .running: return "En proceso"
        case .pending: return "En espera"
        case .paused: return "En pausa"
        case .failed: return "Con error"
        }
    }
    var color: Color {
        switch self {
        case .attention: return .orange
        case .failed: return .red
        default: return .secondary
        }
    }
}
private struct ActivityEntry: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let phase: ActivityPhase
    var progress: Double? = nil
    var route: Route? = nil
    var fraction: Double? {
        guard let progress, progress.isFinite else { return nil }
        return min(1, max(0, progress))
    }
}

@MainActor
struct ActivityCloudButton: View {
    let model: AppModel
    @State private var modelRevision=0
    @ObservedObject private var importer: NativeImporter
    @ObservedObject private var telegram: TelegramStoreCoordinator
    @ObservedObject private var karaoke: KaraokeCoordinator
    @ObservedObject private var relay: KaraokeRelayCoordinator
    @ObservedObject private var genres: ImportGenreCoordinator
    let color: Color
    var anchorActive: Bool
    var onNavigate: (() -> Void)?
    @State private var showing = false

    init(model: AppModel, color: Color, anchorActive: Bool = true, onNavigate: (() -> Void)? = nil) {
        self.model = model
        importer = model.importer
        telegram = model.telegram
        karaoke = model.karaoke
        relay = model.karaokeRelay
        genres = model.importGenres
        self.color = color
        self.anchorActive = anchorActive
        self.onNavigate = onNavigate
    }

    private var entries: [ActivityEntry] {
        var rows: [ActivityEntry] = []
        for job in model.downloadQueue.jobs {
            let phase: ActivityPhase = job.phase == .failed ? .failed : job.phase == .active ? .running : (model.downloadQueue.paused || model.isOffline ? .paused : .pending)
            rows.append(.init(id:"download:"+job.id,title:job.track.title,detail:"Descarga local",symbol:"arrow.down.to.line",phase:phase,progress:phase == .running ? model.downloadProgress[job.id] : nil,route:.downloads))
        }
        for job in importer.queue.jobs where job.phase != .published {
            let phase: ActivityPhase
            switch job.phase {
            case .active: phase = .running
            case .pending: phase = importer.queue.paused || model.isOffline ? .paused : .pending
            case .review: phase = .pending
            case .failed: phase = .failed
            case .published: continue
            }
            let detail = job.phase == .review ? "Pendiente de aprobación" : job.phase == .active && !importer.stage.isEmpty ? importer.stage : "Importación de archivo"
            rows.append(.init(id:"import:"+job.id,title:job.title,detail:detail,symbol:"arrow.up.to.line",phase:phase,progress:phase == .running ? importer.progress : nil,route:.imports))
        }
        if importer.adding { rows.append(.init(id:"import-add",title:"Importación",detail:"Preparando archivos",symbol:"doc.badge.plus",phase:.running,route:.imports)) }
        if telegram.owner {
            if telegram.active || telegram.busy || !telegram.callbacks.isEmpty {
                let needsReply = telegram.prompt.needsAttention
                let phase: ActivityPhase = needsReply ? .attention : telegram.busy ? .running : model.isOffline ? .paused : .pending
                let detail = needsReply ? "Respuesta del usuario pendiente" : telegram.busy ? "Comunicación con Telegram" : telegram.prompt.trackMenu ? "Menú de pistas recibido" : "Esperando respuesta del servicio"
                rows.append(.init(id:"telegram-current",title:"Telegram",detail:detail,symbol:"paperplane",phase:phase,progress:phase == .running ? telegram.progress : nil,route:.telegram))
            }
            let waiting = max(0,telegram.links.count-(telegram.active ? 1 : 0))
            if waiting > 0 {
                rows.append(.init(id:"telegram-queue",title:"Telegram",detail:"\(waiting) solicitudes en cola",symbol:"paperplane",phase:model.isOffline ? .paused : .pending,route:.telegram))
            }
        }
        if karaoke.installing { rows.append(.init(id:"karaoke-install",title:"Nøise K",detail:"Instalando modelo",symbol:"waveform",phase:.running,progress:karaoke.progress)) }
        for job in karaoke.queue.jobs {
            let phase: ActivityPhase = job.failed ? .failed : karaoke.processing == job.id || model.karaokeSourceID == job.id ? .running : karaoke.queue.paused ? .paused : .pending
            let detail = model.karaokeSourceID == job.id ? "Preparando fuente" : "Nøise K · Separación de voz"
            rows.append(.init(id:"karaoke:"+job.id,title:job.title,detail:detail,symbol:"waveform",phase:phase,progress:karaoke.processing == job.id ? karaoke.progress : nil))
        }
        if relay.receiving { rows.append(.init(id:"karaoke-receive",title:"Nøise K",detail:"Recibiendo preparación",symbol:"arrow.down.circle",phase:.running)) }
        if relay.delivering { rows.append(.init(id:"karaoke-deliver",title:"Nøise K",detail:"Compartiendo preparación",symbol:"arrow.up.circle",phase:.running)) }
        if !genres.jobs.isEmpty {
            let queued = genres.jobs.filter{$0.failedAttempts < 4}.count
            if queued > 0 { rows.append(.init(id:"genre-jobs",title:"Géneros",detail:"\(queued) pendientes",symbol:"tag",phase:genres.active ? .running : model.isOffline ? .paused : .pending,route:.imports)) }
            let failed = genres.jobs.count-queued
            if failed > 0 { rows.append(.init(id:"genre-failed",title:"Géneros",detail:"\(failed) por revisar",symbol:"tag",phase:.failed,route:.imports)) }
        }
        func work(_ active: Bool, _ id: String, _ title: String, _ detail: String, _ symbol: String, _ route: Route? = nil) {
            if active { rows.append(.init(id:id,title:title,detail:detail,symbol:symbol,phase:.running,route:route)) }
        }
        work(model.busy,"catalog","Catálogo","Actualizando biblioteca","music.note.list")
        work(model.scanningFolder,"scan","Almacenamiento","Leyendo carpeta local","folder",.storage)
        work(model.catalogMutation,"catalog-edit","Catálogo","Aplicando cambios","pencil",.catalogManagement)
        work(model.approvalBusy,"approval","Solicitudes","Actualizando aprobaciones","checkmark.circle",.approvals)
        work(!model.playlistCoverBusy.isEmpty,"covers","Portadas","Actualizando \(model.playlistCoverBusy.count) playlists","photo")
        work(model.djWorking,"dj","Nøise DJ","Preparando sesión","sparkles",.dj)
        work(model.recommendationWorking,"recommendation","Recomendaciones","Preparando canciones","music.note")
        work(model.lyricsLoading || model.sidebarLyricsLoading,"lyrics","Letras","Buscando letras","quote.bubble")
        work(!model.selectionBusy.isEmpty || !model.selectionSaving.isEmpty,"selection","Nøise Selection","Actualizando selección","music.note.list")
        work(model.statsStatus == "Sincronizando","stats","Estadísticas","Sincronizando","chart.bar",.wrapped)
        work(model.socialBusy,"social","Amigos","Actualizando actividad social","person.2",.friends)
        work(model.librarySyncWorking,"library-sync","Biblioteca","Sincronizando cambios","arrow.triangle.2.circlepath",.library)
        if model.account != nil && !model.librarySyncWorking && !model.journal.pending.isEmpty {
            rows.append(.init(id:"library-pending",title:"Biblioteca",detail:"\(model.journal.pending.count) cambios pendientes",symbol:"arrow.triangle.2.circlepath",phase:model.isOffline ? .paused : .pending,route:.library))
        }
        if let spotify = model.spotifyImportActivity {
            rows.append(.init(id:"spotify",title:"Spotify",detail:spotify.detail,symbol:"music.note.list",phase:.running,route:.store))
        }
        return rows.sorted { $0.phase.rawValue < $1.phase.rawValue }
    }

    private var pendingCount:Int {
        var count=model.downloadQueue.jobs.reduce(0){$0+($1.phase == .failed ? 0:1)}
        count += importer.queue.jobs.reduce(0){$0+($1.phase == .published || $1.phase == .failed ? 0:1)}
        count += karaoke.queue.jobs.reduce(0){$0+($1.failed ? 0:1)}
        if telegram.owner{
            if telegram.active || telegram.busy || !telegram.callbacks.isEmpty{count+=1}
            if telegram.links.count>(telegram.active ? 1:0){count+=1}
        }
        if genres.jobs.contains(where:{$0.failedAttempts<4}){count+=1}
        for active in [importer.adding,karaoke.installing,relay.receiving,relay.delivering,model.busy,model.scanningFolder,
                       model.catalogMutation,model.approvalBusy,!model.playlistCoverBusy.isEmpty,model.djWorking,
                       model.recommendationWorking,model.lyricsLoading || model.sidebarLyricsLoading,!model.selectionBusy.isEmpty || !model.selectionSaving.isEmpty,
                       model.statsStatus=="Sincronizando",model.socialBusy,model.librarySyncWorking,
                       model.account != nil && !model.librarySyncWorking && !model.journal.pending.isEmpty,model.spotifyImportActivity != nil] where active {count+=1}
        return count
    }
    private var hasFailed:Bool {
        model.downloadQueue.jobs.contains{$0.phase == .failed} || importer.queue.jobs.contains{$0.phase == .failed}
        || karaoke.queue.jobs.contains{$0.failed} || genres.jobs.contains{$0.failedAttempts>=4}
    }

    var body: some View {
        let _=modelRevision
        // Avoid allocating/sorting a full activity list for every player
        // tick. Only materialize rows while the popover is actually open.
        let rows = showing ? entries : []
        let attention = telegram.owner && telegram.prompt.needsAttention
        let count = showing ? rows.filter{$0.phase != .failed}.count : pendingCount
        let failed = showing ? rows.contains{$0.phase == .failed} : hasFailed
        Button { showing.toggle() } label: {
            ZStack(alignment:.topTrailing) {
                Image(systemName:"icloud").font(.system(size:18,weight:.medium))
                    .foregroundStyle(attention ? .orange : color)
                    .frame(width:34,height:32)
                if count > 0 || failed {
                    Text(attention ? "!" : count == 0 ? "!" : count > 99 ? "99+" : String(count))
                        .font(.system(size:8,weight:.bold,design:.rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal,3).padding(.vertical,2)
                        .background(attention ? Color.orange : count == 0 ? Color.red : Color.gray,in:Capsule())
                        .offset(x:2,y:-1)
                }
            }
        }
        .buttonStyle(.plain)
        .onReceive(model.cloudChanges){_ in modelRevision+=1}
        .accessibilityIdentifier("noise.activityCloud")
        .accessibilityLabel("Centro de actividad")
        .accessibilityValue(attention ? "Requiere atención" : "\(count) procesos y colas")
        .help("Actividad y procesos")
        .anchorPreference(key:ActivityCloudAnchor.self,value:.bounds){ anchorActive ? $0 : nil }
        .popover(isPresented:$showing,arrowEdge:.bottom) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Label("Actividad",systemImage:"icloud").font(.headline)
                    Spacer()
                    Text("\(rows.filter{$0.phase == .running}.count) en proceso").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if rows.isEmpty {
                    Label("No hay procesos pendientes",systemImage:"checkmark.circle")
                        .font(.callout).foregroundStyle(.secondary).padding(.vertical,14)
                } else {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:10) {
                            ForEach(rows) { item in
                                HStack(alignment:.top,spacing:10) {
                                    Image(systemName:item.symbol).foregroundStyle(item.phase.color).frame(width:21)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(item.title).font(.callout.weight(.semibold)).lineLimit(2)
                                        Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        Text(item.phase.label).font(.caption2.weight(.medium)).foregroundStyle(item.phase.color)
                                        if item.phase == .running {
                                            if let value = item.fraction {
                                                HStack {
                                                    ProgressView(value:value)
                                                    Text(value.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().font(.caption2)
                                                }
                                            } else { ProgressView().controlSize(.small) }
                                        }
                                    }
                                    Spacer(minLength:0)
                                    if let route = item.route {
                                        Button {
                                            showing=false; onNavigate?()
                                            model.closeExpandedPlayer();model.navigate(route)
                                        } label: { Image(systemName:"chevron.right").font(.caption.weight(.semibold)) }
                                            .buttonStyle(.plain).help("Ver "+route.title)
                                    }
                                }
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .padding(9).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
                            }
                        }
                    }.frame(maxHeight:350)
                }
            }.padding(15).frame(width:340)
        }
    }
}

// A root overlay instead of a transient system tooltip: switching routes or
// clicking elsewhere cannot dismiss it while the coordinator still needs attention.
@MainActor
struct ActivityAttentionOverlay: View {
    let model: AppModel
    @ObservedObject var telegram: TelegramStoreCoordinator
    let anchor: Anchor<CGRect>?
    var onNavigate: (() -> Void)? = nil
    var body: some View {
        if telegram.owner && telegram.prompt.needsAttention, let anchor {
            GeometryReader { geometry in
                let rect = geometry[anchor]
                let width = min(280.0,max(0,geometry.size.width-16))
                let x = min(max(8,rect.maxX-width),max(8,geometry.size.width-width-8))
                VStack(alignment:.leading,spacing:8) {
                    Label("Respuesta de Telegram",systemImage:"bubble.left.and.bubble.right.fill")
                        .font(.callout.bold()).foregroundStyle(.orange)
                    Text("Opciones disponibles").font(.caption).foregroundStyle(.secondary)
                    ScrollView{
                        VStack(alignment:.leading,spacing:5){
                            ForEach(telegram.prompt.options,id:\.self){label in
                                Text(label).font(.callout).frame(maxWidth:.infinity,alignment:.leading)
                                    .padding(6).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:5))
                            }
                        }
                    }.frame(maxHeight:120)
                    Text("Responde desde la solicitud. Este aviso permanece mientras siga pendiente.").font(.caption).foregroundStyle(.secondary)
                    Button("Ver solicitud") {
                        onNavigate?()
                        model.closeExpandedPlayer()
                        model.navigate(.telegram)
                    }.buttonStyle(.bordered)
                }
                .padding(12).frame(width:width,alignment:.leading)
                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.orange.opacity(0.35),lineWidth:1))
                .shadow(color:.black.opacity(0.23),radius:10,y:4)
                .offset(x:x,y:rect.maxY+(model.expandedPlayer || model.settings ? 10:30))
                .accessibilityIdentifier("noise.telegramAttention")
            }
        }
    }
}
