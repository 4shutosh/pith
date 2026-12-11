package dev.pith.android.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.data.AppPreferences
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.theme.SurfaceStyle
import dev.pith.android.theme.ThemeMode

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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GraphSettingsBottomSheet(
    syncStatusSummary: String,
    isSyncConfigured: Boolean,
    preferences: AppPreferences,
    onSyncNow: () -> Unit,
    onConfigureSync: (serverUrl: String, token: String, graphKey: String, graphId: String?) -> Unit,
    onUpdatePreferences: (AppPreferences) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = PithTheme.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var showSyncForm by remember { mutableStateOf(false) }
    var serverUrl by remember { mutableStateOf("") }
    var token by remember { mutableStateOf("") }
    var graphId by remember { mutableStateOf("") }
    var graphKey by remember { mutableStateOf("") }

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
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text(
                text = "Graph & Appearance",
                fontFamily = InterFontFamily,
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.textStrong
            )

            Column {
                if (isSyncConfigured) {
                    SheetActionRow(
                        label = "Sync now",
                        trailing = syncStatusSummary,
                        onClick = {
                            onDismiss()
                            onSyncNow()
                        }
                    )
                }
                SheetActionRow(
                    label = if (isSyncConfigured) "Update sync credentials" else "Connect sync server",
                    trailing = if (!isSyncConfigured) "Local only" else null,
                    onClick = { showSyncForm = !showSyncForm }
                )
            }

            if (showSyncForm) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(
                        value = serverUrl,
                        onValueChange = { serverUrl = it },
                        label = { Text("Sync server URL") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = token,
                        onValueChange = { token = it },
                        label = { Text("Server token") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = graphId,
                        onValueChange = { graphId = it },
                        label = { Text("Graph ID (blank to create new)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = graphKey,
                        onValueChange = { graphKey = it },
                        label = { Text("Graph key (base32)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Box(
                        modifier = Modifier
                            .align(Alignment.End)
                            .clip(CircleShape)
                            .background(colors.accent)
                            .clickable {
                                if (serverUrl.isNotBlank() && graphKey.isNotBlank()) {
                                    onConfigureSync(
                                        serverUrl.trim(),
                                        token.trim(),
                                        graphKey.trim(),
                                        graphId.trim().ifEmpty { null }
                                    )
                                    onDismiss()
                                }
                            }
                            .padding(horizontal = 18.dp, vertical = 10.dp)
                    ) {
                        Text(
                            text = "Connect",
                            fontFamily = InterFontFamily,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.surface
                        )
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "Theme",
                    fontFamily = InterFontFamily,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    color = colors.textTertiary
                )
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(CircleShape)
                        .background(colors.surfaceContainerHigh)
                        .padding(3.dp),
                    horizontalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    ThemeMode.entries.forEach { mode ->
                        val active = preferences.themeMode == mode
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(CircleShape)
                                .background(if (active) colors.surfaceContainerHighest else Color.Transparent)
                                .clickable { onUpdatePreferences(preferences.copy(themeMode = mode)) }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = mode.label,
                                fontFamily = InterFontFamily,
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = if (active) colors.textStrong else colors.textSecondary
                            )
                        }
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfaceContainerHigh)
                        .padding(3.dp),
                    horizontalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    SurfaceStyle.entries.forEach { style ->
                        val active = preferences.surfaceStyle == style
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (active) colors.surfaceContainerHighest else Color.Transparent)
                                .clickable { onUpdatePreferences(preferences.copy(surfaceStyle = style)) }
                                .padding(horizontal = 12.dp, vertical = 7.dp)
                        ) {
                            Text(
                                text = style.label,
                                fontFamily = InterFontFamily,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                color = if (active) colors.textStrong else colors.textSecondary
                            )
                        }
                    }
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    AccentPalette.entries.forEach { palette ->
                        val selected = preferences.accent == palette
                        val swatchColor = if (colors.isDark) palette.darkAccent else palette.lightAccent
                        Box(
                            modifier = Modifier
                                .size(24.dp)
                                .clip(CircleShape)
                                .background(swatchColor)
                                .then(
                                    if (selected) Modifier.border(2.dp, colors.textStrong, CircleShape)
                                    else Modifier
                                )
                                .clickable { onUpdatePreferences(preferences.copy(accent = palette)) }
                        )
                    }
                }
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
