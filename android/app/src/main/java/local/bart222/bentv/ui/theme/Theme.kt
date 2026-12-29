package local.bart222.bentv.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

// FlClash 4 档中性色阶 + BENTV 鼠尾草/森林绿主色（颜色只留给状态与选中态）
val ForestGreen = Color(0xFF4E9A7E)
val ForestGreenDark = Color(0xFF5FB897)
val ForestContainerLight = Color(0xFFDFF2EA)
val ForestContainerDark = Color(0xFF1D3E31)

// 设置项与徽章点缀色板
val AccentSage = Color(0xFF4E9A7E)
val AccentBlue = Color(0xFF3B82F6)
val AccentIndigo = Color(0xFF6366F1)
val AccentAmber = Color(0xFFD97706)
val AccentCoral = Color(0xFFE11D48)
val AccentTeal = Color(0xFF0D9488)
val AccentSlate = Color(0xFF64748B)

private val LightColors = lightColorScheme(
    primary = ForestGreen,
    onPrimary = Color.White,
    primaryContainer = ForestContainerLight,
    onPrimaryContainer = Color(0xFF123325),
    secondary = Color(0xFF52665D),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFD8EBE2),
    onSecondaryContainer = Color(0xFF10221A),
    background = Color(0xFFF2F2F5),       // page (~tone 95 纯中性柔灰)
    onBackground = Color(0xFF18191B),
    surface = Color.White,                // card (纯白)
    onSurface = Color(0xFF18191B),
    surfaceVariant = Color(0xFFEAEAEF),   // block (纯中性内嵌块)
    onSurfaceVariant = Color(0xFF63656C),
    outline = Color(0xFFC2C4CA),
    outlineVariant = Color(0xFFE4E5EA)
)

private val DarkColors = darkColorScheme(
    primary = ForestGreenDark,
    onPrimary = Color(0xFF07251A),
    primaryContainer = ForestContainerDark,
    onPrimaryContainer = Color(0xFFC8F1E0),
    secondary = Color(0xFFB1C8BE),
    onSecondary = Color(0xFF1F342B),
    secondaryContainer = Color(0xFF32483F),
    onSecondaryContainer = Color(0xFFD3EAE0),
    background = Color(0xFF121214),       // page (纯中性深灰底)
    onBackground = Color(0xFFF2F3F5),
    surface = Color(0xFF1E1E22),          // card (拉宽步长，无阴影也层次分明)
    onSurface = Color(0xFFF2F3F5),
    surfaceVariant = Color(0xFF2A2A30),   // block (内嵌块/胶囊常态)
    onSurfaceVariant = Color(0xFF9EA0A8),
    outline = Color(0xFF4A4C54),
    outlineVariant = Color(0xFF2E3036)
)

@Composable
fun BentvTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColors else LightColors,
        content = content
    )
}
