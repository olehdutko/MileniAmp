import MediaPlayer
import PlayerDomain

@MainActor
final class SystemMediaControls {
    private enum Action: Sendable {
        case play, pause, toggle, stop, next, previous, seek(TimeInterval)
    }

    private let player: PlayerController
    private let commands = MPRemoteCommandCenter.shared()
    private let info = MPNowPlayingInfoCenter.default()
    private var targets: [(MPRemoteCommand, Any)] = []
    private var hasPublished = false

    init(player: PlayerController) {
        self.player = player
        register(commands.playCommand, action: .play)
        register(commands.pauseCommand, action: .pause)
        register(commands.togglePlayPauseCommand, action: .toggle)
        register(commands.stopCommand, action: .stop)
        register(commands.nextTrackCommand, action: .next)
        register(commands.previousTrackCommand, action: .previous)
        let seek = commands.changePlaybackPositionCommand
        let target = seek.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent, event.positionTime.isFinite else {
                return .commandFailed
            }
            let position = event.positionTime
            Task { @MainActor [weak self] in self?.perform(.seek(position)) }
            return .success
        }
        targets.append((seek, target))
        update()
    }

    func update() {
        let state = player.state
        let playing = state.phase == .playing
        let paused = state.phase == .paused
        let controllable = playing || paused
        for (command, _) in targets { command.isEnabled = controllable }
        commands.playCommand.isEnabled = paused
        commands.pauseCommand.isEnabled = playing
        commands.changePlaybackPositionCommand.isEnabled = controllable && state.active?.duration != nil
        commands.nextTrackCommand.isEnabled = controllable && state.entries.count > 1

        guard controllable, let active = state.active else {
            clearMetadata()
            return
        }

        var metadata: [String: Any] = [
            MPMediaItemPropertyTitle: active.title ?? active.url.deletingPathExtension().lastPathComponent,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: state.position,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let duration = active.duration { metadata[MPMediaItemPropertyPlaybackDuration] = duration }
        if #available(macOS 15, *) { metadata[MPNowPlayingInfoPropertyExcludeFromSuggestions] = true }
        info.nowPlayingInfo = metadata
        info.playbackState = playing ? .playing : .paused
        hasPublished = true
    }

    func finish() {
        for (command, target) in targets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        targets.removeAll()
        clearMetadata()
    }

    private func register(_ command: MPRemoteCommand, action: Action) {
        let target = command.addTarget { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.perform(action) }
            return .success
        }
        targets.append((command, target))
    }

    private func perform(_ action: Action) {
        guard player.state.phase == .playing || player.state.phase == .paused else { return }
        player.perform {
            switch action {
            case .play: $0.play()
            case .pause: $0.pause()
            case .toggle: $0.phase == .playing ? $0.pause() : $0.play()
            case .stop: $0.stop()
            case .next: $0.next()
            case .previous: $0.previous()
            case let .seek(position): $0.seek(position)
            }
        }
    }

    private func clearMetadata() {
        guard hasPublished else { return }
        info.nowPlayingInfo = nil
        info.playbackState = .stopped
        hasPublished = false
    }
}
