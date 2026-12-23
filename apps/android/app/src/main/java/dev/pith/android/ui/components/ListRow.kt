package dev.pith.android.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.JetBrainsMonoFamily
import dev.pith.android.theme.PithTheme

object ListRowMetrics {
    val MinHeight = 44.dp
    val Bleed = 12.dp
    val Gutter = 20.dp
    val IconColumn = 16.dp
    val IconGap = 12.dp
    val Radius = 7.dp
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ListRow(
    title: AnnotatedString,
    modifier: Modifier = Modifier,
    meta: String? = null,
    metaMono: Boolean = false,
    struck: Boolean = false,
    leading: @Composable () -> Unit = {},
    trailing: (@Composable () -> Unit)? = null,
    onLongClick: (() -> Unit)? = null,
    onClick: (() -> Unit)? = null
) {
    val colors = PithTheme.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = ListRowMetrics.Gutter - ListRowMetrics.Bleed)
            .clip(RoundedCornerShape(ListRowMetrics.Radius))
            .then(
                if (onClick != null || onLongClick != null) {
                    Modifier.combinedClickable(onClick = onClick ?: {}, onLongClick = onLongClick)
                } else {
                    Modifier
                }
            )
            .heightIn(min = ListRowMetrics.MinHeight)
            .padding(horizontal = ListRowMetrics.Bleed, vertical = 10.dp),
        verticalAlignment = Alignment.Top
    ) {
        Box(modifier = Modifier.size(width = ListRowMetrics.IconColumn, height = 24.dp), contentAlignment = Alignment.Center) {
            leading()
        }
        Spacer(modifier = Modifier.width(ListRowMetrics.IconGap))
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = title,
                fontFamily = InterFontFamily,
                fontSize = 15.sp,
                lineHeight = 24.sp,
                color = if (struck) colors.textTertiary else colors.textPrimary,
                textDecoration = if (struck) TextDecoration.LineThrough else TextDecoration.None,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            if (!meta.isNullOrEmpty()) {
                Text(
                    text = meta,
                    fontFamily = if (metaMono) JetBrainsMonoFamily else InterFontFamily,
                    fontSize = 12.sp,
                    lineHeight = 16.sp,
                    color = colors.textTertiary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
        if (trailing != null) {
            Spacer(modifier = Modifier.width(12.dp))
            Box(modifier = Modifier.heightIn(min = 24.dp), contentAlignment = Alignment.Center) { trailing() }
        }
    }
}

@Composable
fun SectionLabel(text: String, modifier: Modifier = Modifier, trailing: (@Composable () -> Unit)? = null) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = ListRowMetrics.Gutter, end = ListRowMetrics.Gutter, top = 16.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        Text(
            text = text,
            fontFamily = InterFontFamily,
            fontSize = 11.sp,
            fontWeight = FontWeight.Medium,
            color = PithTheme.colors.textTertiary
        )
        trailing?.invoke()
    }
}

@Composable
fun RowMeta(text: String, isAccent: Boolean = false) {
    Text(
        text = text,
        fontFamily = InterFontFamily,
        fontSize = 12.sp,
        color = if (isAccent) PithTheme.colors.accent else PithTheme.colors.textTertiary,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis
    )
}
