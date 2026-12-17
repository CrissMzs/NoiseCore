import SwiftUI
import AVFoundation
import MediaPlayer
import NoiseCore

@MainActor
final class NativePlayer: ObservableObject {
    enum RepeatMode: String, CaseIterable { case off, all, one }
    @Published private(set) var track: Track?
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published var error: String?
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffle = false
    @Published var volume: Double = 0.9 { didSet { player.volume = Float(max(0, min(1, volume))) } }
    var resolve: ((Track) async throws -> URL)?
    var onStarted: ((Track) -> Void)?
    var onSnapshot: ((PlaybackSnapshot) -> Void)?
    private var lastSnapshot = Date.distantPast
    private let player = AVPlayer()
    private var timer: Any?
    private var finished: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    private var flight: Task<Void, Never>?
    private var generation = UUID()
    private var wantsPlay = false
    private var started = false
    private var remoteCommands: [(MPRemoteCommand, Any)] = []
    init() {
        player.volume = Float(volume)
        player.automaticallyWaitsToMinimizeStalling = true
        timer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.player.currentItem != nil else { return }
                if time.seconds.isFinite { self.position = max(0, time.seconds) }
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                self.publishNowPlaying()
                self.saveSnapshot()
            }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.playing = self.player.timeControlStatus == .playing
                if self.player.currentItem != nil {
                    self.loading = self.wantsPlay && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                }
                if self.playing, !self.started, let track = self.track {
                    self.started = true; self.onStarted?(track)
                }
                self.publishNowPlaying()
            }
        }
        setupRemoteCommands()
    }
    func restore(_ saved: PlaybackSnapshot, tracks: [String: Track]) {
        guard saved.trackIDs.indices.contains(saved.index), let song = tracks[saved.trackIDs[saved.index]] else { return }
        generation = UUID(); clearItem()
        let prefix = saved.trackIDs.prefix(saved.index).compactMap { tracks[$0] }
        let suffix = saved.trackIDs.dropFirst(saved.index + 1).compactMap { tracks[$0] }
        queue = prefix + [song] + suffix; index = prefix.count; track = song
        position = max(0, min(song.duration, saved.position.isFinite ? saved.position : 0))
        duration = song.duration; volume = saved.volume.isFinite ? max(0,min(1,saved.volume)) : 0.9
        shuffle = saved.shuffle; repeatMode = RepeatMode(rawValue: saved.repeatMode) ?? .off
        loading = false; wantsPlay = false; started = false; error = nil
        publishNowPlaying()
    }
    func saveSnapshot(force: Bool = false) {
        guard track != nil, position.isFinite, force || Date().timeIntervalSince(lastSnapshot) >= 10 else { return }
        lastSnapshot = Date()
        onSnapshot?(PlaybackSnapshot(trackIDs: queue.map(\.id), index: index, position: position, shuffle: shuffle, repeatMode: repeatMode.rawValue, volume: volume))
    }
    func start(_ tracks: [Track], at id: String, play: Bool = true, offset: Double = 0) {
        guard let initial = tracks.firstIndex(where: { $0.id == id }) else { return }
        queue = tracks; index = initial
        load(tracks[initial], offset: offset, play: play)
    }
    func load(_ song: Track, offset: Double = 0, play: Bool = true) {
        flight?.cancel()
        let epoch = UUID(); generation = epoch
        clearItem()
        track = song; position = max(0, offset); duration = song.duration
        wantsPlay = play; loading = true; error = nil; started = false
        saveSnapshot(force: true)
        flight = Task { [weak self] in
            guard let self, let resolve = self.resolve else { return }
            do {
                let url = try await resolve(song)
                try Task.checkCancellation()
                guard generation == epoch else { return }
                let item = AVPlayerItem(url: url)
                player.replaceCurrentItem(with: item)
                itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
                    Task { @MainActor in
                        guard let self, let item, self.generation == epoch, self.player.currentItem === item else { return }
                        switch item.status {
                        case .readyToPlay:
                            self.loading = false
                            let d = item.duration.seconds
                            if d.isFinite && d > 0 { self.duration = d }
                        case .failed:
                            self.wantsPlay = false; self.loading = false; self.playing = false
                            self.error = item.error?.localizedDescription ?? "No se pudo reproducir el audio."
                        default: break
                        }
                    }
                }
                finished = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.generation == epoch else { return }
                        self.advance(automatic: true)
                    }
                }
                if offset > 0 {
                    await player.seek(to: CMTime(seconds: offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    guard generation == epoch else { return }
                }
                if wantsPlay { player.play() } else { loading = false }
                publishNowPlaying()
            } catch is CancellationError {
                // A previous request must never replace the newly selected item.
            } catch {
                guard generation == epoch else { return }
                self.error = error.localizedDescription; loading = false; wantsPlay = false
            }
        }
    }
    private func clearItem() {
        player.pause(); playing = false; itemObservation?.invalidate(); itemObservation = nil
        if let finished { NotificationCenter.default.removeObserver(finished) }; finished = nil
        player.replaceCurrentItem(with: nil)
    }
    func pauseForPreview() { if wantsPlay { toggle() } }
    func toggle() {
        guard let track else { return }
        if wantsPlay {
            wantsPlay = false; player.pause(); loading = false
        } else if player.currentItem == nil || player.currentItem?.status == .failed {
            load(track, offset: position)
        } else {
            wantsPlay = true
            if duration > 0 && position >= duration - 0.1 { seek(0) }
            player.play()
        }
        publishNowPlaying(); saveSnapshot(force: true)
    }
    func seek(_ seconds: Double) {
        guard seconds.isFinite, track != nil else { return }
        let value = max(0, min(duration > 0 ? duration : seconds, seconds))
        position = value
        player.seek(to: CMTime(seconds: value, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        publishNowPlaying(); saveSnapshot(force: true)
    }
    func previous() {
        if position > 3 { seek(0); return }
        guard !queue.isEmpty else { return }
        index = max(0, index - 1); load(queue[index])
    }
    func next() { advance(automatic: false) }
    private func advance(automatic: Bool) {
        guard !queue.isEmpty else { return }
        if repeatMode == .one, automatic { seek(0); wantsPlay = true; player.play(); return }
        if shuffle, queue.count > 1 {
            let candidates = queue.indices.filter { $0 != index }
            if let next = candidates.randomElement() { index = next; load(queue[index]); return }
        }
        if index + 1 < queue.count { index += 1; load(queue[index]); return }
        if repeatMode == .all { index = 0; load(queue[0]); return }
        wantsPlay = false; player.pause(); loading = false; playing = false; publishNowPlaying()
    }
    func addNext(_ song: Track) {
        if track == nil { start([song], at: song.id); return }
        queue.insert(song, at: min(index + 1, queue.count)); saveSnapshot(force: true)
    }
    func enqueue(_ song: Track) { if track == nil { start([song], at: song.id) } else { queue.append(song); saveSnapshot(force: true) } }
    func remove(at offset: Int) {
        guard queue.indices.contains(offset), offset != index else { return }
        queue.remove(at: offset); if offset < index { index -= 1 }; saveSnapshot(force: true)
    }
    func jump(to offset: Int) { guard queue.indices.contains(offset) else { return }; index = offset; load(queue[index]) }
    func stop() {
        generation = UUID(); flight?.cancel(); flight = nil; wantsPlay = false; clearItem()
        track = nil; queue = []; index = 0; duration = 0; position = 0; loading = false; error = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func register(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> Void) {
            command.isEnabled = true
            let token = command.addTarget { _ in Task { @MainActor in action() }; return .success }
            remoteCommands.append((command, token))
        }
        register(center.playCommand) { [weak self] in if self?.wantsPlay == false { self?.toggle() } }
        register(center.pauseCommand) { [weak self] in if self?.wantsPlay == true { self?.toggle() } }
        register(center.togglePlayPauseCommand) { [weak self] in self?.toggle() }
        register(center.nextTrackCommand) { [weak self] in self?.next() }
        register(center.previousTrackCommand) { [weak self] in self?.previous() }
        center.changePlaybackPositionCommand.isEnabled = true
        let token = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in self?.seek(time) }; return .success
        }
        remoteCommands.append((center.changePlaybackPositionCommand, token))
    }
    private func publishNowPlaying() {
        guard let track else { return }
        var info = [String: Any]()
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artistLabel
        info[MPMediaItemPropertyAlbumTitle] = track.albumLabel
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
