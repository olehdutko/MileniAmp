import Foundation

@MainActor
public protocol PlaybackBackend: AnyObject {
    var position: TimeInterval { get }
    var onEvent: ((Player.Event) -> Void)? { get set }
    func apply(_ effect: Player.Effect, generation: UInt64) -> Player.Event?
    func prepareFollowing(_ entry: QueueEntry?)
}

public extension PlaybackBackend {
    func prepareFollowing(_ entry: QueueEntry?) {}
}

@MainActor
public final class PlayerController {
    public private(set) var state: Player
    public var onChange: (() -> Void)?
    private let backend: any PlaybackBackend

    public init(backend: any PlaybackBackend, state: Player = Player()) {
        self.backend = backend
        self.state = state
        backend.onEvent = { [weak self] event in
            guard let self else { return }
            self.apply(self.state.receive(event))
        }
    }

    public func perform(_ change: (inout Player) -> [Player.Effect]) {
        samplePosition()
        apply(change(&state))
    }

    public func switchOutput(_ select: () -> Void) {
        samplePosition()
        select()
        apply(state.reopenForOutputChange())
    }

    public func samplePosition() {
        state.updatePosition(backend.position)
    }

    private func apply(_ initial: [Player.Effect]) {
        var effects = initial
        while !effects.isEmpty {
            var followUp: [Player.Effect] = []
            for effect in effects {
                if let event = backend.apply(effect, generation: state.generation) {
                    followUp.append(contentsOf: state.receive(event))
                }
            }
            effects = followUp
        }
        backend.prepareFollowing(state.nextAutomaticEntry)
        onChange?()
    }
}
