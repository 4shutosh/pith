package dev.pith.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.data.AppPreferences
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.JetBrainsMonoFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.theme.SurfaceStyle
import dev.pith.android.theme.ThemeMode

@Composable
fun SettingsScreen(
    syncState: SyncIndicatorState,
    syncSummary: String,
    isSyncConfigured: Boolean,
    syncServerUrl: String?,
    syncGraphId: String?,
    pageCount: Int,
    journalCount: Int,
    openTaskCount: Int,
    preferences: AppPreferences,
    onSyncNow: () -> Unit,
    onConfigureSync: (serverUrl: String, token: String, graphKey: String, graphId: String?) -> Unit,
    onDisconnectSync: () -> Unit,
    onUpdatePreferences: (AppPreferences) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    var showForm by remember(isSyncConfigured) { mutableStateOf(!isSyncConfigured) }
    var joinExisting by remember { mutableStateOf(true) }
    var serverUrl by remember(syncServerUrl) { mutableStateOf(syncServerUrl.orEmpty()) }
    var token by remember { mutableStateOf("") }
    var graphId by remember(syncGraphId) { mutableStateOf(syncGraphId.orEmpty()) }
    var graphKey by remember { mutableStateOf("") }
    var revealSecrets by remember { mutableStateOf(false) }

    val isSyncing = syncState == SyncIndicatorState.SYNCING
    val canSubmit = !isSyncing &&
        serverUrl.isNotBlank() &&
        graphKey.isNotBlank() &&
        (!joinExisting || graphId.isNotBlank())

    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedBorderColor = colors.accent,
        unfocusedBorderColor = colors.outlineVariant,
        focusedLabelColor = colors.accent,
        unfocusedLabelColor = colors.textTertiary,
        focusedTextColor = colors.textPrimary,
        unfocusedTextColor = colors.textPrimary,
        cursorColor = colors.accent
    )

    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .imePadding()
            .navigationBarsPadding()
            .padding(horizontal = 20.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SettingsSectionHeader(title = "SYNC SERVER")

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfaceContainer)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        val dotColor = when {
                            syncState == SyncIndicatorState.ERROR -> colors.danger
                            syncState == SyncIndicatorState.SYNCING -> colors.accent
                            isSyncConfigured -> colors.done
                            else -> colors.textTertiary
                        }
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(dotColor)
                        )
                        Text(
                            text = if (isSyncing) "Syncing…" else syncSummary,
                            fontFamily = InterFontFamily,
                            fontSize = 14.5.sp,
                            fontWeight = FontWeight.Medium,
                            color = if (syncState == SyncIndicatorState.ERROR) colors.danger else colors.textStrong
                        )
                    }

                    if (isSyncConfigured) {
                        Text(
                            text = if (showForm) "Hide" else "Edit",
                            fontFamily = InterFontFamily,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.accent,
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable { showForm = !showForm }
                                .padding(horizontal = 8.dp, vertical = 4.dp)
                        )
                    }
                }

                if (isSyncConfigured && !syncServerUrl.isNullOrBlank()) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            text = syncServerUrl,
                            fontFamily = JetBrainsMonoFamily,
                            fontSize = 12.sp,
                            color = colors.textSecondary
                        )
                        if (!syncGraphId.isNullOrBlank()) {
                            Text(
                                text = "Graph $syncGraphId",
                                fontFamily = JetBrainsMonoFamily,
                                fontSize = 11.5.sp,
                                color = colors.textTertiary
                            )
                        }
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(CircleShape)
                                .background(colors.accentContainer)
                                .clickable(enabled = !isSyncing, onClick = onSyncNow)
                                .padding(vertical = 10.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = if (isSyncing) "Syncing…" else "Sync now",
                                fontFamily = InterFontFamily,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onAccentContainer
                            )
                        }
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(CircleShape)
                                .background(colors.surfaceContainerHigh)
                                .clickable(enabled = !isSyncing, onClick = onDisconnectSync)
                                .padding(vertical = 10.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = "Disconnect",
                                fontFamily = InterFontFamily,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = colors.textSecondary
                            )
                        }
                    }
                }

                if (showForm) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(CircleShape)
                            .background(colors.surfaceContainerHigh)
                            .padding(3.dp),
                        horizontalArrangement = Arrangement.spacedBy(2.dp)
                    ) {
                        SettingsSegmentItem(
                            label = "Join existing",
                            selected = joinExisting,
                            onClick = { joinExisting = true },
                            modifier = Modifier.weight(1f)
                        )
                        SettingsSegmentItem(
                            label = "New graph",
                            selected = !joinExisting,
                            onClick = { joinExisting = false },
                            modifier = Modifier.weight(1f)
                        )
                    }

                    OutlinedTextField(
                        value = serverUrl,
                        onValueChange = { serverUrl = it },
                        label = { Text("Server URL", fontFamily = InterFontFamily) },
                        placeholder = { Text("https://sync.example.com", fontFamily = JetBrainsMonoFamily, fontSize = 13.sp) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                        colors = fieldColors,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    )

                    OutlinedTextField(
                        value = token,
                        onValueChange = { token = it },
                        label = { Text("Server token", fontFamily = InterFontFamily) },
                        singleLine = true,
                        visualTransformation = if (revealSecrets) VisualTransformation.None else PasswordVisualTransformation(),
                        colors = fieldColors,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    )

                    if (joinExisting) {
                        OutlinedTextField(
                            value = graphId,
                            onValueChange = { graphId = it },
                            label = { Text("Graph ID", fontFamily = InterFontFamily) },
                            singleLine = true,
                            colors = fieldColors,
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier.fillMaxWidth()
                        )
                    }

                    OutlinedTextField(
                        value = graphKey,
                        onValueChange = { graphKey = it },
                        label = { Text("Encryption key (base32)", fontFamily = InterFontFamily) },
                        singleLine = true,
                        visualTransformation = if (revealSecrets) VisualTransformation.None else PasswordVisualTransformation(),
                        colors = fieldColors,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth()
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text(
                            text = if (revealSecrets) "Hide secrets" else "Show secrets",
                            fontFamily = InterFontFamily,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.textTertiary,
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable { revealSecrets = !revealSecrets }
                                .padding(horizontal = 6.dp, vertical = 6.dp)
                        )

                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.accent)
                                .alpha(if (canSubmit) 1f else 0.42f)
                                .clickable(enabled = canSubmit) {
                                    onConfigureSync(
                                        serverUrl.trim(),
                                        token.trim(),
                                        graphKey.trim(),
                                        if (joinExisting) graphId.trim().ifEmpty { null } else null
                                    )
                                }
                                .padding(horizontal = 20.dp, vertical = 11.dp)
                        ) {
                            Text(
                                text = if (isSyncing) "Connecting…" else "Connect & sync",
                                fontFamily = InterFontFamily,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.surface
                            )
                        }
                    }
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SettingsSectionHeader(title = "APPEARANCE")

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfaceContainer)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "Theme",
                        fontFamily = InterFontFamily,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.textSecondary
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
                            SettingsSegmentItem(
                                label = mode.label,
                                selected = preferences.themeMode == mode,
                                onClick = { onUpdatePreferences(preferences.copy(themeMode = mode)) },
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "Surface",
                        fontFamily = InterFontFamily,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.textSecondary
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(CircleShape)
                            .background(colors.surfaceContainerHigh)
                            .padding(3.dp),
                        horizontalArrangement = Arrangement.spacedBy(2.dp)
                    ) {
                        SurfaceStyle.entries.forEach { style ->
                            SettingsSegmentItem(
                                label = style.label,
                                selected = preferences.surfaceStyle == style,
                                onClick = { onUpdatePreferences(preferences.copy(surfaceStyle = style)) },
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }

                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        text = "Accent",
                        fontFamily = InterFontFamily,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.textSecondary
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        AccentPalette.entries.forEach { palette ->
                            val selected = preferences.accent == palette
                            val swatch = if (colors.isDark) palette.darkAccent else palette.lightAccent
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .then(
                                        if (selected) {
                                            Modifier.border(2.dp, colors.textStrong, CircleShape)
                                        } else {
                                            Modifier
                                        }
                                    )
                                    .padding(4.dp)
                                    .clip(CircleShape)
                                    .background(swatch)
                                    .clickable { onUpdatePreferences(preferences.copy(accent = palette)) }
                            )
                        }
                    }
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SettingsSectionHeader(title = "GRAPH")

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfaceContainer)
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                GraphStatItem(value = "$pageCount", label = "Pages")
                GraphStatItem(value = "$journalCount", label = "Journals")
                GraphStatItem(value = "$openTaskCount", label = "Open tasks")
            }

            Text(
                text = "Local-first SQLite · pith-core",
                fontFamily = InterFontFamily,
                fontSize = 12.sp,
                color = colors.textTertiary,
                modifier = Modifier.padding(start = 4.dp)
            )
        }

        Spacer(modifier = Modifier.height(16.dp))
    }
}

@Composable
private fun SettingsSectionHeader(title: String) {
    val colors = PithTheme.colors
    Text(
        text = title,
        fontFamily = InterFontFamily,
        fontSize = 11.5.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.8.sp,
        color = colors.textTertiary,
        modifier = Modifier.padding(start = 4.dp)
    )
}

@Composable
private fun SettingsSegmentItem(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    Box(
        modifier = modifier
            .clip(CircleShape)
            .background(if (selected) colors.surface else colors.surfaceContainerHigh)
            .clickable(onClick = onClick)
            .padding(vertical = 8.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            fontFamily = InterFontFamily,
            fontSize = 13.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = if (selected) colors.textStrong else colors.textTertiary
        )
    }
}

@Composable
private fun GraphStatItem(value: String, label: String) {
    val colors = PithTheme.colors
    Column(horizontalAlignment = Alignment.Start) {
        Text(
            text = value,
            fontFamily = InterFontFamily,
            fontSize = 19.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.textStrong
        )
        Text(
            text = label,
            fontFamily = InterFontFamily,
            fontSize = 12.sp,
            color = colors.textTertiary
        )
    }
}
