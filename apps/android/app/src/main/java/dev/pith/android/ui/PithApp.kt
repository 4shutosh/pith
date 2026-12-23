package dev.pith.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.pith.android.icons.LineIcons
import dev.pith.android.model.JournalDayText
import dev.pith.android.model.MainTab
import dev.pith.android.model.TreeUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.BackBar
import dev.pith.android.ui.components.CircleMorphWriteFab
import dev.pith.android.ui.components.EditorAccessoryBar
import dev.pith.android.ui.components.FloatingDockCluster
import dev.pith.android.ui.components.HeaderIconButton
import dev.pith.android.ui.components.HeaderMetrics
import dev.pith.android.ui.components.PageActionsBottomSheet
import dev.pith.android.ui.components.ScreenHeader
import dev.pith.android.ui.components.TaskStatusBottomSheet
import dev.pith.android.ui.components.TreeBadge
import dev.pith.android.ui.screens.FindActions
import dev.pith.android.ui.screens.FindScreen
import dev.pith.android.ui.screens.JournalScreen
import dev.pith.android.ui.screens.PageScreen
import dev.pith.android.ui.screens.TaskActions
import dev.pith.android.ui.screens.TasksScreen
import dev.pith.android.ui.screens.settings.SettingsActions
import dev.pith.android.ui.screens.settings.SettingsScreen
import dev.pith.android.ui.screens.settings.SyncUi
import dev.pith.android.ui.screens.settings.settingsPageTransition
import dev.pith.android.viewmodel.PithViewModel
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

private val TreeSwipeDistance = 24.dp
private val DockClearance = 82.dp
private const val DOCK_HIDE_SCROLL_PX = 6f
private val BareClearance = 64.dp
private val TasksDockClearance = 142.dp
private val TasksBareClearance = 70.dp

@Composable
fun PithApp(viewModel: PithViewModel) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val settingsActions = remember(viewModel) {
        SettingsActions(
            onOpenRoute = viewModel::openSettingsRoute,
            onUpdatePreferences = viewModel::updatePreferences,
            onSyncNow = viewModel::triggerSyncNow,
            onDraftChange = viewModel::updateSyncDraft,
            onInviteScanned = viewModel::acceptSyncInvite,
            onMessage = viewModel::showMessage,
            isValidKey = viewModel::isValidSyncKey,
            onJoin = viewModel::joinSync,
            onCreate = viewModel::createSync,
            onDisconnect = viewModel::disconnectSync,
            onSwitchTree = viewModel::switchTree,
            onCreateTree = viewModel::createTree,
            onRenameTree = viewModel::renameTree,
            onDeleteTree = viewModel::deleteTree
        )
    }
    val taskActions = remember(viewModel) {
        TaskActions(
            onSelectTag = viewModel::selectTaskTag,
            onSelectStatus = viewModel::selectTaskStatus,
            onUndo = viewModel::undoLast,
            onToggleDone = viewModel::toggleTaskItemDone,
            onCycle = viewModel::cycleTaskItem,
            onChooseStatus = viewModel::openTaskStatusSheetFromTaskItem,
            onOpenPage = { viewModel.openPageById(it) },
            onToggleDoneSection = viewModel::toggleDoneSection
        )
    }
    val findActions = remember(viewModel) {
        FindActions(
            onQueryChange = viewModel::updateSearchQuery,
            onOpenPage = { viewModel.openPageById(it) },
            onOpenTag = viewModel::openTagTasks,
            onOpenDate = viewModel::openJournalDate,
            onCreatePage = viewModel::openPageByTitle
        )
    }
    val completions by viewModel.completionSuggestions.collectAsStateWithLifecycle()
    val colors = PithTheme.colors
    val snackbarHostState = remember { SnackbarHostState() }
    val snackbarScope = rememberCoroutineScope()
    val keyboardController = LocalSoftwareKeyboardController.current
    val lifecycleOwner = LocalLifecycleOwner.current
    var isDatePickerOpen by remember { mutableStateOf(false) }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) viewModel.onAppResumed()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    LaunchedEffect(state.snackbarMessage) {
        val msg = state.snackbarMessage ?: return@LaunchedEffect
        val offersUndo = state.snackbarOffersUndo
        viewModel.clearSnackbar()
        snackbarScope.launch {
            snackbarHostState.currentSnackbarData?.dismiss()
            val result = snackbarHostState.showSnackbar(
                message = msg,
                actionLabel = if (offersUndo) "Undo" else null,
                duration = SnackbarDuration.Short
            )
            if (result == SnackbarResult.ActionPerformed) viewModel.undoLast()
        }
    }

    val canHandleBack = state.isSettingsOpen || state.isEditingMode || state.openPage != null || state.activeTab != MainTab.JOURNAL
    BackHandler(enabled = canHandleBack) {
        if (state.isEditingMode) keyboardController?.hide()
        viewModel.navigateBack()
    }

    var isDockScrolledAway by remember { mutableStateOf(false) }
    LaunchedEffect(state.activeTab, state.openPage?.id, state.isSettingsOpen) { isDockScrolledAway = false }
    val hideDockOnScroll = remember {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (source == NestedScrollSource.UserInput) {
                    when {
                        available.y < -DOCK_HIDE_SCROLL_PX -> isDockScrolledAway = true
                        available.y > DOCK_HIDE_SCROLL_PX -> isDockScrolledAway = false
                    }
                }
                return Offset.Zero
            }
        }
    }
    val isTasksScreen = state.activeTab == MainTab.TASKS && state.openPage == null && !state.isSettingsOpen
    val showDock = !state.isSettingsOpen && !state.isEditingMode && state.focusedBlockId == null && state.openPage == null && !isDockScrolledAway
    var activeJournalDateIso by remember { mutableStateOf<String?>(null) }
    val today = LocalDate.now()
    val journalDate = state.journalSections.firstOrNull { it.dateIso == activeJournalDateIso }?.date ?: today
    val activeTree = state.trees.takeIf { it.size > 1 }?.firstOrNull { it.isActive }
    val activeTreeIndex = state.trees.indexOfFirst { it.isActive }.coerceAtLeast(0)
    val settingsButton: @Composable () -> Unit = {
        SettingsButton(
            activeTree = activeTree,
            activeTreeIndex = activeTreeIndex,
            onOpen = { viewModel.openSettings() },
            onNextTree = { viewModel.switchToNextTree() }
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surface)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
        ) {
            val openPage = state.openPage
            when {
                state.isSettingsOpen -> Unit
                openPage != null -> BackBar(onBack = { viewModel.navigateBack() }) {
                    HeaderIconButton(icon = LineIcons.More, label = "Page actions", onClick = { viewModel.openPageActionsSheet() })
                }
                state.activeTab == MainTab.JOURNAL -> ScreenHeader(
                    title = JournalDayText.title(journalDate, today),
                    subtitle = JournalDayText.subtitle(journalDate, today),
                    onTitleClick = { isDatePickerOpen = true }
                ) {
                    HeaderIconButton(icon = LineIcons.Calendar, label = "Go to date", onClick = { isDatePickerOpen = true })
                    settingsButton()
                }
                else -> ScreenHeader(title = state.activeTab.label) { settingsButton() }
            }

            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .nestedScroll(hideDockOnScroll)
            ) {
                val contentKey = when {
                    state.isSettingsOpen -> "settings"
                    openPage != null -> "page:${openPage.id}:${openPage.zoomBlockId}"
                    else -> "tab:${state.activeTab.name}"
                }
                val density = LocalDensity.current
                val xNudgePx = with(density) { 26.dp.roundToPx() }
                val dialOutEasing = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)
                val exitMs = 85
                val enterMs = 190

                AnimatedContent(
                    targetState = contentKey,
                    transitionSpec = {
                        val isPageTarget = targetState.startsWith("page:")
                        val isPageInitial = initialState.startsWith("page:")
                        when {
                            targetState == "settings" -> settingsPageTransition(isForward = true)
                            initialState == "settings" -> settingsPageTransition(isForward = false)
                            isPageTarget || isPageInitial ->
                                fadeIn(tween(160, delayMillis = 60, easing = dialOutEasing)) togetherWith
                                    fadeOut(tween(80, easing = FastOutLinearInEasing))
                            else -> {
                                val oldIdx = MainTab.entries.indexOfFirst { "tab:${it.name}" == initialState }
                                val newIdx = MainTab.entries.indexOfFirst { "tab:${it.name}" == targetState }
                                val dir = if (newIdx >= oldIdx) 1 else -1
                                (slideInHorizontally(tween(enterMs, delayMillis = exitMs, easing = dialOutEasing)) { dir * xNudgePx } +
                                    fadeIn(tween(145, delayMillis = exitMs, easing = dialOutEasing))) togetherWith
                                    (slideOutHorizontally(tween(exitMs, easing = FastOutLinearInEasing)) { -dir * xNudgePx } +
                                        fadeOut(tween(exitMs, easing = FastOutLinearInEasing)))
                            }
                        }
                    },
                    label = "mainContent"
                ) { targetKey ->
                    val targetTab = MainTab.entries.firstOrNull { "tab:${it.name}" == targetKey } ?: state.activeTab
                    val targetOpenPage = state.openPage
                    Box(modifier = Modifier.fillMaxSize()) {
                        when {
                            targetKey == "settings" -> SettingsScreen(
                                route = state.settingsRoute,
                                preferences = state.preferences,
                                sync = SyncUi(
                                    isConfigured = state.isSyncConfigured,
                                    state = state.syncState,
                                    isOnline = state.isOnline,
                                    lastSyncedAt = state.lastSyncedAt,
                                    pendingCount = state.syncPendingCount,
                                    serverUrl = state.syncServerUrl,
                                    graphId = state.syncGraphId,
                                    key = state.syncKey,
                                    token = state.syncToken,
                                    draft = state.syncDraft,
                                    isConnecting = state.isSyncConnecting,
                                    error = state.syncSetupError
                                ),
                                actions = settingsActions,
                                onBack = { viewModel.navigateBack() },
                                trees = state.trees
                            )
                            targetKey.startsWith("page:") && targetOpenPage != null -> PageScreen(
                                page = targetOpenPage,
                                focusedBlockId = state.focusedBlockId,
                                isEditingMode = state.isEditingMode,
                                onTapReadMode = { viewModel.onTapBlockInReadMode() },
                                onDoubleTapBlock = { viewModel.focusBlockForEdit(it) },
                                onFocusBlock = { viewModel.focusBlockForEdit(it) },
                                onTextChange = { block, text, caret -> viewModel.onBlockTextChanged(block, text, caret) },
                                onSplitBlock = { block, caret -> viewModel.splitFocusedBlock(block, caret) },
                                onToggleCollapse = { viewModel.toggleCollapse(it) },
                                onZoomBlock = { viewModel.zoomIntoBlock(it) },
                                onTaskMarkClick = { viewModel.openTaskStatusSheet(it) },
                                onLinkClick = { viewModel.openPageByTitle(it) },
                                onTagClick = { viewModel.openTagTasks(it) },
                                onOpenPageId = { viewModel.openPageById(it) },
                                onAppendBlock = { viewModel.onWriteFabClick() }
                            )
                            else -> when (targetTab) {
                                MainTab.JOURNAL -> JournalScreen(
                                    sections = state.journalSections,
                                    focusedBlockId = state.focusedBlockId,
                                    isEditingMode = state.isEditingMode,
                                    jumpIso = state.journalJumpIso,
                                    jumpToken = state.journalJumpToken,
                                    onTapReadMode = { viewModel.onTapBlockInReadMode() },
                                    onDoubleTapBlock = { viewModel.focusBlockForEdit(it) },
                                    onFocusBlock = { viewModel.focusBlockForEdit(it) },
                                    onTextChange = { block, text, caret -> viewModel.onBlockTextChanged(block, text, caret) },
                                    onSplitBlock = { block, caret -> viewModel.splitFocusedBlock(block, caret) },
                                    onToggleCollapse = { viewModel.toggleCollapse(it) },
                                    onZoomBlock = { viewModel.zoomIntoBlock(it) },
                                    onTaskMarkClick = { viewModel.openTaskStatusSheet(it) },
                                    onLinkClick = { viewModel.openPageByTitle(it) },
                                    onTagClick = { viewModel.openTagTasks(it) },
                                    onAppendToday = { viewModel.onWriteFabClick() },
                                    onVisibleSectionChanged = { section -> activeJournalDateIso = section.dateIso }
                                )
                                MainTab.TASKS -> TasksScreen(
                                    trackedTags = state.trackedTags,
                                    sections = state.taskSections,
                                    selectedTag = state.selectedTaskTag,
                                    isDoneOpen = state.isDoneOpen,
                                    statusFilter = state.taskStatusFilter,
                                    counts = state.selectedTagCounts,
                                    changeCount = state.taskChangeCount,
                                    isDockVisible = showDock,
                                    actions = taskActions
                                )
                                MainTab.FIND -> FindScreen(
                                    query = state.searchQuery,
                                    date = state.searchDate,
                                    results = state.searchResults,
                                    pages = state.pageSummaries,
                                    trackedTags = state.trackedTags,
                                    actions = findActions
                                )
                            }
                        }
                    }
                }
            }
        }

        AnimatedVisibility(
            visible = showDock,
            enter = fadeIn(tween(200)),
            exit = fadeOut(tween(150)),
            modifier = Modifier.align(Alignment.BottomCenter)
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(96.dp)
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                Color.Transparent,
                                colors.surface.copy(alpha = 0.72f),
                                colors.surface.copy(alpha = 0.96f)
                            )
                        )
                    )
            )
        }

        AnimatedVisibility(
            visible = showDock,
            enter = fadeIn(tween(200)) + slideInVertically(animationSpec = spring(dampingRatio = 0.76f, stiffness = 360f)) { it },
            exit = fadeOut(tween(150)) + slideOutVertically(tween(200)) { it },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(bottom = 14.dp)
        ) {
            val isTasksTab = state.activeTab == MainTab.TASKS
            FloatingDockCluster(
                activeTab = state.activeTab,
                hasInProgressTasks = state.hasInProgressTasks,
                syncState = state.syncState,
                onSelectTab = { viewModel.selectTab(it) },
                onWriteClick = { if (isTasksTab) viewModel.onAddTaskClick() else viewModel.onWriteFabClick() },
                isAddTask = isTasksTab
            )
        }

        AnimatedVisibility(
            visible = state.openPage != null && !state.isSettingsOpen && !state.isEditingMode && state.focusedBlockId == null && !isDockScrolledAway,
            enter = fadeIn(tween(200)) + slideInVertically(animationSpec = spring(dampingRatio = 0.76f, stiffness = 360f)) { it },
            exit = fadeOut(tween(150)) + slideOutVertically(tween(200)) { it },
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .navigationBarsPadding()
                .padding(end = 20.dp, bottom = 14.dp)
        ) {
            CircleMorphWriteFab(syncState = state.syncState, onClick = { viewModel.onWriteFabClick() })
        }

        AnimatedVisibility(
            visible = state.isEditingMode && state.focusedBlockId != null,
            enter = slideInVertically(spring(dampingRatio = 0.82f, stiffness = 420f)) { it },
            exit = slideOutVertically(tween(180)) { it },
            modifier = Modifier.align(Alignment.BottomCenter)
        ) {
            EditorAccessoryBar(
                suggestions = completions,
                onPickSuggestion = { viewModel.applyCompletion(it) },
                onOutdent = { viewModel.outdentFocusedBlock() },
                onIndent = { viewModel.indentFocusedBlock() },
                onMoveUp = { viewModel.moveFocusedBlockUp() },
                onMoveDown = { viewModel.moveFocusedBlockDown() },
                onToggleTask = { viewModel.toggleTaskOnFocusedBlock() },
                onInsertLinkTrigger = { viewModel.insertTrigger("[[") },
                onInsertTagTrigger = { viewModel.insertTrigger("#") },
                onUndo = { viewModel.undoLast() },
                onDone = {
                    keyboardController?.hide()
                    viewModel.exitEditMode()
                }
            )
        }

        SnackbarHost(
            hostState = snackbarHostState,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)
                .padding(
                    bottom = when {
                        isTasksScreen && showDock -> TasksDockClearance
                        isTasksScreen -> TasksBareClearance
                        showDock -> DockClearance
                        else -> BareClearance
                    }
                )
        ) { data ->
            Snackbar(
                containerColor = colors.textStrong,
                contentColor = colors.surface,
                shape = RoundedCornerShape(12.dp),
                action = data.visuals.actionLabel?.let { label ->
                    {
                        TextButton(onClick = { data.performAction() }) {
                            Text(label, fontFamily = InterFontFamily, fontWeight = FontWeight.SemiBold, color = colors.surface)
                        }
                    }
                }
            ) {
                Text(text = data.visuals.message, fontFamily = InterFontFamily, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            }
        }
    }

    if (isDatePickerOpen) {
        JournalDatePicker(
            initial = journalDate,
            today = today,
            onPick = { date ->
                isDatePickerOpen = false
                viewModel.openJournalDate(date)
            },
            onDismiss = { isDatePickerOpen = false }
        )
    }

    val taskTarget = state.taskSheetTarget
    if (taskTarget != null) {
        TaskStatusBottomSheet(
            currentState = taskTarget.currentState,
            onSelectState = { viewModel.setTaskStatusFromSheet(it) },
            onDismiss = { viewModel.dismissTaskStatusSheet() }
        )
    }

    val openPage = state.openPage
    if (state.showPageActionsSheet && openPage != null) {
        PageActionsBottomSheet(
            title = openPage.title,
            favorite = openPage.favorite,
            documentMode = openPage.documentMode,
            isJournal = openPage.isJournal,
            onToggleFavorite = { viewModel.toggleOpenPageFavorite() },
            onToggleDocumentMode = { viewModel.toggleOpenPageDocumentMode() },
            onDismiss = { viewModel.dismissPageActionsSheet() }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun JournalDatePicker(
    initial: LocalDate,
    today: LocalDate,
    onPick: (LocalDate) -> Unit,
    onDismiss: () -> Unit
) {
    val lastSelectable = today.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    val pickerState = rememberDatePickerState(
        initialSelectedDateMillis = initial.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(),
        yearRange = 2000..today.year,
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long): Boolean = utcTimeMillis <= lastSelectable
            override fun isSelectableYear(year: Int): Boolean = year <= today.year
        }
    )
    DatePickerDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(onClick = {
                val millis = pickerState.selectedDateMillis
                if (millis != null) onPick(Instant.ofEpochMilli(millis).atZone(ZoneOffset.UTC).toLocalDate()) else onDismiss()
            }) { Text("OK") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
    ) {
        DatePicker(state = pickerState)
    }
}

@Composable
private fun SettingsButton(
    activeTree: TreeUi?,
    activeTreeIndex: Int,
    onOpen: () -> Unit,
    onNextTree: () -> Unit
) {
    if (activeTree == null) {
        HeaderIconButton(icon = LineIcons.Settings, label = "Settings", onClick = onOpen)
        return
    }
    val swipeThreshold = with(LocalDensity.current) { TreeSwipeDistance.toPx() }
    val currentOnNext by rememberUpdatedState(onNextTree)
    Box(
        modifier = Modifier
            .size(HeaderMetrics.ActionSize)
            .clip(CircleShape)
            .pointerInput(Unit) {
                var dragged = 0f
                detectVerticalDragGestures(
                    onDragStart = { dragged = 0f },
                    onVerticalDrag = { change, amount ->
                        change.consume()
                        dragged += amount
                    },
                    onDragEnd = { if (dragged > swipeThreshold) currentOnNext() }
                )
            }
            .clickable(onClickLabel = "Settings", onClick = onOpen)
            .semantics {
                contentDescription = "Settings. Tree: ${activeTree.name}"
                customActions = listOf(CustomAccessibilityAction("Switch to next tree") { currentOnNext(); true })
            },
        contentAlignment = Alignment.Center
    ) {
        AnimatedContent(
            targetState = activeTree.id to activeTree.initial,
            transitionSpec = { (slideInVertically { -it } + fadeIn()) togetherWith (slideOutVertically { it } + fadeOut()) },
            label = "treeBadge"
        ) { (_, initial) ->
            TreeBadge(initial = initial, index = activeTreeIndex, size = 28.dp)
        }
    }
}
