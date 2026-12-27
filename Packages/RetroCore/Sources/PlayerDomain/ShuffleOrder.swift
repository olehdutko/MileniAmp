import Foundation

struct ShuffleOrder: Sendable {
    private var generator: SeededGenerator
    private var history: [UUID] = []
    private var upcoming: [UUID] = []
    private var cursor = -1

    init(seed: UInt64) {
        generator = SeededGenerator(state: seed)
    }

    mutating func reset(_ ids: [UUID], current: UUID?) {
        history = current.flatMap { ids.contains($0) ? [$0] : nil } ?? []
        cursor = history.count - 1
        upcoming = ids.filter { $0 != current }.shuffled(using: &generator)
    }

    mutating func update(_ ids: [UUID]) {
        let valid = Set(ids)
        cursor = history.prefix(cursor + 1).filter { valid.contains($0) }.count - 1
        history.removeAll { !valid.contains($0) }
        upcoming.removeAll { !valid.contains($0) }
        let known = Set(history + upcoming)
        let added = ids.filter { !known.contains($0) }
        upcoming.append(contentsOf: added.shuffled(using: &generator))
    }

    mutating func select(_ id: UUID) {
        if let index = history.firstIndex(of: id) {
            cursor = index
            return
        }
        upcoming.removeAll { $0 == id }
        let index = cursor + 1
        history.insert(id, at: index)
        cursor = index
    }

    mutating func next(_ ids: [UUID], wrap: Bool) -> UUID? {
        if history.indices.contains(cursor + 1) {
            cursor += 1
            return history[cursor]
        }
        if upcoming.isEmpty, wrap, !ids.isEmpty {
            let last = history.last
            reset(ids, current: nil)
            if upcoming.count > 1, upcoming.first == last {
                upcoming.swapAt(0, 1)
            }
        }
        guard let id = upcoming.first else { return nil }
        select(id)
        return id
    }

    mutating func previous() -> UUID? {
        guard cursor > 0 else { return nil }
        cursor -= 1
        return history[cursor]
    }

    // SplitMix64 gives repeatable permutations for tests.
    private struct SeededGenerator: RandomNumberGenerator, Sendable {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
            value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
            return value ^ (value >> 31)
        }
    }
}
