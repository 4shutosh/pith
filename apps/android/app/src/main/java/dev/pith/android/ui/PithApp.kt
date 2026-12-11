package dev.pith.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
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
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Snackbar
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.pith.android.icons.BackChevronIcon
import dev.pith.android.icons.MoreDotsIcon
import dev.pith.android.icons.SearchEditorialIcon
import dev.pith.android.model.MainTab
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.EditorAccessoryBar
import dev.pith.android.ui.components.FloatingDockCluster
import dev.pith.android.ui.components.PageActionsBottomSheet
import dev.pith.android.ui.components.TaskStatusBottomSheet
import dev.pith.android.ui.screens.JournalScreen
import dev.pith.android.ui.screens.LibraryScreen
import dev.pith.android.ui.screens.PageScreen
import dev.pith.android.ui.screens.SearchScreen
import dev.pith.android.ui.screens.SettingsScreen
import dev.pith.android.ui.screens.TasksScreen
import dev.pith.android.viewmodel.PithViewModel

@Composable
fun PithApp(viewModel: PithViewModel) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val completions by viewModel.completionSuggestions.collectAsStateWithLifecycle()
    val colors = PithTheme.colors
    val snackbarHostState = remember { SnackbarHostState() }
    val keyboardController = LocalSoftwareKeyboardController.current
    val lifecycleOwner = LocalLifecycleOwner.current

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                viewModel.onAppResumed()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    LaunchedEffect(state.snackbarMessage) {
        val msg = state.snackbarMessage ?: return@LaunchedEffect
        snackbarHostState.showSnackbar(msg)
        viewModel.clearSnackbar()
    }

    val canHandleBack = state.isSettingsOpen || state.isSearchOpen || state.isEditingMode || state.openPage != null || state.activeTab != MainTab.JOURNAL
    BackHandler(enabled = canHandleBack) {
        if (state.isEditingMode) {
            keyboardController?.hide()
        }
        viewModel.navigateBack()
    }

    var pullOffsetPx by remember { mutableFloatStateOf(0f) }
    val pullThresholdPx = 150f

    val pullToSearchConnection = remember(state.isSearchOpen, state.isEditingMode, state.openPage) {
        object : NestedScrollConnection {
            override fun onPostScroll(
                consumed: Offset,
                available: Offset,
                source: NestedScrollSource
            ): Offset {
                val eligible = !state.isSettingsOpen &&
                    !state.isEditingMode &&
                    state.openPage == null &&
                    !state.isSearchOpen
                if (eligible && source == NestedScrollSource.UserInput && available.y > 0f) {
                    pullOffsetPx = (pullOffsetPx + available.y * 0.55f).coerceAtMost(pullThresholdPx * 1.4f)
                    return Offset(0f, available.y)
                }
                return Offset.Zero
            }

            override suspend fun onPreFling(available: Velocity): Velocity {
                if (pullOffsetPx >= pullThresholdPx) {
                    viewModel.pullDownToSearch()
                }
                pullOffsetPx = 0f
                return Velocity.Zero
            }
        }
    }

    val pullIndicatorHeight by animateDpAsState(
        targetValue = (pullOffsetPx / 3f).dp.coerceIn(0.dp, 46.dp),
        animationSpec = spring(dampingRatio = 0.78f, stiffness = 420f),
        label = "pullSearchHeight"
    )

    val showFloatingDock = !state.isSettingsOpen && !state.isSearchOpen && !state.isEditingMode && state.focusedBlockId == null && state.openPage == null
    val todaySection = state.journalSections.firstOrNull()
    var activeJournalDateIso by remember { mutableStateOf<String?>(null) }
    val activeJournalSection = state.journalSections.firstOrNull { it.dateIso == activeJournalDateIso } ?: todaySection
    val activeJournalIndex = state.journalSections.indexOfFirst { it.dateIso == activeJournalSection?.dateIso }.coerceAtLeast(0)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surfaceContainerLow)
            .nestedScroll(pullToSearchConnection)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
        ) {
            if (pullIndicatorHeight > 2.dp) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(pullIndicatorHeight)
                        .alpha((pullOffsetPx / pullThresholdPx).coerceIn(0f, 1f)),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    SearchEditorialIcon(active = true, tint = colors.accent, size = 15.dp)
                    Spacer(modifier = Modifier.width(6.dp))
                    Text(
                        text = if (pullOffsetPx >= pullThresholdPx) "Release to search" else "Pull to search",
                        fontFamily = InterFontFamily,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.accent
                    )
                }
            }

            val openPage = state.openPage
            PithInlineHeader(
                activeTab = state.activeTab,
                journalTitle = activeJournalSection?.title ?: "Today",
                journalSubtitle = activeJournalSection?.subtitle ?: "",
                journalSectionIndex = activeJournalIndex,
                openTaskCount = state.openTaskCount,
                pageCount = state.pageSummaries.size,
                openPageTitle = when {
                    state.isSettingsOpen -> "Settings"
                    state.isSearchOpen -> "Search"
                    else -> openPage?.takeIf { it.zoomBlockId != null }?.title
                },
                isSubpage = state.isSettingsOpen || state.isSearchOpen || openPage != null,
                showMoreButton = !state.isSettingsOpen && !state.isSearchOpen,
                onBack = { viewModel.navigateBack() },
                onMoreClick = {
                    if (openPage != null) viewModel.openPageActionsSheet()
                    else viewModel.openSettings()
                }
            )

            HorizontalDivider(
                thickness = 1.dp,
                color = colors.outlineVariant
            )

            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .background(colors.surface)
            ) {
                val contentKey = when {
                    state.isSettingsOpen -> "settings"
                    state.isSearchOpen -> "search"
                    state.openPage != null -> "page:${state.openPage!!.id}:${state.openPage!!.zoomBlockId}"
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
                        val isOverlayTarget = targetState == "settings" || targetState == "search" || targetState.startsWith("page:")
                        val isOverlayInitial = initialState == "settings" || initialState == "search" || initialState.startsWith("page:")
                        when {
                            isOverlayTarget || isOverlayInitial ->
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
                    val isTargetSettings = targetKey == "settings"
                    val isTargetSearch = targetKey == "search"
                    val isTargetPage = targetKey.startsWith("page:")
                    val targetOpenPage = state.openPage

                    Box(modifier = Modifier.fillMaxSize()) {
                        if (isTargetSettings) {
                            SettingsScreen(
                                syncState = state.syncState,
                                syncSummary = state.syncSummary,
                                isSyncConfigured = state.isSyncConfigured,
                                syncServerUrl = state.syncServerUrl,
                                syncGraphId = state.syncGraphId,
                                pageCount = state.pageSummaries.size,
                                journalCount = state.writtenJournalDays.size,
                                openTaskCount = state.openTaskCount,
                                preferences = state.preferences,
                                onSyncNow = { viewModel.triggerSyncNow() },
                                onConfigureSync = { url, token, key, graphId ->
                                    viewModel.configureSync(url, token, key, graphId)
                                },
                                onDisconnectSync = { viewModel.disconnectSync() },
                                onUpdatePreferences = { viewModel.updatePreferences(it) }
                            )
                        } else if (isTargetSearch) {
                            SearchScreen(
                                query = state.searchQuery,
                                autoFocusToken = state.searchAutoFocusToken,
                                results = state.searchResults,
                                recentPages = state.pageSummaries,
                                onQueryChange = { viewModel.updateSearchQuery(it) },
                                onOpenPage = { viewModel.openPageById(it) },
                                onCreatePage = { viewModel.openPageByTitle(it) }
                            )
                        } else if (isTargetPage && targetOpenPage != null) {
                            PageScreen(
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
                        } else {
                            when (targetTab) {
                                MainTab.JOURNAL -> JournalScreen(
                                    sections = state.journalSections,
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
                                    onAppendToday = { viewModel.onWriteFabClick() },
                                    onVisibleSectionChanged = { section -> activeJournalDateIso = section.dateIso }
                                )
                                MainTab.TASKS -> TasksScreen(
                                    trackedTags = state.trackedTags,
                                    tasks = state.tasks,
                                    selectedTag = state.selectedTaskTag,
                                    statusFilter = state.taskStatusFilter,
                                    onSelectTag = { viewModel.selectTaskTag(it) },
                                    onSelectStatus = { viewModel.selectTaskStatus(it) },
                                    onTaskMarkClick = { viewModel.openTaskStatusSheetFromTaskItem(it) },
                                    onOpenPage = { viewModel.openPageById(it) }
                                )
                                MainTab.LIBRARY -> LibraryScreen(
                                    subTab = state.libraryTab,
                                    onSelectSubTab = { viewModel.selectLibraryTab(it) },
                                    writtenDays = state.writtenJournalDays,
                                    selectedDate = state.selectedCalendarDate,
                                    selectedDayPreview = state.selectedDayPreview,
                                    pages = state.pageSummaries,
                                    trackedTags = state.trackedTags,
                                    onSelectDate = { viewModel.selectCalendarDate(it) },
                                    onOpenJournalDate = { viewModel.openJournalDate(it) },
                                    onOpenPage = { viewModel.openPageById(it) },
                                    onOpenTag = { viewModel.openTagTasks(it) }
                                )
                            }
                        }
                    }
                }
            }
        }

        if (showFloatingDock) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .height(104.dp)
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
            visible = showFloatingDock,
            enter = fadeIn(tween(200)) + slideInVertically(
                animationSpec = spring(dampingRatio = 0.76f, stiffness = 360f)
            ) { it },
            exit = fadeOut(tween(150)) + slideOutVertically(tween(200)) { it },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(bottom = 14.dp)
        ) {
            FloatingDockCluster(
                activeTab = state.activeTab,
                hasInProgressTasks = state.hasInProgressTasks,
                syncState = state.syncState,
                onSelectTab = { viewModel.selectTab(it) },
                onWriteClick = { viewModel.onWriteFabClick() }
            )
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
                .padding(bottom = if (showFloatingDock) 86.dp else 64.dp)
        ) { data ->
            Snackbar(
                containerColor = colors.textStrong,
                contentColor = colors.surface,
                shape = RoundedCornerShape(14.dp)
            ) {
                Text(
                    text = data.visuals.message,
                    fontFamily = InterFontFamily,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Medium
                )
            }
        }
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
            onEnterEditMode = { viewModel.enterEditOnOpenPage() },
            onDismiss = { viewModel.dismissPageActionsSheet() }
        )
    }
}

private data class HeaderTitleState(
    val tab: MainTab,
    val title: String,
    val journalSectionIndex: Int
)

@Composable
private fun PithInlineHeader(
    activeTab: MainTab,
    journalTitle: String,
    journalSubtitle: String,
    journalSectionIndex: Int,
    openTaskCount: Int,
    pageCount: Int,
    openPageTitle: String?,
    isSubpage: Boolean,
    showMoreButton: Boolean,
    onBack: () -> Unit,
    onMoreClick: () -> Unit
) {
    val colors = PithTheme.colors

    if (isSubpage) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(50.dp)
                .padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.weight(1f)
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .clickable(onClick = onBack),
                    contentAlignment = Alignment.Center
                ) {
                    BackChevronIcon(tint = colors.textSecondary)
                }
                if (openPageTitle != null) {
                    Spacer(modifier = Modifier.width(4.dp))
                    Text(
                        text = openPageTitle,
                        fontFamily = InterFontFamily,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.textSecondary
                    )
                }
            }

            if (showMoreButton) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(
                        modifier = Modifier
                            .size(40.dp)
                            .clip(CircleShape)
                            .clickable(onClick = onMoreClick),
                        contentAlignment = Alignment.Center
                    ) {
                        MoreDotsIcon(tint = colors.textSecondary)
                    }
                }
            }
        }
        return
    }

    val (title, subtitle) = when (activeTab) {
        MainTab.JOURNAL -> journalTitle to journalSubtitle
        MainTab.TASKS -> "Tasks" to "$openTaskCount open"
        MainTab.LIBRARY -> "Library" to "$pageCount pages"
    }
    val headerState = HeaderTitleState(
        tab = activeTab,
        title = title,
        journalSectionIndex = journalSectionIndex
    )
    val scrollEasing = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 20.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Column(modifier = Modifier.weight(1f)) {
            AnimatedContent(
                targetState = headerState,
                transitionSpec = {
                    val isJournalDateScroll = initialState.tab == MainTab.JOURNAL &&
                        targetState.tab == MainTab.JOURNAL &&
                        initialState.title != targetState.title
                    if (isJournalDateScroll) {
                        fadeIn(tween(150, easing = scrollEasing)) togetherWith
                            fadeOut(tween(110, easing = FastOutLinearInEasing))
                    } else {
                        EnterTransition.None togetherWith ExitTransition.None
                    }
                },
                label = "headerTitle"
            ) { target ->
                Text(
                    text = target.title,
                    fontFamily = InterFontFamily,
                    fontSize = 28.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = (-0.5).sp,
                    lineHeight = 32.sp,
                    color = colors.textStrong
                )
            }
            if (subtitle.isNotEmpty()) {
                Text(
                    text = subtitle,
                    fontFamily = InterFontFamily,
                    fontSize = 13.sp,
                    color = colors.textTertiary,
                    modifier = Modifier.padding(top = 2.dp)
                )
            }
        }

        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onMoreClick),
                contentAlignment = Alignment.Center
            ) {
                MoreDotsIcon(tint = colors.textSecondary)
            }
        }
    }
}
