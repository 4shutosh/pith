package dev.pith.android.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.ClickableText
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.RunStyleUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.JetBrainsMonoFamily
import dev.pith.android.theme.PithColors
import dev.pith.android.theme.PithLineHeightStyle
import dev.pith.android.theme.PithPlatformTextStyle
import dev.pith.android.theme.PithTheme

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun BlockRow(
    block: BlockRowUi,
    isFocused: Boolean,
    isEditingMode: Boolean,
    onTapReadMode: () -> Unit,
    onDoubleTapToEdit: () -> Unit,
    onFocusBlock: () -> Unit,
    onTextChange: (String, Int) -> Unit,
    onSplitBlock: (Int) -> Unit,
    onToggleCollapse: () -> Unit,
    onZoomBlock: () -> Unit,
    onTaskMarkClick: () -> Unit,
    onLinkClick: (String) -> Unit,
    onTagClick: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val rowBg = if (isFocused) colors.surfaceContainer else colors.surface.copy(alpha = 0f)
    val collapsedScale by animateFloatAsState(
        targetValue = if (block.collapsed && block.hasChildren) 1.25f else 1f,
        animationSpec = spring(dampingRatio = 0.65f, stiffness = 420f),
        label = "bulletScale"
    )

    Row(
        modifier = modifier
            .fillMaxWidth()
            .height(IntrinsicSize.Min)
            .clip(RoundedCornerShape(10.dp))
            .background(rowBg)
            .padding(horizontal = 4.dp, vertical = 4.dp),
        verticalAlignment = Alignment.Top
    ) {
        if (block.depth > 0) {
            Row(modifier = Modifier.fillMaxHeight()) {
                repeat(block.depth.coerceAtMost(8)) {
                    Box(
                        modifier = Modifier
                            .width(20.dp)
                            .fillMaxHeight(),
                        contentAlignment = Alignment.Center
                    ) {
                        Box(
                            modifier = Modifier
                                .width(1.dp)
                                .fillMaxHeight()
                                .background(colors.guide)
                        )
                    }
                }
            }
        }

        Box(
            modifier = Modifier
                .width(20.dp)
                .height(24.dp)
                .clip(CircleShape)
                .combinedClickable(
                    onClick = {
                        when {
                            block.taskState != null -> onTaskMarkClick()
                            block.hasChildren -> onToggleCollapse()
                            else -> onZoomBlock()
                        }
                    },
                    onLongClick = {
                        if (block.taskState == null) onZoomBlock()
                    },
                    onDoubleClick = {
                        if (block.taskState == null) onZoomBlock()
                    }
                ),
            contentAlignment = Alignment.Center
        ) {
            if (block.taskState != null) {
                TaskMark(
                    state = block.taskState,
                    progress = block.taskProgress,
                    size = 16.dp
                )
            } else {
                val showHalo = block.collapsed && block.hasChildren
                if (showHalo) {
                    Box(
                        modifier = Modifier
                            .size(13.dp)
                            .clip(CircleShape)
                            .background(colors.surfaceContainerHigh)
                    )
                }
                Box(
                    modifier = Modifier
                        .size(5.dp)
                        .graphicsLayer {
                            scaleX = collapsedScale
                            scaleY = collapsedScale
                        }
                        .clip(CircleShape)
                        .background(
                            when {
                                showHalo -> colors.accent
                                block.hasChildren -> colors.textSecondary
                                else -> colors.bullet
                            }
                        )
                )
            }
        }

        Spacer(modifier = Modifier.width(8.dp))

        Box(modifier = Modifier.weight(1f)) {
            if (isFocused) {
                val focusRequester = remember { FocusRequester() }
                var fieldValue by remember(block.id) {
                    mutableStateOf(
                        TextFieldValue(
                            text = block.content,
                            selection = TextRange(block.content.length)
                        )
                    )
                }

                LaunchedEffect(block.content) {
                    if (fieldValue.text != block.content) {
                        fieldValue = TextFieldValue(
                            text = block.content,
                            selection = TextRange(block.content.length)
                        )
                    }
                }

                LaunchedEffect(block.id) {
                    focusRequester.requestFocus()
                }

                BasicTextField(
                    value = fieldValue,
                    onValueChange = { updated ->
                        val insertedNewline = updated.text.length == fieldValue.text.length + 1 &&
                            updated.text.count { it == '\n' } > fieldValue.text.count { it == '\n' }
                        if (insertedNewline) {
                            val splitPos = (updated.selection.end - 1).coerceIn(0, fieldValue.text.length)
                            onSplitBlock(splitPos)
                        } else {
                            fieldValue = updated
                            onTextChange(updated.text, updated.selection.end)
                        }
                    },
                    textStyle = TextStyle(
                        fontFamily = InterFontFamily,
                        fontSize = if (block.isHeading) 17.5.sp else 15.5.sp,
                        fontWeight = if (block.isHeading) FontWeight.SemiBold else FontWeight.Normal,
                        lineHeight = 24.sp,
                        color = colors.textStrong,
                        platformStyle = PithPlatformTextStyle,
                        lineHeightStyle = PithLineHeightStyle
                    ),
                    cursorBrush = SolidColor(colors.accent),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    keyboardActions = KeyboardActions(
                        onNext = { onSplitBlock(fieldValue.selection.end) }
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .focusRequester(focusRequester)
                )
            } else {
                val annotated = remember(block.runs, block.taskState, block.subtaskDone, block.subtaskTotal, colors) {
                    buildBlockAnnotatedString(block, colors)
                }
                val baseStyle = TextStyle(
                    fontFamily = InterFontFamily,
                    fontSize = if (block.isHeading) 17.5.sp else 15.5.sp,
                    fontWeight = if (block.isHeading) FontWeight.SemiBold else FontWeight.Normal,
                    lineHeight = 24.sp,
                    platformStyle = PithPlatformTextStyle,
                    lineHeightStyle = PithLineHeightStyle,
                    color = if (block.taskState == TaskMarkState.DONE || block.taskState == TaskMarkState.CANCELED) {
                        colors.textTertiary
                    } else if (block.isHeading) {
                        colors.textStrong
                    } else {
                        colors.textPrimary
                    },
                    textDecoration = if (block.taskState == TaskMarkState.DONE || block.taskState == TaskMarkState.CANCELED) {
                        TextDecoration.LineThrough
                    } else {
                        TextDecoration.None
                    }
                )

                @Suppress("DEPRECATION")
                ClickableText(
                    text = annotated,
                    style = baseStyle,
                    modifier = Modifier
                        .fillMaxWidth()
                        .combinedClickable(
                            onClick = {
                                if (isEditingMode) onFocusBlock() else onTapReadMode()
                            },
                            onDoubleClick = onDoubleTapToEdit
                        ),
                    onClick = { offset ->
                        val link = annotated.getStringAnnotations(TAG_PAGE_LINK, offset, offset).firstOrNull()
                        val tag = annotated.getStringAnnotations(TAG_HASH_TAG, offset, offset).firstOrNull()
                        when {
                            link != null -> onLinkClick(link.item)
                            tag != null -> onTagClick(tag.item)
                            isEditingMode -> onFocusBlock()
                            else -> onTapReadMode()
                        }
                    }
                )
            }
        }
    }
}

private const val TAG_PAGE_LINK = "PAGE_LINK"
private const val TAG_HASH_TAG = "HASH_TAG"

private fun buildBlockAnnotatedString(block: BlockRowUi, colors: PithColors): AnnotatedString {
    return buildAnnotatedString {
        if (block.runs.isEmpty()) {
            append(block.content)
        } else {
            for (run in block.runs) {
                if (run.style == RunStyleUi.HIDDEN) continue
                val start = length
                append(run.shown)
                val end = length
                when (run.style) {
                    RunStyleUi.BOLD -> addStyle(SpanStyle(fontWeight = FontWeight.SemiBold), start, end)
                    RunStyleUi.ITALIC -> addStyle(SpanStyle(fontStyle = FontStyle.Italic), start, end)
                    RunStyleUi.STRIKE -> addStyle(SpanStyle(textDecoration = TextDecoration.LineThrough), start, end)
                    RunStyleUi.HIGHLIGHT -> addStyle(SpanStyle(background = colors.accentContainer), start, end)
                    RunStyleUi.CODE -> addStyle(
                        SpanStyle(
                            fontFamily = JetBrainsMonoFamily,
                            fontSize = 13.sp,
                            color = colors.codeText,
                            background = colors.codeBg
                        ),
                        start,
                        end
                    )
                    RunStyleUi.PAGE_LINK -> {
                        addStyle(SpanStyle(color = colors.link), start, end)
                        val cleanTitle = run.shown.removePrefix("[[").removeSuffix("]]")
                        addStringAnnotation(TAG_PAGE_LINK, cleanTitle, start, end)
                    }
                    RunStyleUi.TAG -> {
                        addStyle(SpanStyle(color = colors.tag, fontWeight = FontWeight.Medium), start, end)
                        val cleanTag = run.shown.removePrefix("#").removePrefix("[[").removeSuffix("]]")
                        addStringAnnotation(TAG_HASH_TAG, cleanTag, start, end)
                    }
                    RunStyleUi.BLOCK_REF -> addStyle(SpanStyle(color = colors.link), start, end)
                    RunStyleUi.LINK -> addStyle(
                        SpanStyle(color = colors.link, textDecoration = TextDecoration.Underline),
                        start,
                        end
                    )
                    RunStyleUi.PLAIN, RunStyleUi.HIDDEN -> Unit
                }
            }
        }

        if (block.subtaskTotal > 0) {
            append("  ")
            val start = length
            append("${block.subtaskDone}/${block.subtaskTotal}")
            addStyle(
                SpanStyle(
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = colors.textTertiary
                ),
                start,
                length
            )
        }
    }
}
