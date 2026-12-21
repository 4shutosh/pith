package dev.pith.android.ui.screens.settings

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.LineIcons
import dev.pith.android.model.TreeUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.TreeBadge

private enum class TreeSheet { ADD, ACTIONS }
private enum class NameDialog { NEW, RENAME }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TreesSection(trees: List<TreeUi>, actions: SettingsActions) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    var sheet by rememberSaveable { mutableStateOf<TreeSheet?>(null) }
    var nameDialog by rememberSaveable { mutableStateOf<NameDialog?>(null) }
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    var deleteId by rememberSaveable { mutableStateOf<String?>(null) }
    val selected = trees.firstOrNull { it.id == selectedId }

    SettingsSectionLabel("Trees")
    SettingsGroup {
        trees.forEachIndexed { index, tree ->
            row { position ->
                TreeRow(
                    tree = tree,
                    index = index,
                    position = position,
                    onClick = { actions.onSwitchTree(tree.id) },
                    onLongClick = {
                        selectedId = tree.id
                        sheet = TreeSheet.ACTIONS
                    }
                )
            }
        }
        row { position ->
            SettingsRow(
                position = position,
                title = "Add a tree",
                icon = LineIcons.Plus,
                onClick = { sheet = TreeSheet.ADD }
            )
        }
    }

    if (sheet != null) {
        ModalBottomSheet(onDismissRequest = { sheet = null }, containerColor = colors.surfaceContainerHigh) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(start = SettingsMetrics.Gutter, end = SettingsMetrics.Gutter, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                when (sheet) {
                    TreeSheet.ADD -> {
                        SheetTitle("Add a tree")
                        SettingsGroup(gutter = false) {
                            row { position ->
                                SettingsRow(
                                    position = position,
                                    title = "Join a synced tree",
                                    detail = "Scan a QR code",
                                    icon = LineIcons.Scan,
                                    iconStyle = RowIconStyle.ACCENT,
                                    onClick = {
                                        sheet = null
                                        launchInviteScanner(context, actions)
                                    }
                                )
                            }
                            row { position ->
                                SettingsRow(
                                    position = position,
                                    title = "New tree",
                                    detail = "Start empty",
                                    icon = LineIcons.Plus,
                                    onClick = {
                                        sheet = null
                                        nameDialog = NameDialog.NEW
                                    }
                                )
                            }
                        }
                    }
                    TreeSheet.ACTIONS -> if (selected != null) {
                        SheetTitle(selected.name)
                        SettingsGroup(gutter = false) {
                            row { position ->
                                SettingsRow(
                                    position = position,
                                    title = "Rename",
                                    icon = LineIcons.Pen,
                                    onClick = {
                                        sheet = null
                                        nameDialog = NameDialog.RENAME
                                    }
                                )
                            }
                            row { position ->
                                SettingsRow(
                                    position = position,
                                    title = "Delete",
                                    detail = if (selected.isActive) "Switch to another tree first" else null,
                                    icon = LineIcons.Trash,
                                    iconStyle = RowIconStyle.DANGER,
                                    titleColor = if (selected.isActive) colors.textTertiary else colors.danger,
                                    onClick = if (selected.isActive) null else {
                                        {
                                            sheet = null
                                            deleteId = selected.id
                                        }
                                    }
                                )
                            }
                        }
                    }
                    null -> Unit
                }
            }
        }
    }

    val dialog = nameDialog
    if (dialog != null) {
        TreeNameDialog(
            title = if (dialog == NameDialog.NEW) "New tree" else "Rename tree",
            confirm = if (dialog == NameDialog.NEW) "Create" else "Rename",
            initial = if (dialog == NameDialog.RENAME) selected?.name.orEmpty() else "",
            onConfirm = { name ->
                nameDialog = null
                if (dialog == NameDialog.NEW) actions.onCreateTree(name) else selected?.let { actions.onRenameTree(it.id, name) }
            },
            onDismiss = { nameDialog = null }
        )
    }

    val toDelete = trees.firstOrNull { it.id == deleteId }
    if (toDelete != null) {
        AlertDialog(
            onDismissRequest = { deleteId = null },
            containerColor = colors.surfaceContainerHigh,
            title = { Text("Delete ${toDelete.name}?", fontFamily = InterFontFamily, color = colors.textStrong) },
            text = {
                Text(
                    if (toDelete.isSynced) "Its notes are removed from this phone. Other devices and the server keep them."
                    else "Its notes are only on this phone and will be gone for good.",
                    fontFamily = InterFontFamily,
                    color = colors.textSecondary
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    deleteId = null
                    actions.onDeleteTree(toDelete.id)
                }) {
                    Text("Delete", fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.danger)
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteId = null }) {
                    Text("Cancel", fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.accent)
                }
            }
        )
    }
}

@Composable
private fun SheetTitle(text: String) {
    Text(
        text = text,
        fontFamily = InterFontFamily,
        fontSize = 20.sp,
        color = PithTheme.colors.textStrong,
        modifier = Modifier.padding(start = SettingsMetrics.Inset, bottom = 12.dp)
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TreeRow(
    tree: TreeUi,
    index: Int,
    position: GroupPosition,
    onClick: () -> Unit,
    onLongClick: () -> Unit
) {
    val colors = PithTheme.colors
    val haptics = LocalHapticFeedback.current
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(groupShape(position))
            .background(if (tree.isActive) colors.accentContainer.copy(alpha = 0.45f) else colors.surfaceContainer)
            .combinedClickable(
                onClick = onClick,
                onLongClick = {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLongClick()
                }
            )
            .semantics { onLongClick(label = "Rename or delete") { onLongClick(); true } }
    ) {
        ListItem(
            headlineContent = {
                Text(tree.name, fontFamily = InterFontFamily, fontSize = 16.sp, fontWeight = FontWeight.Medium, color = colors.textStrong)
            },
            supportingContent = {
                Text(
                    if (tree.isSynced) "Synced" else "On this phone",
                    fontFamily = InterFontFamily,
                    fontSize = 14.sp,
                    color = colors.textSecondary
                )
            },
            leadingContent = { TreeBadge(initial = tree.initial, index = index, size = 40.dp) },
            trailingContent = if (tree.isActive) {
                { Icon(LineIcons.Check, contentDescription = "Open", tint = colors.accent, modifier = Modifier.size(22.dp)) }
            } else {
                null
            },
            colors = ListItemDefaults.colors(containerColor = Color.Transparent)
        )
    }
}

@Composable
private fun TreeNameDialog(
    title: String,
    confirm: String,
    initial: String,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = PithTheme.colors
    var name by rememberSaveable { mutableStateOf(initial) }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.surfaceContainerHigh,
        title = { Text(title, fontFamily = InterFontFamily, color = colors.textStrong) },
        text = {
            GroupTextField(
                position = GroupPosition.ALONE,
                value = name,
                onValueChange = { name = it },
                label = "Tree name",
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences)
            )
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(name) }, enabled = name.isNotBlank()) {
                Text(confirm, fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.accent)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Cancel", fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.textSecondary)
            }
        }
    )
}
