package dev.pith.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.OpenPageUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.BlockRow

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PageScreen(
    page: OpenPageUi,
    focusedBlockId: String?,
    isEditingMode: Boolean,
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
    onOpenPageId: (String) -> Unit,
    onAppendBlock: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 136.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        item(key = "page-header") {
            Column(modifier = Modifier.padding(start = 4.dp, end = 4.dp, bottom = 16.dp)) {
                Text(
                    text = page.zoomTitle ?: page.title,
                    fontFamily = InterFontFamily,
                    fontSize = if (page.zoomBlockId != null) 22.sp else 26.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = (-0.4).sp,
                    lineHeight = 31.sp,
                    color = colors.textStrong
                )
                Text(
                    text = if (page.zoomBlockId != null) "Zoomed block" else page.subtitle,
                    fontFamily = InterFontFamily,
                    fontSize = 13.sp,
                    color = colors.textTertiary,
                    modifier = Modifier.padding(top = 3.dp)
                )
            }
        }

        if (page.zoomBlockId == null && page.properties.isNotEmpty()) {
            item(key = "page-props") {
                FlowRow(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    page.properties.forEach { prop ->
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.surfaceContainer)
                                .padding(horizontal = 10.dp, vertical = 5.dp)
                        ) {
                            Text(
                                text = buildAnnotatedString {
                                    withStyle(SpanStyle(color = colors.textTertiary)) {
                                        append("${prop.key}:: ")
                                    }
                                    withStyle(SpanStyle(color = colors.textStrong, fontWeight = FontWeight.Medium)) {
                                        append(prop.value)
                                    }
                                },
                                fontFamily = InterFontFamily,
                                fontSize = 12.sp
                            )
                        }
                    }
                }
            }
        }

        if (page.documentMode && page.zoomBlockId == null && page.documentText != null) {
            item(key = "doc-prose") {
                Text(
                    text = page.documentText,
                    fontFamily = InterFontFamily,
                    fontSize = 15.5.sp,
                    lineHeight = 26.sp,
                    color = colors.textPrimary,
                    modifier = Modifier.fillMaxWidth()
                )
            }
        } else {
            if (page.blocks.isEmpty()) {
                item(key = "page-empty-hint") {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onAppendBlock)
                            .padding(horizontal = 4.dp, vertical = 14.dp)
                    ) {
                        Text(
                            text = if (page.zoomBlockId != null) {
                                "Tap here to add notes under this block…"
                            } else {
                                "Tap here to start writing…"
                            },
                            fontFamily = InterFontFamily,
                            fontSize = 15.sp,
                            color = colors.textTertiary
                        )
                    }
                }
            }

            items(page.blocks, key = { it.id }) { block ->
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

            item(key = "page-append-space") {
                Spacer(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(48.dp)
                        .clickable(enabled = isEditingMode, onClick = onAppendBlock)
                )
            }
        }

        if (page.zoomBlockId == null && page.linkedRefs.isNotEmpty()) {
            item(key = "refs-label") {
                Text(
                    text = "Linked references · ${page.linkedRefs.size}",
                    fontFamily = InterFontFamily,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    color = colors.textTertiary,
                    modifier = Modifier.padding(top = 24.dp, bottom = 10.dp)
                )
            }

            items(page.linkedRefs, key = { it.blockId }) { ref ->
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 10.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.surfaceContainer)
                        .clickable { onOpenPageId(ref.sourcePageId) }
                        .padding(horizontal = 16.dp, vertical = 14.dp)
                ) {
                    Text(
                        text = ref.sourcePageTitle,
                        fontFamily = InterFontFamily,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textStrong,
                        modifier = Modifier.padding(bottom = 4.dp)
                    )
                    Text(
                        text = ref.snippet,
                        fontFamily = InterFontFamily,
                        fontSize = 14.sp,
                        lineHeight = 21.sp,
                        color = colors.textSecondary
                    )
                }
            }
        }
    }
}
