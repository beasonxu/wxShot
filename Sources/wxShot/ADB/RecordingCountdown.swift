import Foundation

/// Owned by the main thread. A stale tick from a cancel or restart cannot start a capture.
final class RecordingCountdown {
    typealias ScheduleTick = (@escaping () -> Void) -> Void
    private let scheduleTick: ScheduleTick
    private var token: UUID?

    init(scheduleTick: @escaping ScheduleTick = { tick in
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: tick)
    }) {
        self.scheduleTick = scheduleTick
    }

    func start(show: @escaping (Int) -> Void, ready: @escaping () -> Void) {
        let token = UUID()
        self.token = token
        advance(remaining: 3, token: token, show: show, ready: ready)
    }

    func cancel() { token = nil }

    private func advance(remaining: Int, token: UUID,
                         show: @escaping (Int) -> Void, ready: @escaping () -> Void) {
        guard self.token == token else { return }
        guard remaining > 0 else {
            self.token = nil
            ready()
            return
        }
        show(remaining)
        scheduleTick { [weak self] in
            self?.advance(remaining: remaining - 1, token: token, show: show, ready: ready)
        }
    }
}
