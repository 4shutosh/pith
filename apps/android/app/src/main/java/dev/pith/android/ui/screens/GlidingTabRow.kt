package dev.pith.android.ui.screens

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import kotlin.math.roundToInt

@Composable
fun GlidingTabRow(
    tabs: List<String>,
    selectedIndex: Int,
    onSelectIndex: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val density = LocalDensity.current
    val bounds = remember { mutableStateMapOf<Int, Pair<Float, Float>>() }
    val active = bounds[selectedIndex]

    val indicatorX by animateFloatAsState(
        targetValue = active?.first ?: 0f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = 420f),
        label = "tabIndX"
    )
    val indicatorW by animateDpAsState(
        targetValue = with(density) { (active?.second ?: 0f).toDp() },
        animationSpec = spring(dampingRatio = 0.78f, stiffness = 420f),
        label = "tabIndW"
    )

    Column(modifier = modifier.fillMaxWidth()) {
        Box(modifier = Modifier.fillMaxWidth()) {
            Row(horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                tabs.forEachIndexed { idx, title ->
                    val isSelected = idx == selectedIndex
                    Text(
                        text = title,
                        fontFamily = InterFontFamily,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = if (isSelected) colors.textStrong else colors.textTertiary,
                        modifier = Modifier
                            .onGloballyPositioned { coords ->
                                bounds[idx] = coords.positionInParent().x to coords.size.width.toFloat()
                            }
                            .clickable { onSelectIndex(idx) }
                            .padding(top = 6.dp, bottom = 11.dp)
                    )
                }
            }

            if (active != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .offset { IntOffset(indicatorX.roundToInt(), 0) }
                        .width(indicatorW)
                        .height(2.5.dp)
                        .clip(RoundedCornerShape(topStart = 3.dp, topEnd = 3.dp))
                        .background(colors.accent)
                )
            }
        }
        HorizontalDivider(color = colors.outlineVariant, thickness = 1.dp)
    }
}
