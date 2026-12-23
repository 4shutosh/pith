package dev.pith.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.LineIcons
import dev.pith.android.model.PageSummaryUi
import dev.pith.android.model.SearchHitKind
import dev.pith.android.model.SearchHitUi
import dev.pith.android.model.TrackedTagUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.ListRow
import dev.pith.android.ui.components.ListRowMetrics
import dev.pith.android.ui.components.RowMeta
import dev.pith.android.ui.components.SectionLabel
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

private const val RECENT_PAGES = 4
private val dateHitFormat = DateTimeFormatter.ofPattern("EEEE, MMMM d", Locale.US)

class FindActions(
    val onQueryChange: (String) -> Unit,
    val onOpenPage: (String) -> Unit,
    val onOpenTag: (String) -> Unit,
    val onOpenDate: (LocalDate) -> Unit,
    val onCreatePage: (String) -> Unit
)

@Composable
fun FindScreen(
    query: String,
    date: LocalDate?,
    results: List<SearchHitUi>,
    pages: List<PageSummaryUi>,
    trackedTags: List<TrackedTagUi>,
    actions: FindActions,
    modifier: Modifier = Modifier
) {
    Column(modifier = modifier.fillMaxSize()) {
        FindField(query = query, onQueryChange = actions.onQueryChange)
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = 120.dp)
        ) {
            if (query.isBlank()) browse(pages, trackedTags, actions) else results(query, date, results, actions)
        }
    }
}

private fun LazyListScope.browse(pages: List<PageSummaryUi>, trackedTags: List<TrackedTagUi>, actions: FindActions) {
    val named = pages.filter { !it.isJournal }
    val recent = named.sortedByDescending { it.updatedAt }.take(RECENT_PAGES)
    val favorites = named.filter { it.favorite }
    if (recent.isNotEmpty()) {
        item(key = "recent") { SectionLabel("Recent") }
        items(recent, key = { "recent-${it.id}" }) { page -> PageRow(page, showCount = false, onOpen = actions.onOpenPage) }
    }
    if (favorites.isNotEmpty()) {
        item(key = "favorites") { SectionLabel("Favorites") }
        items(favorites, key = { "fav-${it.id}" }) { page -> PageRow(page, showCount = false, onOpen = actions.onOpenPage) }
    }
    if (named.isNotEmpty()) {
        item(key = "pages") { SectionLabel("Pages") }
        items(named.sortedBy { it.title.lowercase(Locale.US) }, key = { "page-${it.id}" }) { page ->
            PageRow(page, showCount = true, onOpen = actions.onOpenPage)
        }
    }
    if (trackedTags.isNotEmpty()) {
        item(key = "tags") { SectionLabel("Tags") }
        items(trackedTags, key = { "tag-${it.pageId}" }) { tag ->
            ListRow(
                title = AnnotatedString(tag.name),
                leading = { RowIcon(LineIcons.Hash) },
                trailing = if (tag.openCount > 0) {
                    { RowMeta("${tag.openCount} open", isAccent = tag.doingCount > 0) }
                } else {
                    null
                },
                onClick = { actions.onOpenTag(tag.name) }
            )
        }
    }
}

private fun LazyListScope.results(query: String, date: LocalDate?, results: List<SearchHitUi>, actions: FindActions) {
    val count = results.size + (if (date != null) 1 else 0)
    item(key = "count") { SectionLabel(if (count == 0) "No results" else if (count == 1) "1 result" else "$count results") }
    if (date != null) {
        item(key = "date") {
            ListRow(
                title = strong(date.format(dateHitFormat)),
                meta = "Journal",
                leading = { RowIcon(LineIcons.Journal) },
                onClick = { actions.onOpenDate(date) }
            )
        }
    }
    items(results, key = { it.id }) { hit ->
        ListRow(
            title = highlighted(hit),
            meta = hit.subtitle.ifEmpty { if (hit.kind == SearchHitKind.JOURNAL) "Journal" else null },
            leading = {
                when (hit.kind) {
                    SearchHitKind.PAGE -> RowIcon(LineIcons.Page)
                    SearchHitKind.JOURNAL -> RowIcon(LineIcons.Journal)
                    SearchHitKind.BLOCK -> Box(
                        modifier = Modifier
                            .size(5.dp)
                            .clip(CircleShape)
                            .background(PithTheme.colors.bullet)
                    )
                }
            },
            onClick = { actions.onOpenPage(hit.pageId) }
        )
    }
    item(key = "create") {
        val title = query.trim().removePrefix("#")
        ListRow(
            title = buildAnnotatedString {
                append("Create page ")
                withStyle(SpanStyle(color = PithTheme.colors.textStrong, fontWeight = FontWeight.SemiBold)) { append(title) }
            },
            leading = { RowIcon(LineIcons.Plus) },
            onClick = { actions.onCreatePage(title) }
        )
    }
}

@Composable
private fun PageRow(page: PageSummaryUi, showCount: Boolean, onOpen: (String) -> Unit) {
    ListRow(
        title = AnnotatedString(page.title),
        leading = { RowIcon(LineIcons.Page) },
        trailing = if (showCount) {
            { RowMeta(page.blockCount.toString()) }
        } else {
            null
        },
        onClick = { onOpen(page.id) }
    )
}

@Composable
private fun RowIcon(icon: ImageVector) {
    Icon(imageVector = icon, contentDescription = null, tint = PithTheme.colors.textTertiary, modifier = Modifier.size(16.dp))
}

@Composable
private fun strong(text: String): AnnotatedString = buildAnnotatedString {
    withStyle(SpanStyle(color = PithTheme.colors.textStrong, fontWeight = FontWeight.SemiBold)) { append(text) }
}

@Composable
private fun highlighted(hit: SearchHitUi): AnnotatedString {
    val strongColor = PithTheme.colors.textStrong
    return remember(hit, strongColor) {
        buildAnnotatedString {
            hit.segments.forEach { segment ->
                if (segment.highlighted) {
                    withStyle(SpanStyle(color = strongColor, fontWeight = FontWeight.SemiBold)) { append(segment.text) }
                } else {
                    append(segment.text)
                }
            }
        }
    }
}

@Composable
private fun FindField(query: String, onQueryChange: (String) -> Unit) {
    val colors = PithTheme.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = ListRowMetrics.Gutter - ListRowMetrics.Bleed)
            .height(ListRowMetrics.MinHeight)
            .clip(RoundedCornerShape(ListRowMetrics.Radius))
            .background(colors.surfaceContainer)
            .padding(start = ListRowMetrics.Bleed, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(ListRowMetrics.IconGap)
    ) {
        Box(modifier = Modifier.size(ListRowMetrics.IconColumn), contentAlignment = Alignment.Center) { RowIcon(LineIcons.Search) }
        Box(modifier = Modifier.weight(1f)) {
            if (query.isEmpty()) {
                Text("Pages, blocks, #tags, dates", fontFamily = InterFontFamily, fontSize = 15.sp, color = colors.textTertiary)
            }
            BasicTextField(
                value = query,
                onValueChange = onQueryChange,
                singleLine = true,
                textStyle = TextStyle(fontFamily = InterFontFamily, fontSize = 15.sp, color = colors.textStrong),
                cursorBrush = SolidColor(colors.accent),
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (query.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(CircleShape)
                    .clickable(onClickLabel = "Clear") { onQueryChange("") },
                contentAlignment = Alignment.Center
            ) {
                Icon(LineIcons.Close, contentDescription = "Clear", tint = colors.textTertiary, modifier = Modifier.size(18.dp))
            }
        }
    }
}

