import Foundation
import SwiftData
import BTCore

/// 订阅自动刷新调度器：每 60s 巡检一次，对启用 + 开启自动刷新 + 远端订阅的配置，
/// 距上次刷新超过间隔（设置页「通用」可调）即后台重拉。
@MainActor
final class SubscriptionRefreshScheduler {
    static let shared = SubscriptionRefreshScheduler()

    private var context: ModelContext?
    private var timer: Timer?

    func start(context: ModelContext) {
        self.context = context
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let context else { return }
        let ud = UserDefaults.standard
        let autoEnabled = (ud.object(forKey: "bentv.autoRefreshConfigs") as? Bool) ?? true
        guard autoEnabled else { return }
        let rawInterval = ud.object(forKey: "bentv.refreshIntervalMinutes") as? Int ?? 60
        let intervalMinutes = max(5, rawInterval)
        guard let subs = try? context.fetch(FetchDescriptor<Subscription>()) else { return }
        let now = Date()
        for sub in subs where sub.enabled && sub.autoRefresh && sub.kind == .remoteURL {
            if let last = sub.lastRefreshedAt,
               now.timeIntervalSince(last) < Double(intervalMinutes) * 60 {
                continue
            }
            Task {
                try? await SubscriptionService.refresh(sub)
                sub.lastRefreshedAt = Date()
                try? context.save()
            }
        }
    }
}
