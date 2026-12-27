import Foundation
import CoreText
import KSPlayer

/// 内置中文字幕字体（Noto Sans CJK SC，参照 Arcane SubtitleFonts 方案）。
///
/// 背景：ASS/SRT 字幕里的中文在缺中文字体时渲染为豆腐块/回退系统默认，
/// 观感随机器漂移。内置思源黑体简中保证跨机器一致（Arcane 同款做法）。
///
/// 注册时机：App 启动（BENTVApp.init，幂等）。双路注入：
/// - `KSOptions.defaultFont`：KSPlayer 字体渲染器直接按文件加载；
/// - `KSOptions.textFontName`：按字体族名取字体（CoreText 已进程级注册）。
public enum BTPlayerFonts {

    /// 内置字体文件（Bundle.module = BTPlayer_BTPlayer.bundle；nil = 资源缺失）
    public static let bundledSubtitleFontURL: URL? = Bundle.module.url(
        forResource: "NotoSansCJKsc-Regular", withExtension: "otf",
        subdirectory: "Resources/Fonts")

    /// 字体族名（OTF name table：family = "Noto Sans CJK SC"）
    public static let bundledSubtitleFontName = "Noto Sans CJK SC"

    /// 注册内置字体并注入 KSOptions；返回是否成功（幂等，可重复调用）
    @discardableResult
    public static func registerBundledSubtitleFont() -> Bool {
        guard let url = bundledSubtitleFontURL else { return false }
        // 进程级注册：NSFont/CTFont 按族名可用（textFontName 路径）
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        // KSPlayer 字幕渲染双路注入
        KSOptions.defaultFont = url
        KSOptions.textFontName = bundledSubtitleFontName
        return true
    }
}
