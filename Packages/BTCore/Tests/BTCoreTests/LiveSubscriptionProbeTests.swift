import XCTest
import SwiftData
@testable import BTCore

/// 真实订阅探针（qqlive @ live.ottiptv.cc）：对应用库
/// ~/Library/Application Support/BENTV.store 里的 ottiptv 订阅走
/// SubscriptionService.refresh 真实链路——token 时效/网络/解析/重拉保留
/// 一次验证（2026-12-27 首跑全绿：223 频道、三分组流 200+206 实收数据）。
/// 库不存在/无该订阅/网络不可达时自动 skip（仓库网络探针惯例）。
final class LiveSubscriptionProbeTests: XCTestCase {

    @MainActor
    func testRefreshQqlivePreservesState() async throws {
        let storeURL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BENTV.store")
        try XCTSkipIf(!FileManager.default.fileExists(atPath: storeURL.path),
                      "应用库不存在：\(storeURL.path)")

        let configuration = ModelConfiguration("LiveProbe",
                                               schema: BTStore.schema,
                                               url: storeURL)
        let container = try ModelContainer(for: BTStore.schema,
                                           configurations: [configuration])
        let context = container.mainContext

        let subscriptions = try context.fetch(FetchDescriptor<Subscription>())
        guard let sub = subscriptions.first(where: {
            $0.remoteURL?.contains("ottiptv") == true
        }) else {
            throw XCTSkip("库内无 ottiptv 订阅（先添加 qqlive 订阅）")
        }
        guard let victim = sub.channels.first else {
            throw XCTSkip("订阅暂无频道（先重拉一次）")
        }

        // 造保留样本：记录原状 → 写入收藏/播放态 → 重拉 → 断言保留 → 复原
        let victimURL = victim.url
        let originalRank = victim.favoriteRank
        let originalPlayed = victim.lastPlayedAt
        victim.favoriteRank = 0
        victim.lastPlayedAt = Date()
        try context.save()

        do {
            try await SubscriptionService.refresh(sub)
        } catch let error as SubscriptionService.ServiceError {
            // 非网络类失败（403/解析为空）＝真实故障（如 token 过期），判失败
            throw error
        } catch {
            throw XCTSkip("网络不可达，跳过探针：\(error)")
        }

        XCTAssertFalse(sub.channels.isEmpty, "重拉后频道为 0")
        let revived = sub.channels.first { $0.url == victimURL }
        XCTAssertEqual(revived?.favoriteRank, 0, "重拉未保留 favoriteRank")
        XCTAssertNotNil(revived?.lastPlayedAt, "重拉未保留 lastPlayedAt")

        // 复原用户原状
        if let restored = sub.channels.first(where: { $0.url == victimURL }) {
            restored.favoriteRank = originalRank
            restored.lastPlayedAt = originalPlayed
            try context.save()
        }
    }
}