package dev.pith.android.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.ArrowVerticalIcon
import dev.pith.android.icons.IndentIcon
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.icons.UndoIcon
import dev.pith.android.model.CompletionSuggestionUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.JetBrainsMonoFamily
import dev.pith.android.theme.PithTheme

@Composable
fun EditorAccessoryBar(
    suggestions: List<CompletionSuggestionUi>,
    onPickSuggestion: (CompletionSuggestionUi) -> Unit,
    onOutdent: () -> Unit,
    onIndent: () -> Unit,
    onMoveUp: () -> Unit,
    onMoveDown: () -> Unit,
    onToggleTask: () -> Unit,
    onInsertLinkTrigger: () -> Unit,
    onInsertTagTrigger: () -> Unit,
    onUndo: () -> Unit,
    onDone: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors

    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(colors.surfaceContainerLow)
            .navigationBarsPadding()
            .imePadding()
    ) {
        AnimatedVisibility(
            visible = suggestions.isNotEmpty(),
            enter = fadeIn() + slideInVertically { it / 2 },
            exit = fadeOut() + slideOutVertically { it / 2 }
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.surfaceContainer)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                suggestions.forEach { suggestion ->
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.surfaceContainerHighest)
                            .clickable { onPickSuggestion(suggestion) }
                            .padding(horizontal = 12.dp, vertical = 6.dp)
                    ) {
                        Text(
                            text = suggestion.label,
                            fontFamily = InterFontFamily,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                            color = if (suggestion.isTag) colors.tag else colors.link
                        )
                    }
                }
            }
        }

        HorizontalDivider(color = colors.outlineVariant, thickness = 1.dp)

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .horizontalScroll(rememberScrollState()),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                AccessoryIconButton(onClick = onOutdent) {
                    IndentIcon(outdent = true, tint = colors.textSecondary)
                }
                AccessoryIconButton(onClick = onIndent) {
                    IndentIcon(outdent = false, tint = colors.textSecondary)
                }
                AccessoryIconButton(onClick = onMoveUp) {
                    ArrowVerticalIcon(up = true, tint = colors.textSecondary)
                }
                AccessoryIconButton(onClick = onMoveDown) {
                    ArrowVerticalIcon(up = false, tint = colors.textSecondary)
                }
                AccessoryIconButton(onClick = onToggleTask) {
                    TaskMark(state = TaskMarkState.TODO, size = 16.dp)
                }
                AccessoryTextButton(label = "[[", onClick = onInsertLinkTrigger)
                AccessoryTextButton(label = "#", onClick = onInsertTagTrigger)
                AccessoryIconButton(onClick = onUndo) {
                    UndoIcon(tint = colors.textSecondary)
                }
            }

            Spacer(modifier = Modifier.width(6.dp))

            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.accentContainer)
                    .clickable(onClick = onDone)
                    .padding(horizontal = 14.dp, vertical = 7.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = "Done",
                    fontFamily = InterFontFamily,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.onAccentContainer
                )
            }
        }
    }
}

@Composable
private fun AccessoryIconButton(
    onClick: () -> Unit,
    content: @Composable () -> Unit
) {
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        content()
    }
}

@Composable
private fun AccessoryTextButton(
    label: String,
    onClick: () -> Unit
) {
    val colors = PithTheme.colors
    Box(
        modifier = Modifier
            .height(36.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            fontFamily = JetBrainsMonoFamily,
            fontSize = 13.5.sp,
            fontWeight = FontWeight.Medium,
            color = colors.textSecondary
        )
    }
}
