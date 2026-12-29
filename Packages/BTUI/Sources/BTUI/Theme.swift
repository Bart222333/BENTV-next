import SwiftUI
import AppKit

/// 连续超椭圆圆角标尺（参考 FlClash 按最短边分级，嵌套遵循 outer = inner + inset）
public enum BENTVCorner {
    /// 内嵌角标 / 极小元素
    public static let xs: CGFloat = 5
    /// ≤48pt 缩略图 / 行悬停 / 小按钮
    public static let sm: CGFloat = 8
    /// 常规卡片 / 输入框 / 弹窗内块
    public static let md: CGFloat = 12
    /// 中型卡片 / 悬浮控制条
    public static let lg: CGFloat = 16
    /// 分组列表容器
    public static let group: CGFloat = 20
    /// Sheet 顶角 / 弹窗容器
    public static let sheet: CGFloat = 24
}

/// 统一轻阻尼动效曲线（参考 FlClash spring 物理手感）
public enum BENTVMotion {
    public static let snappy = Animation.spring(response: 0.24, dampingFraction: 0.86)
    public static let smooth = Animation.spring(response: 0.32, dampingFraction: 0.88)
}

/// 极细中性分隔线（onSurface @ 11%，替代生硬系统 Divider）
public struct BENTVHairline: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(BENTVTheme.hairlineDivider)
            .frame(height: 0.5)
    }
}

/// 主题：低饱和深绿（鼠尾草绿），与 BENTV 定制版及用户固定偏好（#4e9a7e 系）一致。
/// 表面层级采用 4 档中性明度阶梯（page → card → block → inset），颜色只留给状态与选中态。
public enum BENTVTheme {
    /// 浅色模式主色 #3D7A5A（继承旧 BENTV 定制值）
    public static let sageLight = Color(.sRGB, red: 0x3D / 255.0, green: 0x7A / 255.0, blue: 0x5A / 255.0, opacity: 1)
    /// 深色模式主色 #56A87C（继承旧 BENTV 定制值）
    public static let sageDark = Color(.sRGB, red: 0x56 / 255.0, green: 0xA8 / 255.0, blue: 0x7C / 255.0, opacity: 1)

    /// 浅/深自适应主题色
    public static var accent: Color {
        dynamicColor(
            light: (0x3D, 0x7A, 0x5A, 1.0),
            dark: (0x56, 0xA8, 0x7C, 1.0)
        )
    }

    /// 第 1 档：页面中性底色（浅色柔灰 #F2F2F5，深色沉黑 #141416）
    public static var pageSurface: Color {
        dynamicColor(
            light: (0xF2, 0xF2, 0xF5, 1.0),
            dark: (0x14, 0x14, 0x16, 1.0)
        )
    }

    /// 第 2 档：卡片/分组表面（浅色纯白 #FFFFFF，深色提亮 #1F1F23）
    public static var cardSurface: Color {
        dynamicColor(
            light: (0xFF, 0xFF, 0xFF, 1.0),
            dark: (0x1F, 0x1F, 0x23, 1.0)
        )
    }

    /// 第 3 档：内嵌块 / 常态胶囊 / 选集按钮底（浅色 #EAEAEF，深色 #2A2A30）
    public static var blockSurface: Color {
        dynamicColor(
            light: (0xEA, 0xEA, 0xEF, 1.0),
            dark: (0x2A, 0x2A, 0x30, 1.0)
        )
    }

    /// 第 4 档：最深内嵌 / 缩略图底 / 次级徽标底（浅色 #E2E2E8，深色 #34343B）
    public static var insetSurface: Color {
        dynamicColor(
            light: (0xE2, 0xE2, 0xE8, 1.0),
            dark: (0x34, 0x34, 0x3B, 1.0)
        )
    }

    /// 卡片/列表行悬停背景（中性明度变化，遵循 Color for State 不刷绿底）
    public static var cardHoverSurface: Color {
        dynamicColor(
            light: (0x00, 0x00, 0x00, 0.045),
            dark: (0xFF, 0xFF, 0xFF, 0.075)
        )
    }

    /// 极细分隔线（onSurface @ 11%）
    public static var hairlineDivider: Color {
        Color.primary.opacity(0.11)
    }

    /// 鼠尾草绿主题渐变（用于主按钮 / 占位徽标）
    public static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accent, sageLight.opacity(0.88)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private static func dynamicColor(
        light: (Int, Int, Int, CGFloat),
        dark: (Int, Int, Int, CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat(c.0) / 255.0,
                green: CGFloat(c.1) / 255.0,
                blue: CGFloat(c.2) / 255.0,
                alpha: c.3
            )
        })
    }
}

// MARK: - 原生 Liquid Glass（macOS 26+ 真光学折射，macOS 14–15 自动回落毛玻璃）

public extension View {
    /// 为浮层、悬浮导航胶囊、交互圆钮应用原生 Liquid Glass 材质。
    @ViewBuilder
    func bentvLiquidGlass<S: InsettableShape>(
        in shape: S = Capsule(),
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint).interactive(), in: shape)
                } else {
                    self.glassEffect(.regular.tint(tint), in: shape)
                }
            } else if interactive {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        }
    }
}

/// 相邻液态玻璃控件光学融合容器（macOS 26+ 启用 GlassEffectContainer）
public struct BENTVGlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}
