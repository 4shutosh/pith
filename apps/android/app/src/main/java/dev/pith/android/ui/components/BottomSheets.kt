package dev.pith.android.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.LineIcons
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.taskStateLabel
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme

private val SheetStates = listOf(
    TaskMarkState.TODO,
    TaskMarkState.DOING,
    TaskMarkState.WAITING,
    TaskMarkState.DONE,
    TaskMarkState.CANCELED
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TaskStatusBottomSheet(
    currentState: TaskMarkState?,
    onSelectState: (TaskMarkState?) -> Unit,
    onDismiss: () -> Unit
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        SheetBody(title = "Task status") {
            SheetStates.forEach { state ->
                SheetItem(
                    label = taskStateLabel(state),
                    isCurrent = currentState == state,
                    leading = { TaskMark(state = state, size = 20.dp) },
                    onClick = { onSelectState(state) }
                )
            }
            SheetItem(label = "Not a task", icon = LineIcons.Close, onClick = { onSelectState(null) })
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PageActionsBottomSheet(
    title: String,
    favorite: Boolean,
    documentMode: Boolean,
    isJournal: Boolean,
    onToggleFavorite: () -> Unit,
    onToggleDocumentMode: () -> Unit,
    onDismiss: () -> Unit
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        SheetBody(title = title) {
            SheetItem(label = if (favorite) "Remove from favorites" else "Add to favorites", icon = LineIcons.Star, onClick = {
                onDismiss()
                onToggleFavorite()
            })
            if (!isJournal) {
                SheetItem(
                    label = if (documentMode) "Show as outline" else "Show as document",
                    icon = if (documentMode) LineIcons.Page else LineIcons.Lines,
                    onClick = {
                        onDismiss()
                        onToggleDocumentMode()
                    }
                )
            }
        }
    }
}

@Composable
private fun SheetBody(title: String, content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(bottom = 8.dp)
    ) {
        Text(
            text = title,
            fontFamily = InterFontFamily,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            color = PithTheme.colors.textSecondary,
            modifier = Modifier.padding(start = 24.dp, end = 24.dp, bottom = 8.dp)
        )
        content()
    }
}

@Composable
private fun SheetItem(
    label: String,
    onClick: () -> Unit,
    icon: ImageVector? = null,
    isCurrent: Boolean = false,
    leading: (@Composable () -> Unit)? = null
) {
    val colors = PithTheme.colors
    ListItem(
        headlineContent = { Text(label, fontFamily = InterFontFamily, fontSize = 16.sp, color = colors.textStrong) },
        leadingContent = {
            Box(modifier = Modifier.size(24.dp), contentAlignment = Alignment.Center) {
                if (leading != null) {
                    leading()
                } else if (icon != null) {
                    Icon(icon, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(24.dp))
                }
            }
        },
        trailingContent = if (isCurrent) {
            { Icon(LineIcons.Check, contentDescription = "Current", tint = colors.accent, modifier = Modifier.size(20.dp)) }
        } else {
            null
        },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = Modifier.clickable(onClick = onClick)
    )
}
