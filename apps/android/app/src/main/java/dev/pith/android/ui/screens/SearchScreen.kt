package dev.pith.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.JournalEditorialIcon
import dev.pith.android.icons.LibraryEditorialIcon
import dev.pith.android.icons.SearchEditorialIcon
import dev.pith.android.model.PageSummaryUi
import dev.pith.android.model.SearchHitKind
import dev.pith.android.model.SearchHitUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme

@Composable
fun SearchScreen(
    query: String,
    autoFocusToken: Int,
    results: List<SearchHitUi>,
    recentPages: List<PageSummaryUi>,
    onQueryChange: (String) -> Unit,
    onOpenPage: (String) -> Unit,
    onCreatePage: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val focusRequester = remember { FocusRequester() }

    LaunchedEffect(autoFocusToken) {
        if (autoFocusToken > 0) {
            runCatching { focusRequester.requestFocus() }
        }
    }

    Column(modifier = modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 6.dp)
                .height(48.dp)
                .clip(CircleShape)
                .background(colors.surfaceContainer)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            SearchEditorialIcon(active = false, tint = colors.textTertiary, size = 18.dp)
            Spacer(modifier = Modifier.width(12.dp))
            Box(modifier = Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text(
                        text = "Pages, blocks, #tags…",
                        fontFamily = InterFontFamily,
                        fontSize = 15.5.sp,
                        color = colors.textTertiary
                    )
                }
                BasicTextField(
                    value = query,
                    onValueChange = onQueryChange,
                    singleLine = true,
                    textStyle = TextStyle(
                        fontFamily = InterFontFamily,
                        fontSize = 15.5.sp,
                        color = colors.textStrong
                    ),
                    cursorBrush = SolidColor(colors.accent),
                    modifier = Modifier
                        .fillMaxWidth()
                        .focusRequester(focusRequester)
                )
            }
            if (query.isNotEmpty()) {
                Text(
                    text = "×",
                    fontSize = 20.sp,
                    color = colors.textSecondary,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { onQueryChange("") }
                        .padding(horizontal = 6.dp)
                )
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 132.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp)
        ) {
            if (query.isBlank()) {
                item(key = "recent-label") {
                    Text(
                        text = "Recent",
                        fontFamily = InterFontFamily,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.textTertiary,
                        modifier = Modifier.padding(top = 6.dp, bottom = 6.dp)
                    )
                }
                items(recentPages.take(12), key = { it.id }) { page ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable { onOpenPage(page.id) }
                            .padding(horizontal = 8.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        if (page.isJournal) {
                            JournalEditorialIcon(active = false, tint = colors.textTertiary, size = 16.dp)
                        } else {
                            LibraryEditorialIcon(active = false, tint = colors.textTertiary, size = 16.dp)
                        }
                        Spacer(modifier = Modifier.width(12.dp))
                        Text(
                            text = page.title,
                            fontFamily = InterFontFamily,
                            fontSize = 15.sp,
                            color = colors.textStrong,
                            modifier = Modifier.weight(1f)
                        )
                    }
                }
            } else {
                items(results, key = { it.id }) { hit ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable { onOpenPage(hit.pageId) }
                            .padding(horizontal = 8.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.Top
                    ) {
                        Box(
                            modifier = Modifier
                                .padding(top = 3.dp)
                                .size(18.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            when (hit.kind) {
                                SearchHitKind.PAGE -> LibraryEditorialIcon(active = false, tint = colors.textTertiary, size = 15.dp)
                                SearchHitKind.JOURNAL -> JournalEditorialIcon(active = false, tint = colors.textTertiary, size = 15.dp)
                                SearchHitKind.BLOCK -> Box(
                                    modifier = Modifier
                                        .size(5.dp)
                                        .clip(CircleShape)
                                        .background(colors.bullet)
                                )
                            }
                        }
                        Spacer(modifier = Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = buildAnnotatedString {
                                    hit.segments.forEach { seg ->
                                        if (seg.highlighted) {
                                            withStyle(SpanStyle(color = colors.accent, fontWeight = FontWeight.SemiBold)) {
                                                append(seg.text)
                                            }
                                        } else {
                                            append(seg.text)
                                        }
                                    }
                                },
                                fontFamily = InterFontFamily,
                                fontSize = 15.sp,
                                lineHeight = 21.sp,
                                color = colors.textPrimary
                            )
                            if (hit.subtitle.isNotEmpty()) {
                                Text(
                                    text = hit.subtitle,
                                    fontFamily = InterFontFamily,
                                    fontSize = 12.sp,
                                    color = colors.textTertiary,
                                    modifier = Modifier.padding(top = 2.dp)
                                )
                            }
                        }
                    }
                }

                item(key = "create-page") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable { onCreatePage(query.trim()) }
                            .padding(horizontal = 8.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "Create \"${query.trim()}\"",
                            fontFamily = InterFontFamily,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.accent
                        )
                    }
                }
            }
        }
    }
}
