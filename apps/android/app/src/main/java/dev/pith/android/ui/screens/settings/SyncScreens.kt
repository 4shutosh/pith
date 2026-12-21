package dev.pith.android.ui.screens.settings

import android.content.ClipData
import android.app.Activity
import android.content.ContextWrapper
import android.view.Window
import android.view.WindowManager
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.delay
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PersistableBundle
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import dev.pith.android.data.RecoveryKeyText
import dev.pith.android.data.ServerAddress
import dev.pith.android.data.SyncInvite
import dev.pith.android.data.SyncInviteCodec
import dev.pith.android.icons.LineIcons
import dev.pith.android.model.SettingsRoute
import dev.pith.android.model.SyncDraft
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.model.SyncStatusText
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.JetBrainsMonoFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.QrCode

private const val SENSITIVE_CLIP_EXTRA = "android.content.extra.IS_SENSITIVE"
private const val INVITE_VISIBLE_MS = 60_000L

@Composable
private fun SecureWindow() {
    val view = LocalView.current
    DisposableEffect(view) {
        val window = (view.context as? Activity)?.window ?: view.findActivityWindow()
        window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        onDispose { window?.clearFlags(WindowManager.LayoutParams.FLAG_SECURE) }
    }
}

private fun android.view.View.findActivityWindow(): Window? {
    var current: Context? = context
    while (current is ContextWrapper) {
        if (current is Activity) return current.window
        current = current.baseContext
    }
    return null
}

@Composable
fun SyncIntroPage(actions: SettingsActions) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .navigationBarsPadding()
            .padding(horizontal = SettingsMetrics.Gutter, vertical = 8.dp)
    ) {
        FlowBody("Encrypted on your phone. Your server can't read them.")
        Spacer(modifier = Modifier.height(24.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(160.dp)
                .clip(RoundedCornerShape(SettingsShapes.Card))
                .background(colors.accentContainer),
            contentAlignment = Alignment.Center
        ) {
            Box(
                modifier = Modifier
                    .size(72.dp)
                    .clip(CircleShape)
                    .background(colors.accent),
                contentAlignment = Alignment.Center
            ) {
                Icon(LineIcons.Lock, contentDescription = null, tint = colors.surface, modifier = Modifier.size(32.dp))
            }
        }
        Spacer(modifier = Modifier.height(24.dp))
        SettingsGroup(gutter = false) {
            row { position ->
                SyncChoice(
                    position = position,
                    icon = LineIcons.Scan,
                    title = "Scan QR code",
                    detail = "From a device that already syncs",
                    isPrimary = true,
                    onClick = { launchInviteScanner(context, actions) }
                )
            }
            row { position ->
                SyncChoice(
                    position = position,
                    icon = LineIcons.PlusCircle,
                    title = "Set up sync",
                    detail = "This is my first device",
                    isPrimary = false,
                    onClick = { actions.onOpenRoute(SettingsRoute.SYNC_SETUP_SERVER) }
                )
            }
        }
        Spacer(modifier = Modifier.height(16.dp))
        TextButton(
            onClick = { actions.onOpenRoute(SettingsRoute.SYNC_MANUAL) },
            modifier = Modifier
                .align(Alignment.CenterHorizontally)
                .heightIn(min = 48.dp)
        ) {
            Text("Enter manually", fontFamily = InterFontFamily, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = colors.accent)
        }
    }
}

@Composable
private fun SyncChoice(
    position: GroupPosition,
    icon: ImageVector,
    title: String,
    detail: String,
    isPrimary: Boolean,
    onClick: () -> Unit
) {
    val colors = PithTheme.colors
    val content = if (isPrimary) colors.surface else colors.textStrong
    GroupItem(
        position = position,
        color = if (isPrimary) colors.accent else colors.surfaceContainer,
        onClick = onClick
    ) {
        Row(
            modifier = Modifier.padding(horizontal = SettingsMetrics.Inset, vertical = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Icon(icon, contentDescription = null, tint = if (isPrimary) content else colors.accent, modifier = Modifier.size(26.dp))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, fontFamily = InterFontFamily, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = content)
                Text(
                    detail,
                    fontFamily = InterFontFamily,
                    fontSize = 13.sp,
                    color = if (isPrimary) content.copy(alpha = 0.85f) else colors.textSecondary
                )
            }
        }
    }
}

@Composable
fun SyncJoinPage(sync: SyncUi, actions: SettingsActions) {
    val draft = sync.draft
    SettingsFlowScaffold(
        bottom = {
            FlowError(sync.error)
            PrimaryButton(
                text = "Join",
                enabled = draft.token.isNotBlank(),
                loading = sync.isConnecting,
                onClick = actions.onJoin
            )
        }
    ) {
        SettingsGroup(gutter = false) {
            row { FoundRow(it, "Server", draft.server, mono = false) }
            row { FoundRow(it, "Graph", draft.graphId, mono = true) }
            row { FoundRow(it, "Recovery key", "Received", mono = false) }
            if (draft.hasTokenFromInvite) {
                row { FoundRow(it, "Server password", "Received", mono = false) }
            }
        }
        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        TreeNameField(draft, actions)
        if (!draft.hasTokenFromInvite) {
            Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
            SettingsGroup(gutter = false) {
                row { ServerPasswordField(it, draft.token) { token -> actions.onDraftChange(draft.copy(token = token)) } }
            }
            FieldHint("Not included in this QR code.")
        }
    }
}

@Composable
private fun TreeNameField(draft: SyncDraft, actions: SettingsActions) {
    SettingsGroup(gutter = false) {
        row { position ->
            GroupTextField(
                position = position,
                value = draft.treeName,
                onValueChange = { actions.onDraftChange(draft.copy(treeName = it)) },
                label = "Tree name",
                placeholder = "Synced notes",
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences)
            )
        }
    }
    FieldHint("Opens as a new tree. Your other trees stay as they are.")
}

@Composable
private fun FoundRow(position: GroupPosition, title: String, value: String, mono: Boolean) {
    SettingsRow(
        position = position,
        title = title,
        detail = value,
        detailMono = mono,
        trailing = {
            Icon(LineIcons.Check, contentDescription = null, tint = PithTheme.colors.done, modifier = Modifier.size(20.dp))
        }
    )
}

@Composable
fun SyncSetupServerPage(sync: SyncUi, actions: SettingsActions) {
    val draft = sync.draft
    SettingsFlowScaffold(
        bottom = {
            PrimaryButton(
                text = "Next",
                enabled = draft.server.isNotBlank() && draft.token.isNotBlank(),
                onClick = { actions.onOpenRoute(SettingsRoute.SYNC_SETUP_KEY) }
            )
        }
    ) {
        StepProgress(step = 1)
        SettingsGroup(gutter = false) {
            row { ServerAddressField(it, draft.server) { server -> actions.onDraftChange(draft.copy(server = ServerAddress.forField(server))) } }
            row { ServerPasswordField(it, draft.token) { token -> actions.onDraftChange(draft.copy(token = token)) } }
        }
    }
}

@Composable
fun SyncSetupKeyPage(sync: SyncUi, actions: SettingsActions) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    val key = sync.draft.generatedKey.orEmpty()
    var saved by rememberSaveable { mutableStateOf(false) }
    var copied by remember { mutableStateOf(false) }

    SettingsFlowScaffold(
        bottom = {
            FlowError(sync.error)
            PrimaryButton(
                text = "Turn on sync",
                enabled = saved && key.isNotEmpty(),
                loading = sync.isConnecting,
                onClick = actions.onCreate
            )
        }
    ) {
        StepProgress(step = 2)
        FlowBody("You'll need it to add devices. It can't be reset.")
        Spacer(modifier = Modifier.height(20.dp))
        SettingsGroup(gutter = false) {
            row { position ->
                GroupItem(position = position) {
                    Column(
                        modifier = Modifier.padding(start = SettingsMetrics.Inset, end = SettingsMetrics.Inset, top = 20.dp, bottom = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp)
                    ) {
                        Text(
                            text = RecoveryKeyText.lines(key),
                            fontFamily = JetBrainsMonoFamily,
                            fontSize = 18.sp,
                            lineHeight = 30.sp,
                            letterSpacing = 1.sp,
                            color = colors.textStrong
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            TonalButton(text = if (copied) "Copied" else "Copy", icon = LineIcons.Copy) {
                                copySensitive(context, key)
                                copied = true
                            }
                            TonalButton(text = "Save to…", icon = LineIcons.Share) { shareKey(context, key) }
                        }
                    }
                }
            }
            row { position ->
                GroupItem(
                    position = position,
                    color = if (saved) colors.accentContainer else colors.surfaceContainer,
                    toggled = saved,
                    toggleRole = Role.Checkbox,
                    onToggle = { saved = it }
                ) {
                    Row(
                        modifier = Modifier.padding(start = SettingsMetrics.Inset, end = 4.dp, top = 8.dp, bottom = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "I've saved my key",
                            fontFamily = InterFontFamily,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.textStrong,
                            modifier = Modifier.weight(1f)
                        )
                        Checkbox(
                            checked = saved,
                            onCheckedChange = null,
                            colors = CheckboxDefaults.colors(
                                checkedColor = colors.accent,
                                uncheckedColor = colors.textTertiary,
                                checkmarkColor = colors.surface
                            ),
                            modifier = Modifier.padding(12.dp)
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun StepProgress(step: Int) {
    val colors = PithTheme.colors
    LinearProgressIndicator(
        progress = { step / 2f },
        color = colors.accent,
        trackColor = colors.surfaceContainerHigh,
        modifier = Modifier.fillMaxWidth()
    )
    Spacer(modifier = Modifier.height(12.dp))
    Text(
        text = "Step $step of 2",
        fontFamily = InterFontFamily,
        fontSize = 13.sp,
        fontWeight = FontWeight.SemiBold,
        color = colors.accent
    )
    Spacer(modifier = Modifier.height(16.dp))
}

@Composable
fun SyncManualPage(sync: SyncUi, actions: SettingsActions) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    val draft = sync.draft
    val count = draft.key.length
    val isComplete = count == RecoveryKeyText.LENGTH
    val isValid = isComplete && actions.isValidKey(draft.key)
    val (keyHint, keyHintColor) = when {
        count == 0 -> "${RecoveryKeyText.LENGTH} characters" to colors.textSecondary
        isValid -> "✓ Looks good" to colors.done
        isComplete -> "That key doesn't look right" to colors.danger
        else -> "$count of ${RecoveryKeyText.LENGTH}" to colors.textSecondary
    }

    SettingsFlowScaffold(
        bottom = {
            FlowError(sync.error)
            PrimaryButton(
                text = "Join",
                enabled = draft.server.isNotBlank() && draft.token.isNotBlank() && draft.graphId.isNotBlank() && isValid,
                loading = sync.isConnecting,
                onClick = actions.onJoin
            )
        }
    ) {
        TreeNameField(draft, actions)
        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        SettingsGroup(gutter = false) {
            row { ServerAddressField(it, draft.server) { server -> actions.onDraftChange(draft.copy(server = ServerAddress.forField(server))) } }
            row { ServerPasswordField(it, draft.token) { token -> actions.onDraftChange(draft.copy(token = token)) } }
            row { position ->
                GroupTextField(
                    position = position,
                    value = draft.graphId,
                    onValueChange = { actions.onDraftChange(draft.copy(graphId = it.trim())) },
                    label = "Graph ID",
                    singleLine = false,
                    textStyle = TextStyle(fontFamily = JetBrainsMonoFamily, fontSize = 15.sp, lineHeight = 22.sp),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
                    trailing = {
                        PasteButton("Paste graph ID") {
                            readClipboard(context)?.let { actions.onDraftChange(draft.copy(graphId = it.trim())) }
                        }
                    }
                )
            }
            row { position ->
                GroupTextField(
                    position = position,
                    value = draft.key,
                    onValueChange = { actions.onDraftChange(draft.copy(key = RecoveryKeyText.clean(it))) },
                    label = "Recovery key",
                    singleLine = false,
                    minLines = 2,
                    visualTransformation = GroupedKeyTransformation,
                    textStyle = TextStyle(fontFamily = JetBrainsMonoFamily, fontSize = 17.sp, lineHeight = 27.sp, letterSpacing = 0.8.sp),
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.Characters,
                        keyboardType = KeyboardType.Password,
                        autoCorrectEnabled = false
                    ),
                    trailing = {
                        PasteButton("Paste recovery key") {
                            readClipboard(context)?.let { actions.onDraftChange(draft.copy(key = RecoveryKeyText.clean(it))) }
                        }
                    }
                )
            }
        }
        FieldHint(keyHint, keyHintColor)
    }
}

@Composable
private fun PasteButton(description: String, onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(LineIcons.Paste, contentDescription = description, tint = PithTheme.colors.accent)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SyncStatusPage(sync: SyncUi, status: SyncStatusText, actions: SettingsActions) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    var isKeyRevealed by rememberSaveable { mutableStateOf(false) }
    var isQrOpen by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(isQrOpen) {
        if (isQrOpen) {
            delay(INVITE_VISIBLE_MS)
            isQrOpen = false
        }
    }
    var isTurnOffOpen by rememberSaveable { mutableStateOf(false) }
    val isSyncing = sync.state == SyncIndicatorState.SYNCING
    val key = sync.key
    val graphId = sync.graphId
    val serverUrl = sync.serverUrl

    SettingsPage {
        SyncStatusCard(
            status = status,
            buttonText = when {
                isSyncing -> "Syncing…"
                sync.state == SyncIndicatorState.ERROR -> "Try again"
                else -> "Sync now"
            },
            isButtonEnabled = sync.isOnline && !isSyncing,
            onSyncNow = actions.onSyncNow
        )

        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        SettingsSectionLabel("Devices")
        SettingsGroup {
            if (key != null && graphId != null && serverUrl != null) {
                row { position ->
                    SettingsRow(
                        position = position,
                        title = "Add a device",
                        icon = LineIcons.QrCode,
                        iconStyle = RowIconStyle.ACCENT,
                        onClick = { isQrOpen = true }
                    )
                }
            }
            row { position -> SettingsRow(position = position, title = Build.MODEL, detail = "This phone") }
        }

        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        SettingsSectionLabel("Connection")
        SettingsGroup {
            if (serverUrl != null) {
                row { position -> SettingsRow(position = position, title = "Server", detail = ServerAddress.forField(serverUrl)) }
            }
            if (key != null) {
                row { position ->
                    SettingsRow(
                        position = position,
                        title = "Recovery key",
                        detail = if (isKeyRevealed) RecoveryKeyText.lines(key) else "Tap to show",
                        detailMono = isKeyRevealed,
                        onClick = { isKeyRevealed = !isKeyRevealed },
                        trailing = {
                            if (isKeyRevealed) {
                                IconButton(onClick = { copySensitive(context, key) }) {
                                    Icon(LineIcons.Copy, contentDescription = "Copy recovery key", tint = colors.textSecondary)
                                }
                            } else {
                                Icon(LineIcons.Lock, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(22.dp))
                            }
                        }
                    )
                }
            }
            if (graphId != null) {
                row { position -> SettingsRow(position = position, title = "Graph ID", detail = graphId, detailMono = true) }
            }
        }

        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        SettingsGroup {
            row { position ->
                SettingsRow(
                    position = position,
                    title = "Turn off sync",
                    icon = LineIcons.Power,
                    iconStyle = RowIconStyle.DANGER,
                    titleColor = colors.danger,
                    onClick = { isTurnOffOpen = true }
                )
            }
        }
    }

    if (isQrOpen && key != null && graphId != null && serverUrl != null) {
        ModalBottomSheet(
            onDismissRequest = { isQrOpen = false },
            containerColor = colors.surfaceContainerHigh,
            properties = ModalBottomSheetProperties(securePolicy = SecureFlagPolicy.SecureOn)
        ) {
            AddDeviceSheet(
                payload = SyncInviteCodec.encode(SyncInvite(serverUrl = serverUrl, graphId = graphId, key = key, token = sync.token)),
                includesPassword = sync.token != null
            )
        }
    }

    if (isTurnOffOpen) {
        AlertDialog(
            onDismissRequest = { isTurnOffOpen = false },
            containerColor = colors.surfaceContainerHigh,
            icon = { Icon(LineIcons.Power, contentDescription = null, tint = colors.danger) },
            title = { Text("Turn off sync?", fontFamily = InterFontFamily, color = colors.textStrong) },
            text = {
                Text(
                    "Your notes stay on this phone. Other devices keep syncing.",
                    fontFamily = InterFontFamily,
                    color = colors.textSecondary,
                    textAlign = TextAlign.Center
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    isTurnOffOpen = false
                    isKeyRevealed = false
                    actions.onDisconnect()
                }) {
                    Text("Turn off", fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.danger)
                }
            },
            dismissButton = {
                TextButton(onClick = { isTurnOffOpen = false }) {
                    Text("Cancel", fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.accent)
                }
            }
        )
    }
}

@Composable
private fun SyncStatusCard(
    status: SyncStatusText,
    buttonText: String,
    isButtonEnabled: Boolean,
    onSyncNow: () -> Unit
) {
    val colors = PithTheme.colors
    val tone = if (status.isProblem) colors.danger else colors.accent
    Column(
        modifier = Modifier
            .padding(horizontal = SettingsMetrics.Gutter)
            .fillMaxWidth()
            .clip(RoundedCornerShape(SettingsShapes.Card))
            .background(if (status.isProblem) colors.danger.copy(alpha = 0.12f) else colors.accentContainer)
            .padding(horizontal = SettingsMetrics.Inset, vertical = 20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Box(
                modifier = Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .background(tone),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = if (status.isProblem) LineIcons.CloudAlert else LineIcons.CloudCheck,
                    contentDescription = null,
                    tint = colors.surface,
                    modifier = Modifier.size(26.dp)
                )
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(status.title, fontFamily = InterFontFamily, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = colors.textStrong)
                if (status.detail.isNotEmpty()) {
                    Text(status.detail, fontFamily = InterFontFamily, fontSize = 14.sp, lineHeight = 20.sp, color = colors.textSecondary)
                }
            }
        }
        PrimaryButton(text = buttonText, onClick = onSyncNow, enabled = isButtonEnabled, height = 48.dp)
    }
}

@Composable
private fun AddDeviceSheet(payload: String, includesPassword: Boolean) {
    SecureWindow()
    val colors = PithTheme.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(start = SettingsMetrics.Gutter, end = SettingsMetrics.Gutter, bottom = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text("Add a device", fontFamily = InterFontFamily, fontSize = 22.sp, color = colors.textStrong)
        Spacer(modifier = Modifier.height(6.dp))
        Text(
            "On the other device: Settings › Sync › Scan QR code",
            fontFamily = InterFontFamily,
            fontSize = 14.sp,
            lineHeight = 20.sp,
            color = colors.textSecondary,
            textAlign = TextAlign.Center
        )
        Spacer(modifier = Modifier.height(20.dp))
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(SettingsShapes.Outer))
                .background(Color.White)
                .padding(20.dp)
        ) {
            QrCode(content = payload, modifier = Modifier.size(200.dp))
        }
        Spacer(modifier = Modifier.height(16.dp))
        SettingsGroup(gutter = false) {
            row { position ->
                GroupItem(position = position) {
                    Row(
                        modifier = Modifier.padding(horizontal = SettingsMetrics.Inset, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Icon(LineIcons.Lock, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        Text(
                            if (includesPassword) "Includes your server password and recovery key. Don't share it." else "Includes your recovery key. Don't share it.",
                            fontFamily = InterFontFamily,
                            fontSize = 13.sp,
                            color = colors.textSecondary
                        )
                    }
                }
            }
        }
    }
}

internal fun launchInviteScanner(context: Context, actions: SettingsActions) {
    val options = GmsBarcodeScannerOptions.Builder()
        .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
        .build()
    GmsBarcodeScanning.getClient(context, options)
        .startScan()
        .addOnSuccessListener { barcode ->
            val invite = barcode.rawValue?.let(SyncInviteCodec::decode)
            if (invite != null) actions.onInviteScanned(invite) else actions.onMessage("Not a pith sync code")
        }
        .addOnFailureListener { actions.onMessage("Couldn't open the scanner") }
}

private fun copySensitive(context: Context, text: String) {
    val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
    val clip = ClipData.newPlainText("Recovery key", text)
    clip.description.extras = PersistableBundle().apply { putBoolean(SENSITIVE_CLIP_EXTRA, true) }
    clipboard.setPrimaryClip(clip)
}

private fun readClipboard(context: Context): String? {
    val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return null
    return clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
}

private fun shareKey(context: Context, key: String) {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, key)
        putExtra(Intent.EXTRA_TITLE, "pith recovery key")
    }
    context.startActivity(Intent.createChooser(send, null))
}
