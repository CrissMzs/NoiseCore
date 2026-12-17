import SwiftUI
import NoiseCore

@MainActor
struct PlayerTransport: View {
    @ObservedObject var player: NativePlayer
    var accent: Color
    var large = false
    var body: some View {
        HStack(spacing: large ? 24 : 9) {
            IconButton(symbol: "shuffle", label: "Aleatorio", color: player.shuffle ? accent : .secondary, size: large ? 21 : 15) { player.shuffle.toggle() }
            IconButton(symbol: "backward.end.fill", label: "Anterior", color: .primary, size: large ? 24 : 17) { player.previous() }
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(accent)
                    if player.loading { ProgressView().controlSize(.small).tint(.white) }
                    else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: large ? 24 : 16, weight: .semibold)).foregroundStyle(.white) }
                }.frame(width: large ? 63 : 39, height: large ? 63 : 39)
            }.buttonStyle(.plain).help(player.playing ? "Pausar" : "Reproducir")
            IconButton(symbol: "forward.end.fill", label: "Siguiente", color: .primary, size: large ? 24 : 17) { player.next() }
            IconButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", label: "Repetir: " + player.repeatMode.rawValue, color: player.repeatMode == .off ? .secondary : accent, size: large ? 21 : 15) {
                let all = NativePlayer.RepeatMode.allCases
                if let i = all.firstIndex(of: player.repeatMode) { player.repeatMode = all[(i + 1) % all.count] }
            }
        }.disabled(player.track == nil)
    }
}
@MainActor
struct PlayerTimeline: View {
    @ObservedObject var player: NativePlayer
    var accent: Color
    @State private var scrubbed: Double = 0
    @State private var dragging = false
    var body: some View {
        HStack(spacing: 8) {
            Text(durationLabel(dragging ? scrubbed : player.position)).frame(width: 39, alignment: .trailing)
            Slider(value: Binding(get: { dragging ? scrubbed : min(player.position, max(1, player.duration)) }, set: {
                scrubbed = $0
                if !dragging { player.seek($0) }
            }), in: 0...max(1, player.duration), onEditingChanged: { editing in
                if editing { scrubbed = player.position; dragging = true }
                else { player.seek(scrubbed); dragging = false }
            }).tint(accent).disabled(player.track == nil || player.duration <= 0)
            Text(durationLabel(player.duration)).frame(width: 39, alignment: .leading)
        }.font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
    }
}
@MainActor
struct MiniPlayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: NativePlayer
    var colors: NoiseColors
    var body: some View {
        HStack(spacing: 14) {
            Button { if player.track != nil { model.expandedPlayer = true } } label: {
                HStack(spacing: 12) {
                    SongArt(model: model, track: player.track, radius: 10).frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(player.track?.title ?? "Tu música te espera").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(player.track?.artistLabel ?? "Elige una canción").font(.system(size: 11)).foregroundStyle(colors.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).frame(width: 230, alignment: .leading)
            if let song = player.track { IconButton(symbol: model.isLiked(song) ? "heart.fill" : "heart", label: "Favorito", color: model.isLiked(song) ? colors.accent : colors.muted) { model.toggleFavorite(song) } }
            VStack(spacing: 1) {
                PlayerTransport(player: player, accent: colors.accent)
                PlayerTimeline(player: player, accent: colors.accent)
                if let error = player.error { Text(error).font(.caption2).foregroundStyle(.red).lineLimit(1) }
            }.frame(maxWidth: 570)
            Spacer(minLength: 4)
            IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Abrir reproductor", color: colors.muted) { model.expandedPlayer = true }.disabled(player.track == nil)
            IconButton(symbol: "list.bullet", label: "Cola", color: colors.muted) { model.navigate(.queue) }
            Image(systemName: player.volume < 0.01 ? "speaker.slash" : "speaker.wave.2").font(.caption).foregroundStyle(colors.muted)
            Slider(value: $player.volume, in: 0...1).frame(width: 82).tint(colors.accent)
        }.padding(.horizontal, 17).frame(height: 88).background(colors.panel)
    }
}
@MainActor
struct FullPlayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: NativePlayer
    @Environment(\.colorScheme) private var scheme
    @State private var showLyrics = true
    private var colors: NoiseColors { NoiseColors(model: model, scheme: scheme) }
    var body: some View {
        VStack(spacing: 18) {
            HStack {
                IconButton(symbol: "chevron.down", label: "Minimizar", color: .primary) { model.expandedPlayer = false }
                Spacer()
                VStack(spacing: 4) {
                    Text("Reproduciendo ahora").font(.caption).foregroundStyle(.secondary)
                    Text(player.track?.albumLabel ?? "Nøise").font(.headline).lineLimit(1)
                }
                Spacer()
                IconButton(symbol: "quote.bubble", label: "Letras", color: showLyrics ? colors.accent : .secondary) { withAnimation(.easeInOut(duration: 0.22)) { showLyrics.toggle() } }
            }
            HStack(alignment: .center, spacing: 27) {
                VStack(alignment: .leading, spacing: 13) {
                    SongArt(model: model, track: player.track, radius: 24).frame(maxWidth: 390, maxHeight: 390)
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(player.track?.title ?? "Nøise").font(.system(size: 25, weight: .bold)).lineLimit(1)
                            if let song = player.track {
                                Button(song.artistLabel) { model.expandedPlayer = false; model.navigate(.artist(song.artist.folded)) }
                                    .buttonStyle(.plain).font(.title3).foregroundStyle(colors.muted).lineLimit(1)
                            }
                        }
                        Spacer()
                        if let song = player.track {
                            IconButton(symbol: model.isLiked(song) ? "heart.fill" : "heart", label: "Favorito", color: model.isLiked(song) ? colors.accent : .primary, size: 22) { model.toggleFavorite(song) }
                        }
                    }
                    PlayerTimeline(player: player, accent: colors.accent)
                    PlayerTransport(player: player, accent: colors.accent, large: true).frame(maxWidth: .infinity)
                    if let message = player.error { Text(message).font(.caption).foregroundStyle(.red).lineLimit(2) }
                }.frame(maxWidth: 430)
                if showLyrics {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Letra").font(.title3.bold())
                        LyricsPanel(model: model, player: player, colors: colors)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(19).background(colors.panel.opacity(0.79), in: RoundedRectangle(cornerRadius: 24))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(25).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinearGradient(colors: [colors.selected, colors.background], startPoint: .topLeading, endPoint: .bottomTrailing))
            .onAppear { model.loadLyrics(for: player.track) }
            .onChange(of: player.track?.id) { _, _ in model.loadLyrics(for: player.track) }
    }
}
@MainActor
struct LyricsPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: NativePlayer
    var colors: NoiseColors
    var body: some View {
        if model.lyricsLoading { ProgressView("Buscando letra…").frame(maxWidth: .infinity, maxHeight: .infinity) }
        else if let doc = model.lyrics {
            if doc.instrumental { EmptyMessage(icon: "music.note", title: "Instrumental", detail: "") }
            else if !doc.lines.isEmpty {
                let active = doc.activeIndex(at: player.position)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(doc.lines) { line in
                                Button { player.seek(line.time) } label: {
                                    Text(line.text.isEmpty ? "♪" : line.text).font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(line.id == active ? colors.text : colors.muted.opacity(0.75))
                                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain).id(line.id)
                            }
                        }.padding(.vertical, 55).padding(.horizontal, 5)
                    }.onChange(of: active) { _, new in if let new { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(new, anchor: .center) } } }
                    .onAppear { if let active { proxy.scrollTo(active, anchor: .center) } }
                }
            } else { ScrollView { Text(doc.plain).font(.title3).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) } }
        } else { EmptyMessage(icon: "quote.bubble", title: "Sin letra disponible", detail: "Las letras encontradas se guardan en este dispositivo.") }
    }
}
@MainActor
struct QueueView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: NativePlayer
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SectionTitle(title: "Cola de reproducción")
            if player.queue.isEmpty { EmptyMessage(icon: "list.bullet", title: "Tu cola está vacía", detail: "Añade canciones para reproducirlas a continuación.") }
            else {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { index, song in
                    HStack(spacing: 12) {
                        Button { player.jump(to: index) } label: {
                            HStack {
                                SongArt(model: model, track: song).frame(width: 43)
                                VStack(alignment: .leading, spacing: 4) { Text(song.title).font(.headline).lineLimit(1); Text(song.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if index == player.index { Text("Actual").font(.caption).foregroundStyle(model.color) }
                        else { IconButton(symbol: "xmark", label: "Quitar de la cola") { player.remove(at: index) } }
                    }.padding(8).background(index == player.index ? model.color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}
