import Foundation

/// Each Finder drop has an independent deadline. Dismissing the panel does not
/// shorten the grace period or cancel other batches.
@MainActor
public final class PendingDrop {
    nonisolated public static let seconds = 3
    public let deadline: Date
    private var timer: Task<Void, Never>?
    private var decision: Bool?
    public init() {
        deadline = Date().addingTimeInterval(Double(Self.seconds))
    }
    public func waitForDecision(duration: Duration = .seconds(PendingDrop.seconds)) async -> Bool {
        if let decision { return decision }
        let timer = Task {
            try? await Task.sleep(for: duration); return ()
        }
        self.timer = timer
        await withTaskCancellationHandler {
            await timer.value
        } onCancel: {
            timer.cancel()
        }
        if decision == nil { decision = !Task.isCancelled }
        self.timer = nil
        return decision == true
    }
    @discardableResult public func undo() -> Bool {
        guard decision == nil else { return false }
        decision = false
        timer?.cancel()
        return true
    }
}
