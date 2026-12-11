package dev.pith.android.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TaskStatusBottomSheet(
    currentState: TaskMarkState?,
    onSelectState: (TaskMarkState?) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = PithTheme.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.surfaceContainer,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp)
        ) {
            Text(
                text = "Task status",
                fontFamily = InterFontFamily,
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.textStrong,
                modifier = Modifier.padding(bottom = 10.dp)
            )

            val entries = listOf(
                TaskMarkState.TODO to "To do",
                TaskMarkState.DOING to "In progress",
                TaskMarkState.WAITING to "Waiting",
                TaskMarkState.DONE to "Done",
                TaskMarkState.CANCELED to "Canceled"
            )

            entries.forEach { (state, label) ->
                SheetActionRow(
                    label = label,
                    trailing = if (currentState == state) "Active" else null,
                    leading = { TaskMark(state = state, size = 18.dp) },
                    onClick = { onSelectState(state) }
                )
            }

            SheetActionRow(
                label = "Clear task",
                textColor = colors.danger,
                onClick = { onSelectState(null) }
            )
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
    onEnterEditMode: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = PithTheme.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.surfaceContainer,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp)
        ) {
            Text(
                text = title,
                fontFamily = InterFontFamily,
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.textStrong,
                modifier = Modifier.padding(bottom = 10.dp)
            )

            SheetActionRow(
                label = "Edit page",
                onClick = {
                    onDismiss()
                    onEnterEditMode()
                }
            )

            SheetActionRow(
                label = if (favorite) "Remove from Favorites" else "Add to Favorites",
                onClick = {
                    onDismiss()
                    onToggleFavorite()
                }
            )

            if (!isJournal) {
                SheetActionRow(
                    label = if (documentMode) "Switch to Outline view" else "Switch to Document view",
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
private fun SheetActionRow(
    label: String,
    trailing: String? = null,
    textColor: Color? = null,
    leading: (@Composable () -> Unit)? = null,
    onClick: () -> Unit
) {
    val colors = PithTheme.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(50.dp)
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (leading != null) {
                leading()
                Spacer(modifier = Modifier.width(14.dp))
            }
            Text(
                text = label,
                fontFamily = InterFontFamily,
                fontSize = 15.sp,
                color = textColor ?: colors.textStrong
            )
        }
        if (trailing != null) {
            Text(
                text = trailing,
                fontFamily = InterFontFamily,
                fontSize = 13.sp,
                color = colors.accent
            )
        }
    }
}
