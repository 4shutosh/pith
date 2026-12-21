package dev.pith.android.ui.screens.settings

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.ripple
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import dev.pith.android.theme.supportsWallpaperColors
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberTopAppBarState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.data.AppPreferences
import dev.pith.android.data.SyncInvite
import dev.pith.android.icons.LineIcons
import dev.pith.android.model.SettingsRoute
import dev.pith.android.model.SyncDraft
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.model.SyncStatusFormatter
import dev.pith.android.model.SyncStatusText
import dev.pith.android.model.TreeUi
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.theme.SurfaceStyle
import dev.pith.android.theme.ThemeMode
import kotlinx.coroutines.delay

data class SyncUi(
    val isConfigured: Boolean,
    val state: SyncIndicatorState,
    val isOnline: Boolean,
    val lastSyncedAt: Long?,
    val pendingCount: Long,
    val serverUrl: String?,
    val graphId: String?,
    val key: String?,
    val token: String?,
    val draft: SyncDraft,
    val isConnecting: Boolean,
    val error: String?
)

class SettingsActions(
    val onOpenRoute: (SettingsRoute) -> Unit,
    val onUpdatePreferences: (AppPreferences) -> Unit,
    val onSyncNow: () -> Unit,
    val onDraftChange: (SyncDraft) -> Unit,
    val onInviteScanned: (SyncInvite) -> Unit,
    val onMessage: (String) -> Unit,
    val isValidKey: (String) -> Boolean,
    val onJoin: () -> Unit,
    val onCreate: () -> Unit,
    val onDisconnect: () -> Unit,
    val onSwitchTree: (String) -> Unit,
    val onCreateTree: (String) -> Unit,
    val onRenameTree: (String, String) -> Unit,
    val onDeleteTree: (String) -> Unit
)

private const val STATUS_TICK_MS = 30_000L
private val ThemeToggleRadius = 22.dp
private val ThemeOptionCorner = 12.dp
private val ThemeOptionActiveCorner = 18.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    route: SettingsRoute,
    preferences: AppPreferences,
    sync: SyncUi,
    actions: SettingsActions,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    trees: List<TreeUi> = emptyList()
) {
    val colors = PithTheme.colors
    val now by produceState(System.currentTimeMillis(), sync.lastSyncedAt) {
        while (true) {
            value = System.currentTimeMillis()
            delay(STATUS_TICK_MS)
        }
    }
    val status = SyncStatusFormatter.status(sync.state, sync.isOnline, sync.lastSyncedAt, sync.pendingCount, now)

    AnimatedContent(
        targetState = route,
        transitionSpec = {
            val isForward = targetState.depth > initialState.depth
            settingsPageTransition(isForward)
        },
        label = "settingsRoute",
        modifier = modifier.fillMaxSize()
    ) { shownRoute ->
        SettingsRoutePage(shownRoute, preferences, sync, status, actions, onBack, trees)
    }
}

private val SettingsRoute.depth: Int
    get() = generateSequence(parent) { it.parent }.count()

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SettingsRoutePage(
    route: SettingsRoute,
    preferences: AppPreferences,
    sync: SyncUi,
    status: SyncStatusText,
    actions: SettingsActions,
    onBack: () -> Unit,
    trees: List<TreeUi>
) {
    val colors = PithTheme.colors
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior(rememberTopAppBarState())
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surface)
            .nestedScroll(scrollBehavior.nestedScrollConnection)
    ) {
        LargeTopAppBar(
            title = {
                Text(
                    text = pageTitle(route, sync.isConfigured),
                    fontFamily = InterFontFamily,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            },
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(LineIcons.Back, contentDescription = "Back")
                }
            },
            windowInsets = WindowInsets(0),
            scrollBehavior = scrollBehavior,
            colors = TopAppBarDefaults.topAppBarColors(
                containerColor = colors.surface,
                scrolledContainerColor = colors.surfaceContainer,
                titleContentColor = colors.textStrong,
                navigationIconContentColor = colors.textStrong
            )
        )
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
        ) {
            when (route) {
                SettingsRoute.MAIN -> SettingsHome(preferences, sync, status, actions, trees)
                SettingsRoute.SYNC -> if (sync.isConfigured) SyncStatusPage(sync, status, actions) else SyncIntroPage(actions)
                SettingsRoute.SYNC_JOIN -> SyncJoinPage(sync, actions)
                SettingsRoute.SYNC_SETUP_SERVER -> SyncSetupServerPage(sync, actions)
                SettingsRoute.SYNC_SETUP_KEY -> SyncSetupKeyPage(sync, actions)
                SettingsRoute.SYNC_MANUAL -> SyncManualPage(sync, actions)
            }
        }
    }
}

private fun pageTitle(route: SettingsRoute, isSyncConfigured: Boolean): String =
    if (route == SettingsRoute.SYNC && !isSyncConfigured) "Sync your notes" else route.title

@Composable
private fun SettingsHome(
    preferences: AppPreferences,
    sync: SyncUi,
    status: SyncStatusText,
    actions: SettingsActions,
    trees: List<TreeUi>
) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    val versionName = remember {
        runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull().orEmpty()
    }
    val dotColor = when {
        !sync.isConfigured -> colors.textTertiary
        status.isProblem -> colors.danger
        sync.state == SyncIndicatorState.SYNCING -> colors.accent
        else -> colors.done
    }
    val isWarm = preferences.surfaceStyle == SurfaceStyle.WARM
    val setWarm: (Boolean) -> Unit = {
        actions.onUpdatePreferences(preferences.copy(surfaceStyle = if (it) SurfaceStyle.WARM else SurfaceStyle.PURE))
    }

    SettingsPage(
        footer = {
            Text(
                text = "pith $versionName",
                fontFamily = InterFontFamily,
                fontSize = 13.sp,
                color = colors.textTertiary,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth()
            )
        }
    ) {
        TreesSection(trees, actions)
        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        SettingsSectionLabel("Sync")
        SettingsGroup {
            row { position ->
                SettingsRow(
                    position = position,
                    title = "Sync",
                    detail = SyncStatusFormatter.summary(sync.isConfigured, status),
                    detailLeading = { StatusDot(dotColor) },
                    icon = if (sync.isConfigured && !status.isProblem) LineIcons.CloudCheck else LineIcons.Cloud,
                    iconStyle = RowIconStyle.ACCENT,
                    trailing = { RowChevron() },
                    onClick = { actions.onOpenRoute(SettingsRoute.SYNC) }
                )
            }
        }

        Spacer(modifier = Modifier.height(SettingsMetrics.SectionGap))
        SettingsSectionLabel("Appearance")
        SettingsGroup {
            row { position ->
                ThemeRow(position, preferences.themeMode) { actions.onUpdatePreferences(preferences.copy(themeMode = it)) }
            }
            row { position ->
                SwitchRow(position, "Warm tones", LineIcons.Surface, isWarm, setWarm)
            }
            row { position ->
                AccentRow(
                    position = position,
                    preferences = preferences,
                    onSelect = { actions.onUpdatePreferences(preferences.copy(accent = it, matchWallpaper = false)) },
                    onSelectWallpaper = { actions.onUpdatePreferences(preferences.copy(matchWallpaper = true)) }
                )
            }
        }

    }
}

@Composable
private fun SwitchRow(
    position: GroupPosition,
    title: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    val colors = PithTheme.colors
    SettingsRow(
        position = position,
        title = title,
        icon = icon,
        toggled = checked,
        onToggle = onCheckedChange,
        trailing = {
            Switch(
                checked = checked,
                onCheckedChange = null,
                colors = SwitchDefaults.colors(
                    checkedThumbColor = colors.surface,
                    checkedTrackColor = colors.accent,
                    checkedBorderColor = colors.accent,
                    uncheckedThumbColor = colors.textTertiary,
                    uncheckedTrackColor = colors.surfaceContainerHigh,
                    uncheckedBorderColor = colors.textTertiary
                )
            )
        }
    )
}

@Composable
private fun ThemeRow(position: GroupPosition, selected: ThemeMode, onSelect: (ThemeMode) -> Unit) {
    SettingsRow(
        position = position,
        title = "Theme",
        icon = LineIcons.Theme,
        trailing = { ThemeToggle(selected, onSelect) }
    )
}

@Composable
private fun ThemeToggle(selected: ThemeMode, onSelect: (ThemeMode) -> Unit) {
    val colors = PithTheme.colors
    Row(
        modifier = Modifier
            .selectableGroup()
            .clip(RoundedCornerShape(ThemeToggleRadius))
            .background(colors.surfaceContainerHigh)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        ThemeMode.entries.forEach { mode ->
            val isSelected = mode == selected
            val source = remember { MutableInteractionSource() }
            val isPressed by source.collectIsPressedAsState()
            val corner = animatedCorner(isSelected || isPressed, ThemeOptionCorner, ThemeOptionActiveCorner)
            val background by animateColorAsState(
                if (isSelected) colors.accentContainer else Color.Transparent,
                label = "themeOptionBackground"
            )
            Box(
                modifier = Modifier
                    .size(width = 44.dp, height = 36.dp)
                    .clip(RoundedCornerShape(corner))
                    .background(background)
                    .selectable(
                        selected = isSelected,
                        interactionSource = source,
                        indication = ripple(),
                        role = Role.RadioButton,
                        onClick = { onSelect(mode) }
                    )
                    .semantics { contentDescription = mode.label },
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = themeIcon(mode),
                    contentDescription = null,
                    tint = if (isSelected) colors.accent else colors.textSecondary,
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }
}

private fun themeIcon(mode: ThemeMode) = when (mode) {
    ThemeMode.SYSTEM -> LineIcons.ThemeAuto
    ThemeMode.LIGHT -> LineIcons.Sun
    ThemeMode.DARK -> LineIcons.Moon
}

@Composable
private fun AccentRow(
    position: GroupPosition,
    preferences: AppPreferences,
    onSelect: (AccentPalette) -> Unit,
    onSelectWallpaper: () -> Unit
) {
    val colors = PithTheme.colors
    val context = LocalContext.current
    val hasWallpaper = supportsWallpaperColors()
    val isWallpaper = preferences.matchWallpaper && hasWallpaper
    GroupItem(position = position) {
        Column(
            modifier = Modifier.padding(horizontal = SettingsMetrics.Inset, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "Accent",
                    fontFamily = InterFontFamily,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Medium,
                    color = colors.textStrong,
                    modifier = Modifier.weight(1f)
                )
                Text(
                    if (isWallpaper) "Wallpaper" else preferences.accent.label,
                    fontFamily = InterFontFamily,
                    fontSize = 14.sp,
                    color = colors.textSecondary
                )
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .selectableGroup(),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                if (hasWallpaper) {
                    val scheme = if (colors.isDark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
                    AccentSwatch(
                        label = "Wallpaper",
                        swatch = scheme.primary,
                        isSelected = isWallpaper,
                        onClick = onSelectWallpaper
                    ) {
                        Icon(LineIcons.Wallpaper, contentDescription = null, tint = scheme.onPrimary, modifier = Modifier.size(16.dp))
                    }
                }
                AccentPalette.entries.forEach { palette ->
                    val isSelected = !isWallpaper && palette == preferences.accent
                    AccentSwatch(
                        label = palette.label,
                        swatch = if (colors.isDark) palette.darkAccent else palette.lightAccent,
                        isSelected = isSelected,
                        onClick = { onSelect(palette) }
                    ) {
                        if (isSelected) {
                            Icon(LineIcons.Check, contentDescription = null, tint = colors.surface, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun AccentSwatch(
    label: String,
    swatch: Color,
    isSelected: Boolean,
    onClick: () -> Unit,
    mark: @Composable () -> Unit
) {
    Box(
        modifier = Modifier
            .size(40.dp)
            .clip(CircleShape)
            .border(2.dp, if (isSelected) swatch else Color.Transparent, CircleShape)
            .selectable(selected = isSelected, role = Role.RadioButton, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center
    ) {
        Box(
            modifier = Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(swatch),
            contentAlignment = Alignment.Center
        ) {
            mark()
        }
    }
}
