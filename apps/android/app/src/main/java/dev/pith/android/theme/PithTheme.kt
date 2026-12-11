package dev.pith.android.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.sp
import dev.pith.android.R

enum class ThemeMode(val label: String) {
    SYSTEM("System"),
    LIGHT("Light"),
    DARK("Dark")
}

enum class SurfaceStyle(val label: String) {
    WARM("Warm"),
    PURE("True B&W")
}

enum class AccentPalette(
    val label: String,
    val darkAccent: Color,
    val darkContainer: Color,
    val darkOnContainer: Color,
    val lightAccent: Color,
    val lightLink: Color,
    val lightContainer: Color,
    val lightOnContainer: Color,
    val darkTag: Color,
    val lightTag: Color
) {
    AMBER(
        label = "Amber",
        darkAccent = Color(0xFFE0A463),
        darkContainer = Color(0xFF3D2C1B),
        darkOnContainer = Color(0xFFF5D5B0),
        lightAccent = Color(0xFF955312),
        lightLink = Color(0xFF8E4E0F),
        lightContainer = Color(0xFFF3E2CE),
        lightOnContainer = Color(0xFF4A2706),
        darkTag = Color(0xFF84B59F),
        lightTag = Color(0xFF3C7A5E)
    ),
    TERRACOTTA(
        label = "Vermilion",
        darkAccent = Color(0xFFF08A6C),
        darkContainer = Color(0xFF42251D),
        darkOnContainer = Color(0xFFFAD0C3),
        lightAccent = Color(0xFFB83E21),
        lightLink = Color(0xFFB0391D),
        lightContainer = Color(0xFFF7DDD6),
        lightOnContainer = Color(0xFF5C1B0C),
        darkTag = Color(0xFF84B59F),
        lightTag = Color(0xFF3C7A5E)
    ),
    SAGE(
        label = "Jade",
        darkAccent = Color(0xFF68C7A1),
        darkContainer = Color(0xFF1D3B30),
        darkOnContainer = Color(0xFFC5EFE0),
        lightAccent = Color(0xFF1D7554),
        lightLink = Color(0xFF196B4C),
        lightContainer = Color(0xFFD5EFE4),
        lightOnContainer = Color(0xFF0C3B29),
        darkTag = Color(0xFFD6B89A),
        lightTag = Color(0xFF8A5528)
    ),
    COBALT(
        label = "Indigo",
        darkAccent = Color(0xFF94A8FA),
        darkContainer = Color(0xFF242B4A),
        darkOnContainer = Color(0xFFDAE1FF),
        lightAccent = Color(0xFF3D52C4),
        lightLink = Color(0xFF364AB8),
        lightContainer = Color(0xFFDFE5FF),
        lightOnContainer = Color(0xFF182366),
        darkTag = Color(0xFF84B59F),
        lightTag = Color(0xFF3C7A5E)
    ),
    PLUM(
        label = "Rose",
        darkAccent = Color(0xFFEB94B4),
        darkContainer = Color(0xFF422430),
        darkOnContainer = Color(0xFFFAD4E2),
        lightAccent = Color(0xFFAD3964),
        lightLink = Color(0xFFA3335D),
        lightContainer = Color(0xFFF7DAE4),
        lightOnContainer = Color(0xFF591630),
        darkTag = Color(0xFF84B59F),
        lightTag = Color(0xFF3C7A5E)
    ),
    MONOCHROME(
        label = "Mono",
        darkAccent = Color(0xFFF2EFE9),
        darkContainer = Color(0xFF2E2C28),
        darkOnContainer = Color(0xFFF2EFE9),
        lightAccent = Color(0xFF111111),
        lightLink = Color(0xFF111111),
        lightContainer = Color(0xFFE6E3DC),
        lightOnContainer = Color(0xFF1B1916),
        darkTag = Color(0xFFB8B4AC),
        lightTag = Color(0xFF4A4844)
    )
}

@Immutable
data class PithColors(
    val isDark: Boolean,
    val surface: Color,
    val surfaceContainerLow: Color,
    val surfaceContainer: Color,
    val surfaceContainerHigh: Color,
    val surfaceContainerHighest: Color,
    val outlineVariant: Color,
    val guide: Color,
    val dockBackground: Color,
    val dockBorder: Color,
    val textStrong: Color,
    val textPrimary: Color,
    val textBody: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    val bullet: Color,
    val accent: Color,
    val accentContainer: Color,
    val onAccentContainer: Color,
    val link: Color,
    val tag: Color,
    val codeBg: Color,
    val codeText: Color,
    val done: Color,
    val danger: Color
)

fun pithColorsFor(
    dark: Boolean,
    surfaceStyle: SurfaceStyle,
    accent: AccentPalette
): PithColors {
    val surface: Color
    val containerLow: Color
    val container: Color
    val containerHigh: Color
    val containerHighest: Color
    val outlineVariant: Color
    val guide: Color
    val codeBg: Color
    val dockBg: Color
    val dockBorder: Color

    when {
        dark && surfaceStyle == SurfaceStyle.WARM -> {
            surface = Color(0xFF181715)
            containerLow = Color(0xFF131210)
            container = Color(0xFF201E1B)
            containerHigh = Color(0xFF292622)
            containerHighest = Color(0xFF33302B)
            outlineVariant = Color(0xFF2B2824)
            guide = Color(0xFF292723)
            codeBg = Color(0xFF23211D)
            dockBg = Color(0xEB1F1D1A)
            dockBorder = Color(0x14FFF5E6)
        }
        dark -> {
            surface = Color(0xFF0A0A0A)
            containerLow = Color(0xFF000000)
            container = Color(0xFF141414)
            containerHigh = Color(0xFF1E1E1E)
            containerHighest = Color(0xFF282828)
            outlineVariant = Color(0xFF222222)
            guide = Color(0xFF222222)
            codeBg = Color(0xFF111111)
            dockBg = Color(0xEB161616)
            dockBorder = Color(0x16FFFFFF)
        }
        surfaceStyle == SurfaceStyle.WARM -> {
            surface = Color(0xFFFBFAF7)
            containerLow = Color(0xFFF3F1EC)
            container = Color(0xFFEFECE6)
            containerHigh = Color(0xFFE8E4DC)
            containerHighest = Color(0xFFDFDAD0)
            outlineVariant = Color(0xFFE7E3DB)
            guide = Color(0xFFE6E2DA)
            codeBg = Color(0xFFF1EEE8)
            dockBg = Color(0xEBF6F4EF)
            dockBorder = Color(0x141B1916)
        }
        else -> {
            surface = Color(0xFFFFFFFF)
            containerLow = Color(0xFFF5F5F5)
            container = Color(0xFFF1F1F1)
            containerHigh = Color(0xFFE8E8E8)
            containerHighest = Color(0xFFDFDFDF)
            outlineVariant = Color(0xFFE5E5E5)
            guide = Color(0xFFE5E5E5)
            codeBg = Color(0xFFF4F4F4)
            dockBg = Color(0xEBF8F8F8)
            dockBorder = Color(0x14000000)
        }
    }

    return PithColors(
        isDark = dark,
        surface = surface,
        surfaceContainerLow = containerLow,
        surfaceContainer = container,
        surfaceContainerHigh = containerHigh,
        surfaceContainerHighest = containerHighest,
        outlineVariant = outlineVariant,
        guide = guide,
        dockBackground = dockBg,
        dockBorder = dockBorder,
        textStrong = if (dark) Color(0xFFF2EFE9) else Color(0xFF1B1916),
        textPrimary = if (dark) Color(0xFFDDD9D0) else Color(0xFF2A2723),
        textBody = if (dark) Color(0xFFC7C2B8) else Color(0xFF3B3731),
        textSecondary = if (dark) Color(0xFFA6A096) else Color(0xFF57524A),
        textTertiary = if (dark) Color(0xFF878177) else Color(0xFF706A61),
        bullet = if (dark) Color(0xFF6B665D) else Color(0xFF8F897F),
        accent = if (dark) accent.darkAccent else accent.lightAccent,
        accentContainer = if (dark) accent.darkContainer else accent.lightContainer,
        onAccentContainer = if (dark) accent.darkOnContainer else accent.lightOnContainer,
        link = if (dark) accent.darkAccent else accent.lightLink,
        tag = if (dark) accent.darkTag else accent.lightTag,
        codeBg = codeBg,
        codeText = if (dark) Color(0xFFD6B89A) else Color(0xFF8A5528),
        done = if (dark) Color(0xFF73AD8F) else Color(0xFF2E7352),
        danger = if (dark) Color(0xFFD96B6B) else Color(0xFFBF4540)
    )
}

val InterFontFamily = FontFamily(
    Font(R.font.inter, FontWeight.Normal),
    Font(R.font.inter, FontWeight.Medium),
    Font(R.font.inter, FontWeight.SemiBold),
    Font(R.font.inter, FontWeight.Bold),
    Font(R.font.inter_italic, FontWeight.Normal, FontStyle.Italic)
)

val JetBrainsMonoFamily = FontFamily(
    Font(R.font.jetbrains_mono, FontWeight.Normal),
    Font(R.font.jetbrains_mono, FontWeight.Medium)
)

val PithLineHeightStyle = LineHeightStyle(
    alignment = LineHeightStyle.Alignment.Center,
    trim = LineHeightStyle.Trim.None
)

val PithPlatformTextStyle = PlatformTextStyle(includeFontPadding = false)

val PithTypography = Typography(
    headlineMedium = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.SemiBold,
        fontSize = 28.sp,
        lineHeight = 33.sp,
        letterSpacing = (-0.5).sp,
        platformStyle = PithPlatformTextStyle,
        lineHeightStyle = PithLineHeightStyle
    ),
    titleLarge = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.SemiBold,
        fontSize = 20.sp,
        lineHeight = 26.sp,
        letterSpacing = (-0.3).sp,
        platformStyle = PithPlatformTextStyle,
        lineHeightStyle = PithLineHeightStyle
    ),
    titleMedium = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.SemiBold,
        fontSize = 16.sp,
        lineHeight = 22.sp,
        letterSpacing = (-0.15).sp,
        platformStyle = PithPlatformTextStyle,
        lineHeightStyle = PithLineHeightStyle
    ),
    bodyLarge = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.Normal,
        fontSize = 15.5.sp,
        lineHeight = 24.sp,
        platformStyle = PithPlatformTextStyle,
        lineHeightStyle = PithLineHeightStyle
    ),
    bodyMedium = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.Normal,
        fontSize = 14.sp,
        lineHeight = 20.sp
    ),
    labelLarge = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.Medium,
        fontSize = 13.5.sp,
        lineHeight = 18.sp
    ),
    labelMedium = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.Medium,
        fontSize = 12.sp,
        lineHeight = 16.sp
    ),
    labelSmall = TextStyle(
        fontFamily = InterFontFamily,
        fontWeight = FontWeight.Medium,
        fontSize = 11.sp,
        lineHeight = 14.sp
    )
)

val LocalPithColors = staticCompositionLocalOf {
    pithColorsFor(dark = true, surfaceStyle = SurfaceStyle.WARM, accent = AccentPalette.AMBER)
}

object PithTheme {
    val colors: PithColors
        @Composable
        get() = LocalPithColors.current
}

@Composable
fun PithTheme(
    themeMode: ThemeMode = ThemeMode.SYSTEM,
    surfaceStyle: SurfaceStyle = SurfaceStyle.WARM,
    accent: AccentPalette = AccentPalette.AMBER,
    content: @Composable () -> Unit
) {
    val isDark = when (themeMode) {
        ThemeMode.SYSTEM -> isSystemInDarkTheme()
        ThemeMode.LIGHT -> false
        ThemeMode.DARK -> true
    }
    val colors = pithColorsFor(isDark, surfaceStyle, accent)
    val m3Scheme = if (isDark) {
        darkColorScheme(
            primary = colors.accent,
            onPrimary = colors.surface,
            primaryContainer = colors.accentContainer,
            onPrimaryContainer = colors.onAccentContainer,
            background = colors.surface,
            onBackground = colors.textPrimary,
            surface = colors.surface,
            onSurface = colors.textStrong,
            surfaceVariant = colors.surfaceContainer,
            onSurfaceVariant = colors.textSecondary,
            surfaceContainerLow = colors.surfaceContainerLow,
            surfaceContainer = colors.surfaceContainer,
            surfaceContainerHigh = colors.surfaceContainerHigh,
            surfaceContainerHighest = colors.surfaceContainerHighest,
            outlineVariant = colors.outlineVariant,
            error = colors.danger
        )
    } else {
        lightColorScheme(
            primary = colors.accent,
            onPrimary = colors.surface,
            primaryContainer = colors.accentContainer,
            onPrimaryContainer = colors.onAccentContainer,
            background = colors.surface,
            onBackground = colors.textPrimary,
            surface = colors.surface,
            onSurface = colors.textStrong,
            surfaceVariant = colors.surfaceContainer,
            onSurfaceVariant = colors.textSecondary,
            surfaceContainerLow = colors.surfaceContainerLow,
            surfaceContainer = colors.surfaceContainer,
            surfaceContainerHigh = colors.surfaceContainerHigh,
            surfaceContainerHighest = colors.surfaceContainerHighest,
            outlineVariant = colors.outlineVariant,
            error = colors.danger
        )
    }

    CompositionLocalProvider(LocalPithColors provides colors) {
        MaterialTheme(
            colorScheme = m3Scheme,
            typography = PithTypography,
            content = content
        )
    }
}
