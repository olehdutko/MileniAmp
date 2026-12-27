import AppKit
import StorageKit

@MainActor
final class SessionAutosave {
    private let store: SessionStore
    private let writer = DispatchQueue(label: "local.retroamp.session")
    private var pending: SavedSession?
    private var scheduledWrite: Task<Void, Never>?
    var onWriteFailure: (() -> Void)?

    init(store: SessionStore) {
        self.store = store
    }

    func schedule(_ session: SavedSession, immediate: Bool) {
        pending = session
        scheduledWrite?.cancel()
        if immediate {
            submit()
        } else {
            scheduledWrite = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(400)) }
                catch { return }
                guard !Task.isCancelled else { return }
                self?.submit()
            }
        }
    }

    private func submit() {
        scheduledWrite = nil
        guard let session = pending else { return }
        pending = nil
        writer.async { [store, weak self] in
            do {
                try store.save(session)
            } catch {
                Task { @MainActor [weak self] in self?.onWriteFailure?() }
            }
        }
    }

    func flush(_ session: SavedSession) throws {
        scheduledWrite?.cancel()
        scheduledWrite = nil
        pending = nil
        try writer.sync { try store.save(session) }
    }
}
