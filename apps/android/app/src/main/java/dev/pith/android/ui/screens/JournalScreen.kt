package dev.pith.android.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.JournalSectionUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.BlockRow

@Composable
fun JournalScreen(
    sections: List<JournalSectionUi>,
    focusedBlockId: String?,
    isEditingMode: Boolean,
    jumpIso: String?,
    jumpToken: Int,
    onTapReadMode: () -> Unit,
    onDoubleTapBlock: (BlockRowUi) -> Unit,
    onFocusBlock: (BlockRowUi) -> Unit,
    onTextChange: (BlockRowUi, String, Int) -> Unit,
    onSplitBlock: (BlockRowUi, Int) -> Unit,
    onToggleCollapse: (BlockRowUi) -> Unit,
    onZoomBlock: (BlockRowUi) -> Unit,
    onTaskMarkClick: (BlockRowUi) -> Unit,
    onLinkClick: (String) -> Unit,
    onTagClick: (String) -> Unit,
    onAppendToday: () -> Unit,
    onVisibleSectionChanged: (JournalSectionUi) -> Unit = {},
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val listState = rememberLazyListState()

    val sectionStartIndices = remember(sections) {
        val starts = IntArray(sections.size)
        var idx = 0
        sections.forEachIndexed { sectionIndex, section ->
            starts[sectionIndex] = idx
            if (sectionIndex > 0) idx += 1
            if (section.isToday && section.blocks.isEmpty()) idx += 1
            idx += section.blocks.size
            if (section.isToday) idx += 1
        }
        starts
    }

    val visibleSectionIndex by remember(sectionStartIndices) {
        derivedStateOf {
            val firstIdx = listState.firstVisibleItemIndex
            var current = 0
            for (i in sectionStartIndices.indices) {
                if (firstIdx >= sectionStartIndices[i]) {
                    current = i
                } else {
                    break
                }
            }
            current
        }
    }

    LaunchedEffect(jumpToken) {
        val target = sections.indexOfFirst { it.dateIso == jumpIso }
        if (jumpToken > 0 && target >= 0) listState.animateScrollToItem(sectionStartIndices[target])
    }

    LaunchedEffect(visibleSectionIndex, sections) {
        sections.getOrNull(visibleSectionIndex)?.let(onVisibleSectionChanged)
    }

    LazyColumn(
        state = listState,
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 136.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        sections.forEachIndexed { sectionIndex, section ->
            if (sectionIndex > 0) {
                item(key = "sep-${section.dateIso}") {
                    HorizontalDivider(
                        color = colors.outlineVariant.copy(alpha = 0.7f),
                        modifier = Modifier.padding(top = 24.dp, bottom = 18.dp)
                    )
                    Column(modifier = Modifier.padding(start = 4.dp, bottom = 10.dp)) {
                        Text(
                            text = section.title,
                            fontFamily = InterFontFamily,
                            fontSize = 20.sp,
                            lineHeight = 26.sp,
                            fontWeight = FontWeight.SemiBold,
                            letterSpacing = (-0.3).sp,
                            color = colors.textStrong
                        )
                        if (section.subtitle.isNotEmpty()) {
                            Text(
                                text = section.subtitle,
                                fontFamily = InterFontFamily,
                                fontSize = 13.sp,
                                lineHeight = 18.sp,
                                color = colors.textTertiary
                            )
                        }
                    }
                }
            }

            if (section.isToday && section.blocks.isEmpty()) {
                item(key = "empty-today") {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onAppendToday)
                            .padding(start = 32.dp, top = 12.dp, bottom = 12.dp)
                    ) {
                        Text(
                            text = "Tap to write",
                            fontFamily = InterFontFamily,
                            fontSize = 15.sp,
                            color = colors.textTertiary
                        )
                    }
                }
            }

            items(section.blocks, key = { it.id }) { block ->
                BlockRow(
                    block = block,
                    isFocused = focusedBlockId == block.id,
                    isEditingMode = isEditingMode,
                    onTapReadMode = onTapReadMode,
                    onDoubleTapToEdit = { onDoubleTapBlock(block) },
                    onFocusBlock = { onFocusBlock(block) },
                    onTextChange = { text, caret -> onTextChange(block, text, caret) },
                    onSplitBlock = { caret -> onSplitBlock(block, caret) },
                    onToggleCollapse = { onToggleCollapse(block) },
                    onZoomBlock = { onZoomBlock(block) },
                    onTaskMarkClick = { onTaskMarkClick(block) },
                    onLinkClick = onLinkClick,
                    onTagClick = onTagClick
                )
            }

            if (section.isToday) {
                item(key = "today-append-space") {
                    Spacer(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(52.dp)
                            .clickable(enabled = isEditingMode, onClick = onAppendToday)
                    )
                }
            }
        }
    }
}
