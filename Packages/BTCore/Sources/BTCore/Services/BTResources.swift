import Foundation

/// BTCore 内置静态资源统一入口（参照 Arcane assets 布局）：
/// - `Resources/WebHome/webhome-sdk.js`：FongMi webhome 桥 SDK（window.fm 契约）
/// - `Resources/Hls/default-rules.json`：HLS 去广告默认规则（可被 App Support 覆盖）
/// - `Resources/Rex/*`：Rex 官方 Widget 模块（rex.tmdb / rex.bangumi）
///
/// SPM `.copy` 保留目录结构，Xcode 集成为 `<包名>_BTCore.bundle`；
/// 查找一律带 `subdirectory:`（坑集 #5：`.process` 会拍平目录）。
public enum BTResources {

    /// 多候选子目录容错查找（不同构建形态下资源落点可能不同）
    public static func url(forResource name: String, withExtension ext: String,
                           subdirectories: [String?]) -> URL? {
        for subdirectory in subdirectories {
            if let url = Bundle.module.url(forResource: name, withExtension: ext,
                                           subdirectory: subdirectory) {
                return url
            }
        }
        return nil
    }

    // MARK: - webhome 桥 SDK

    /// webhome-sdk.js 源码（注入 WKWebView 用；nil = 资源缺失）
    public static var webHomeSDKSource: String? {
        guard let url = url(forResource: "webhome-sdk", withExtension: "js",
                            subdirectories: ["Resources/WebHome", "WebHome", nil]) else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - HLS 去广告规则

    /// HLS 规则 JSON：优先 App Support 覆盖文件，回落内置默认。
    /// 覆盖路径：~/Library/Application Support/local.bart222.BENTV/Hls/rules.json
    public static func hlsRulesData() -> Data? {
        let override = BTPaths.appSupport
            .appendingPathComponent("Hls", isDirectory: true)
            .appendingPathComponent("rules.json")
        if let data = try? Data(contentsOf: override), !data.isEmpty {
            return data
        }
        guard let url = url(forResource: "default-rules", withExtension: "json",
                            subdirectories: ["Resources/Hls", "Hls", nil]) else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    // MARK: - Rex 官方模块

    /// Rex 模块资源 URL（named: "rex-tmdb" / "rex-bangumi" / "rex-manifest"）
    public static func rexModuleURL(named name: String, withExtension ext: String = "js") -> URL? {
        url(forResource: name, withExtension: ext,
            subdirectories: ["Resources/Rex", "Rex", nil])
    }

    /// 把内置 Rex 模块复制为持久站源文件（App Support/Rex/），返回落盘路径。
    /// 已存在同内容文件时直接复用（幂等，可重复调用）。
    @discardableResult
    public static func installRexModule(named name: String) throws -> String {
        guard let source = rexModuleURL(named: name) else {
            throw SubscriptionService.ServiceError.missingSource("Rex 模块资源缺失：\(name)")
        }
        let directory = BTPaths.appSupport.appendingPathComponent("Rex", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        return destination.path
    }
}
