import Foundation

/// 收藏 → 点播详情 的跨分区跳转载荷。
/// FavoritesView 点击收藏写入 pendingOpen 并发 `.bentvWebHomeNavigate`（section=点播）；
/// VodView 在 onAppear/onReceive 消费（置 nil 防重复触发）。
@MainActor
enum VodDeepLink {
    static var pendingOpen: (siteAPI: String, vodID: String)?
}