package dev.pith.android.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme

private val BadgePalettes = AccentPalette.entries.filter { it != AccentPalette.MONOCHROME }
private const val BADGE_TEXT_RATIO = 0.46f

fun treeBadgeColors(index: Int, isDark: Boolean): Pair<Color, Color> {
    val palette = BadgePalettes[index.mod(BadgePalettes.size)]
    return if (isDark) palette.darkContainer to palette.darkOnContainer else palette.lightContainer to palette.lightOnContainer
}

@Composable
fun TreeBadge(initial: String, index: Int, size: Dp = 32.dp, modifier: Modifier = Modifier) {
    val (background, content) = treeBadgeColors(index, PithTheme.colors.isDark)
    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(background),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = initial,
            fontFamily = InterFontFamily,
            fontWeight = FontWeight.SemiBold,
            fontSize = (size.value * BADGE_TEXT_RATIO).sp,
            color = content
        )
    }
}
