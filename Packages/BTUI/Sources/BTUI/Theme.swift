import SwiftUI
import AppKit

/// 主题：低饱和深绿（鼠尾草绿），与 BENTV 定制版及用户固定偏好（#4e9a7e 系）一致。
/// 取代旧版 dylib 接管 `NSColor colorNamed:` 的做法——自研版直接用 SwiftUI 主题色。
public enum BENTVTheme {
    /// 浅色模式主色 #3D7A5A（继承旧 BENTV 定制值）
    public static let sageLight = Color(.sRGB, red: 0x3D / 255.0, green: 0x7A / 255.0, blue: 0x5A / 255.0, opacity: 1)
    /// 深色模式主色 #56A87C（继承旧 BENTV 定制值）
    public static let sageDark = Color(.sRGB, red: 0x56 / 255.0, green: 0xA8 / 255.0, blue: 0x7C / 255.0, opacity: 1)

    /// 浅/深自适应主题色
    public static var accent: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(srgbRed: isDark ? 0x56 / 255.0 : 0x3D / 255.0,
                           green: isDark ? 0xA8 / 255.0 : 0x7A / 255.0,
                           blue: isDark ? 0x7C / 255.0 : 0x5A / 255.0,
                           alpha: 1)
        })
    }
}
