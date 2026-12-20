import Foundation

public final class RetentionManager {
    private let database: ClipDatabase
    private let settings: AppSettingsStore
    private var timer: Timer?

    public init(database: ClipDatabase, settings: AppSettingsStore) {
        self.database = database
        self.settings = settings
    }

    public func startPeriodicPurge(intervalSeconds: TimeInterval = 3600) {
        stop()
        runPurge()
        timer = Timer.scheduledTimer(withTimeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            self?.runPurge()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    @discardableResult
    public func runPurge(now: Date = Date()) -> Int {
        let policy = settings.retentionPolicy
        return (try? database.purgeExpired(policy: policy, now: now)) ?? 0
    }
}
