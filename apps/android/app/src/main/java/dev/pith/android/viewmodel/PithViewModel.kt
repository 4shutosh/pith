package dev.pith.android.viewmodel

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import uniffi.pith_ffi.FfiException
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.Mutex
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import dev.pith.android.data.AppPreferences
import dev.pith.android.data.NetworkMonitor
import dev.pith.android.data.PithRepository
import dev.pith.android.data.RecoveryKeyText
import dev.pith.android.data.ServerAddress
import dev.pith.android.data.SyncInvite
import dev.pith.android.data.SyncKeyStore
import dev.pith.android.data.TreeList
import dev.pith.android.data.TreeStore
import dev.pith.android.data.Trees
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.CompletionSuggestionUi
import dev.pith.android.model.JournalSectionUi
import dev.pith.android.model.MainTab
import dev.pith.android.model.OpenPageUi
import dev.pith.android.model.PageSummaryUi
import dev.pith.android.model.SearchHitUi
import dev.pith.android.model.SettingsRoute
import dev.pith.android.model.SyncDraft
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.model.TaskCountsUi
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TaskSectionUi
import dev.pith.android.model.TaskSections
import dev.pith.android.model.DayQuery
import dev.pith.android.model.TreeUi
import dev.pith.android.model.taskStateLabel
import dev.pith.android.model.TrackedTagUi
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.util.UUID

data class TaskSheetTarget(
    val blockId: String,
    val version: Long,
    val currentState: TaskMarkState?
)

data class PithUiState(
    val activeTab: MainTab = MainTab.JOURNAL,
    val journalSections: List<JournalSectionUi> = emptyList(),
    val openPage: OpenPageUi? = null,
    val pageSummaries: List<PageSummaryUi> = emptyList(),
    val trackedTags: List<TrackedTagUi> = emptyList(),
    val taskSections: List<TaskSectionUi> = emptyList(),
    val taskCounts: TaskCountsUi = TaskCountsUi(),
    val isDoneOpen: Boolean = false,
    val taskStatusFilter: TaskMarkState? = null,
    val taskChangeCount: Int = 0,
    val selectedTaskTag: String? = null,
    val searchQuery: String = "",
    val searchDate: LocalDate? = null,
    val searchResults: List<SearchHitUi> = emptyList(),
    val journalJumpIso: String? = null,
    val journalJumpToken: Int = 0,
    val isEditingMode: Boolean = false,
    val focusedBlockId: String? = null,
    val taskSheetTarget: TaskSheetTarget? = null,
    val showPageActionsSheet: Boolean = false,
    val isSettingsOpen: Boolean = false,
    val settingsRoute: SettingsRoute = SettingsRoute.MAIN,
    val syncDraft: SyncDraft = SyncDraft(),
    val isSyncConnecting: Boolean = false,
    val syncSetupError: String? = null,
    val trees: List<TreeUi> = emptyList(),
    val syncKey: String? = null,
    val syncToken: String? = null,
    val syncPendingCount: Long = 0L,
    val lastSyncedAt: Long? = null,
    val syncState: SyncIndicatorState = SyncIndicatorState.IDLE,
    val syncSummary: String = "Local only",
    val isSyncConfigured: Boolean = false,
    val syncServerUrl: String? = null,
    val syncGraphId: String? = null,
    val isOnline: Boolean = true,
    val preferences: AppPreferences = AppPreferences(),
    val snackbarMessage: String? = null,
    val snackbarOffersUndo: Boolean = false
) {
    val hasInProgressTasks: Boolean
        get() = taskCounts.doing > 0

    val openTaskCount: Int
        get() = taskCounts.open

    val selectedTagCounts: TaskCountsUi
        get() = selectedTaskTag
            ?.let { name -> trackedTags.firstOrNull { it.name.equals(name, ignoreCase = true) }?.counts }
            ?: taskCounts
}

private data class TaskSnapshot(
    val tags: List<TrackedTagUi>,
    val counts: TaskCountsUi,
    val sections: List<TaskSectionUi>
)

private const val OPEN_TASK_LIMIT = 200
private const val DONE_TASK_LIMIT = 50
private const val JOINED_TREE_NAME = "Synced notes"

internal fun setupErrorText(error: Throwable?): String = when {
    error is FfiException.Core && error.code == "sync_already_enabled" ->
        "This tree was synced before. Add it again from Trees to sync it."
    else -> "Couldn't connect. Check the address and password."
}

class PithViewModel(
    private val repository: PithRepository,
    private val keyStore: SyncKeyStore,
    private val networkMonitor: NetworkMonitor,
    private val treeStore: TreeStore
) : ViewModel() {

    private var trees: TreeList = treeStore.load()
    private val treeMutex = Mutex()
    private val treeJob = SupervisorJob(viewModelScope.coroutineContext[Job])
    private val treeScope = CoroutineScope(viewModelScope.coroutineContext + treeJob)

    private val _uiState = MutableStateFlow(
        PithUiState(
            preferences = keyStore.loadPreferences(),
            isOnline = networkMonitor.isOnline.value
        )
    )
    val uiState: StateFlow<PithUiState> = _uiState.asStateFlow()

    private val _completionSuggestions = MutableStateFlow<List<CompletionSuggestionUi>>(emptyList())
    val completionSuggestions: StateFlow<List<CompletionSuggestionUi>> = _completionSuggestions.asStateFlow()

    private var activeDraftText: String = ""
    private var activeDraftCaret: Int = 0
    private var saveJob: Job? = null
    private var searchJob: Job? = null
    private var autoSyncJob: Job? = null
    private var activeUndoGroup: String = UUID.randomUUID().toString()

    init {
        refreshTreeList()
        treeScope.launch {
            loadInitial()
        }
        viewModelScope.launch {
            networkMonitor.isOnline.drop(1).collect { online ->
                _uiState.update { state ->
                    val nextSyncState = when {
                        !state.isSyncConfigured -> SyncIndicatorState.IDLE
                        !online -> SyncIndicatorState.IDLE
                        else -> state.syncState
                    }
                    state.copy(isOnline = online, syncState = nextSyncState)
                }
                if (online && _uiState.value.isSyncConfigured) {
                    scheduleSilentSync(delayMs = 400)
                }
            }
        }
    }

    private suspend fun loadInitial() {
        val journals = repository.loadJournalSections()
        val summaries = repository.loadPageSummaries()
        val taskSnapshot = fetchTasks(_uiState.value)
        val creds = repository.loadSyncCredentials()
        val syncConfigured = creds != null
        val syncStatus = runCatching { repository.syncStatus() }.getOrNull()
        val online = networkMonitor.isOnline.value

        _uiState.update { state ->
            state.copy(
                journalSections = journals,
                pageSummaries = summaries,
                trackedTags = taskSnapshot.tags,
                taskCounts = taskSnapshot.counts,
                taskSections = taskSnapshot.sections,
                isSyncConfigured = syncConfigured,
                syncServerUrl = creds?.serverUrl,
                syncGraphId = creds?.graphId ?: syncStatus?.graphId,
                isOnline = online,
                syncState = SyncIndicatorState.IDLE,
                syncSummary = formatSyncSummary(syncConfigured, online, syncStatus?.pendingCount?.toLong() ?: 0L),
                syncPendingCount = syncStatus?.pendingCount?.toLong() ?: 0L
            )
        }
        repository.resetCursor()
        if (syncConfigured && online) {
            scheduleSilentSync(delayMs = 800)
        }
    }

    fun onAppResumed() {
        treeScope.launch {
            applyIncrementalChanges()
            if (_uiState.value.isSyncConfigured && networkMonitor.isOnline.value) {
                scheduleSilentSync(delayMs = 500)
            }
        }
    }

    private suspend fun applyIncrementalChanges() {
        val patch = repository.pollIncrementalChanges()
        val syncConfigured = _uiState.value.isSyncConfigured
        val online = networkMonitor.isOnline.value
        val syncStatus = if (syncConfigured) runCatching { repository.syncStatus() }.getOrNull() else null
        val pendingCount = syncStatus?.pendingCount?.toLong() ?: 0L
        val summary = formatSyncSummary(syncConfigured, online, pendingCount)

        if (patch.reloadAll) {
            val journals = repository.loadJournalSections()
            val summaries = repository.loadPageSummaries()
            val taskSnapshot = fetchTasks(_uiState.value)
            val currentOpen = _uiState.value.openPage
            val reloadedOpen = currentOpen?.let { repository.loadPage(it.id, it.zoomBlockId) }
            _uiState.update { state ->
                state.copy(
                    journalSections = journals,
                    openPage = reloadedOpen,
                    pageSummaries = summaries,
                    trackedTags = taskSnapshot.tags,
                    taskCounts = taskSnapshot.counts,
                    taskSections = TaskSections.merge(state.taskSections, taskSnapshot.sections),
                    syncSummary = summary,
                syncPendingCount = pendingCount
                )
            }
            return
        }

        val currentState = _uiState.value
        val journalPageIds = currentState.journalSections.mapNotNull { it.pageId }.toSet()
        val journalsNeedReload = patch.restructuredPageIds.any { it in journalPageIds } ||
            (currentState.journalSections.firstOrNull()?.pageId == null && patch.pagesChanged)

        val nextJournals = when {
            journalsNeedReload -> repository.loadJournalSections()
            patch.updatedBlocks.isNotEmpty() -> currentState.journalSections.map { section ->
                val patchedRows = section.blocks.map { row -> patch.updatedBlocks[row.id] ?: row }
                if (patchedRows == section.blocks) section else section.copy(blocks = patchedRows)
            }
            else -> currentState.journalSections
        }

        val openPage = currentState.openPage
        val nextOpenPage = when {
            openPage == null -> null
            openPage.id in patch.restructuredPageIds -> repository.loadPage(openPage.id, openPage.zoomBlockId)
            patch.updatedBlocks.isNotEmpty() -> {
                val patchedRows = openPage.blocks.map { row -> patch.updatedBlocks[row.id] ?: row }
                if (patchedRows == openPage.blocks) openPage else openPage.copy(blocks = patchedRows)
            }
            else -> openPage
        }

        val nextSummaries = if (patch.pagesChanged) repository.loadPageSummaries() else currentState.pageSummaries
        val nextTasks = if (patch.tasksChanged) fetchTasks(currentState) else null

        _uiState.update { state ->
            state.copy(
                journalSections = nextJournals,
                openPage = nextOpenPage,
                pageSummaries = nextSummaries,
                trackedTags = nextTasks?.tags ?: state.trackedTags,
                taskCounts = nextTasks?.counts ?: state.taskCounts,
                taskSections = nextTasks?.let { TaskSections.merge(state.taskSections, it.sections) } ?: state.taskSections,
                syncSummary = summary,
                syncPendingCount = pendingCount
            )
        }
    }

    private fun scheduleSilentSync(delayMs: Long) {
        if (!_uiState.value.isSyncConfigured || !networkMonitor.isOnline.value) return
        autoSyncJob?.cancel()
        autoSyncJob = treeScope.launch {
            delay(delayMs)
            if (!networkMonitor.isOnline.value) return@launch
            _uiState.update { it.copy(syncState = SyncIndicatorState.SYNCING) }
            val result = repository.runSyncCycle()
            applyIncrementalChanges()
            _uiState.update { state ->
                state.copy(
                    lastSyncedAt = if (result.isSuccess) System.currentTimeMillis() else state.lastSyncedAt,
                    syncState = when {
                        result.isSuccess -> SyncIndicatorState.IDLE
                        !networkMonitor.isOnline.value -> SyncIndicatorState.IDLE
                        else -> SyncIndicatorState.ERROR
                    },
                    syncSummary = if (result.isFailure && networkMonitor.isOnline.value) {
                        "Sync failed"
                    } else {
                        state.syncSummary
                    }
                )
            }
        }
    }

    fun selectTab(tab: MainTab) {
        flushPendingSave()
        _completionSuggestions.value = emptyList()
        _uiState.update { state ->
            state.copy(
                activeTab = tab,
                openPage = null,
                isEditingMode = false,
                focusedBlockId = null
            )
        }
        if (tab == MainTab.TASKS) reloadTasks()
    }

    fun openJournalDate(date: LocalDate) {
        flushPendingSave()
        val iso = date.toString()
        if (_uiState.value.journalSections.any { it.dateIso == iso && (it.isToday || it.blocks.isNotEmpty()) }) {
            _completionSuggestions.value = emptyList()
            _uiState.update {
                it.copy(
                    activeTab = MainTab.JOURNAL,
                    openPage = null,
                    isEditingMode = false,
                    focusedBlockId = null,
                    journalJumpIso = iso,
                    journalJumpToken = it.journalJumpToken + 1
                )
            }
            return
        }
        treeScope.launch {
            val page = repository.openOrStartJournalDate(date)
            _uiState.update {
                it.copy(
                    openPage = page,
                    isEditingMode = false,
                    focusedBlockId = null
                )
            }
            applyIncrementalChanges()
        }
    }

    fun openPageById(pageId: String, zoomBlockId: String? = null) {
        flushPendingSave()
        _completionSuggestions.value = emptyList()
        treeScope.launch {
            val page = repository.loadPage(pageId, zoomBlockId) ?: return@launch
            _uiState.update {
                it.copy(
                    openPage = page,
                    isEditingMode = false,
                    focusedBlockId = null
                )
            }
        }
    }

    fun openPageByTitle(title: String) {
        flushPendingSave()
        treeScope.launch {
            val page = repository.loadPageByTitle(title)
            _uiState.update {
                it.copy(
                    openPage = page,
                    isEditingMode = false,
                    focusedBlockId = null
                )
            }
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
        }
    }

    fun openTagTasks(tagName: String) {
        flushPendingSave()
        _uiState.update {
            it.copy(
                activeTab = MainTab.TASKS,
                openPage = null,
                selectedTaskTag = tagName,
                isEditingMode = false,
                focusedBlockId = null
            )
        }
        reloadTasks()
    }

    fun zoomIntoBlock(block: BlockRowUi) {
        openPageById(block.pageId, zoomBlockId = block.id)
    }

    fun navigateBack(): Boolean {
        val state = _uiState.value
        if (state.isSettingsOpen) {
            val parent = state.settingsRoute.parent
            if (parent != null) openSettingsRoute(parent) else closeSettings()
            return true
        }
        if (state.isEditingMode || state.focusedBlockId != null) {
            exitEditMode()
            return true
        }
        val page = state.openPage
        if (page != null) {
            if (page.zoomBlockId != null) {
                openPageById(page.id, zoomBlockId = null)
            } else {
                _uiState.update { it.copy(openPage = null) }
            }
            return true
        }
        if (state.activeTab != MainTab.JOURNAL) {
            selectTab(MainTab.JOURNAL)
            return true
        }
        return false
    }

    fun selectTaskTag(tag: String?) {
        _uiState.update { it.copy(selectedTaskTag = tag) }
        reloadTasks()
    }

    fun selectTaskStatus(status: TaskMarkState?) {
        _uiState.update { it.copy(taskStatusFilter = if (it.taskStatusFilter == status) null else status) }
    }

    fun toggleDoneSection() {
        _uiState.update { it.copy(isDoneOpen = !it.isDoneOpen) }
    }

    private suspend fun fetchTasks(state: PithUiState): TaskSnapshot {
        val (tags, counts) = repository.loadTaskOverview()
        val tagId = state.selectedTaskTag?.let { name -> tags.firstOrNull { it.name.equals(name, ignoreCase = true) }?.pageId }
        val sections = TaskSections.order.map { taskState ->
            val limit = if (taskState == TaskMarkState.DONE) DONE_TASK_LIMIT else OPEN_TASK_LIMIT
            val (items, total) = repository.loadTaskPage(tagId, taskState, 0, limit)
            TaskSectionUi(taskState, items, total)
        }
        return TaskSnapshot(tags, counts, sections)
    }

    private fun reloadTasks() {
        treeScope.launch {
            val requested = _uiState.value
            val snapshot = fetchTasks(requested)
            _uiState.update { state ->
                if (state.selectedTaskTag != requested.selectedTaskTag) {
                    state
                } else {
                    state.copy(
                        trackedTags = snapshot.tags,
                        taskCounts = snapshot.counts,
                        taskSections = snapshot.sections
                    )
                }
            }
        }
    }

    fun cycleTaskItem(item: TaskItemUi) {
        changeTask(item) { repository.cycleTask(item.blockId, item.version) }
    }

    fun toggleTaskItemDone(item: TaskItemUi) {
        changeTask(item) { repository.toggleTaskDone(item.blockId, item.version) }
    }

    private fun changeTask(item: TaskItemUi, change: suspend () -> Unit) {
        treeScope.launch {
            val result = runCatching { change() }
            applyIncrementalChanges()
            if (result.isSuccess) {
                scheduleSilentSync(delayMs = 3000)
                announceTaskChange(item.blockId)
            } else {
                showSnackbar("Couldn't change the task")
            }
        }
    }

    private suspend fun announceTaskChange(blockId: String) {
        val newState = runCatching { repository.taskStateOf(blockId) }.getOrNull()
        _uiState.update { it.copy(taskChangeCount = it.taskChangeCount + 1) }
        showSnackbar("Moved to ${taskStateLabel(newState)}")
    }

    fun updateSearchQuery(query: String) {
        _uiState.update { it.copy(searchQuery = query, searchDate = DayQuery.parse(query, LocalDate.now())) }
        searchJob?.cancel()
        searchJob = treeScope.launch {
            delay(75)
            val hits = repository.search(query)
            _uiState.update { it.copy(searchResults = hits) }
        }
    }

    fun onWriteFabClick() {
        flushPendingSave()
        activeUndoGroup = UUID.randomUUID().toString()
        activeDraftText = ""
        activeDraftCaret = 0
        treeScope.launch {
            val page = _uiState.value.openPage
            val newBlockId = if (page != null && page.zoomBlockId != null) {
                repository.appendChildBlock(page.id, page.zoomBlockId)
            } else if (page != null) {
                repository.appendBlockToPage(page.id)
            } else {
                _uiState.update { it.copy(activeTab = MainTab.JOURNAL) }
                repository.appendTodayBlock()
            }
            applyIncrementalChanges()
            _uiState.update {
                it.copy(
                    isEditingMode = true,
                    focusedBlockId = newBlockId
                )
            }
        }
    }

    fun onAddTaskClick() {
        flushPendingSave()
        activeUndoGroup = UUID.randomUUID().toString()
        activeDraftText = ""
        activeDraftCaret = 0
        treeScope.launch {
            _uiState.update { it.copy(activeTab = MainTab.JOURNAL, openPage = null) }
            val newBlockId = repository.appendTodayBlock()
            applyIncrementalChanges()
            findBlockById(newBlockId)?.let { block ->
                runCatching { repository.cycleTask(block.id, block.version) }
                applyIncrementalChanges()
            }
            _uiState.update { it.copy(isEditingMode = true, focusedBlockId = newBlockId) }
        }
    }

    fun onTapBlockInReadMode() {
        showSnackbar("Double-tap block or tap the pen to edit")
    }

    fun focusBlockForEdit(block: BlockRowUi) {
        flushPendingSave()
        activeUndoGroup = UUID.randomUUID().toString()
        activeDraftText = block.content
        activeDraftCaret = block.content.length
        _completionSuggestions.value = emptyList()
        _uiState.update {
            it.copy(
                isEditingMode = true,
                focusedBlockId = block.id
            )
        }
    }

    fun onBlockTextChanged(block: BlockRowUi, newText: String, caret: Int) {
        activeDraftText = newText
        activeDraftCaret = caret
        saveJob?.cancel()
        saveJob = treeScope.launch {
            val completions = repository.computeCompletions(newText, caret)
            if (_completionSuggestions.value != completions) {
                _completionSuggestions.value = completions
            }
            delay(320)
            val latest = findBlockById(block.id) ?: block
            val saved = runCatching {
                repository.updateBlockContent(latest.id, newText, latest.version, activeUndoGroup)
            }
            applyIncrementalChanges()
            if (saved.isSuccess) {
                scheduleSilentSync(delayMs = 3000)
            }
        }
    }

    fun splitFocusedBlock(block: BlockRowUi, caret: Int) {
        saveJob?.cancel()
        val text = activeDraftText.ifEmpty { block.content }
        val safeCaret = caret.coerceIn(0, text.length)
        val before = text.substring(0, safeCaret)
        val after = text.substring(safeCaret)
        _completionSuggestions.value = emptyList()
        treeScope.launch {
            val latest = findBlockById(block.id) ?: block
            val nextId = runCatching {
                repository.splitBlock(latest.id, latest.version, before, after)
            }.getOrNull()
            applyIncrementalChanges()
            if (nextId != null) {
                activeDraftText = after
                activeDraftCaret = 0
                _uiState.update { it.copy(focusedBlockId = nextId) }
                scheduleSilentSync(delayMs = 3000)
            }
        }
    }

    fun applyCompletion(suggestion: CompletionSuggestionUi) {
        val block = findFocusedBlock() ?: return
        treeScope.launch {
            val applied = repository.applyCompletionValue(activeDraftText, activeDraftCaret, suggestion.value)
                ?: return@launch
            activeDraftText = applied.first
            activeDraftCaret = applied.second
            _completionSuggestions.value = emptyList()
            runCatching {
                repository.updateBlockContent(block.id, applied.first, block.version, activeUndoGroup)
            }
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
        }
    }

    fun insertTrigger(trigger: String) {
        val block = findFocusedBlock() ?: return
        val next = if (activeDraftText.isEmpty() || activeDraftText.endsWith(" ")) {
            "$activeDraftText$trigger"
        } else {
            "$activeDraftText $trigger"
        }
        onBlockTextChanged(block, next, next.length)
    }

    fun indentFocusedBlock() = runBlockMutation { block ->
        repository.indentBlock(block.id, block.version)
    }

    fun outdentFocusedBlock() = runBlockMutation { block ->
        repository.outdentBlock(block.id, block.version)
    }

    fun moveFocusedBlockUp() = runBlockMutation { block ->
        repository.moveBlockUp(block.id, block.version)
    }

    fun moveFocusedBlockDown() = runBlockMutation { block ->
        repository.moveBlockDown(block.id, block.version)
    }

    fun toggleTaskOnFocusedBlock() = runBlockMutation { block ->
        repository.cycleTask(block.id, block.version)
    }

    fun undoLast() {
        flushPendingSave()
        treeScope.launch {
            val undone = repository.undoLast()
            applyIncrementalChanges()
            if (undone) scheduleSilentSync(delayMs = 3000)
            showSnackbar(if (undone) "Undone" else "Nothing to undo")
        }
    }

    fun toggleCollapse(block: BlockRowUi) {
        treeScope.launch {
            repository.toggleCollapsed(block.id, !block.collapsed)
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
        }
    }

    fun openTaskStatusSheet(block: BlockRowUi) {
        _uiState.update {
            it.copy(taskSheetTarget = TaskSheetTarget(block.id, block.version, block.taskState))
        }
    }

    fun openTaskStatusSheetFromTaskItem(item: TaskItemUi) {
        _uiState.update {
            it.copy(
                taskSheetTarget = TaskSheetTarget(
                    blockId = item.blockId,
                    version = item.version,
                    currentState = item.state
                )
            )
        }
    }

    fun dismissTaskStatusSheet() {
        _uiState.update { it.copy(taskSheetTarget = null) }
    }

    fun setTaskStatusFromSheet(state: TaskMarkState?) {
        val target = _uiState.value.taskSheetTarget ?: return
        dismissTaskStatusSheet()
        treeScope.launch {
            val result = runCatching {
                repository.setTaskState(target.blockId, target.version, state)
            }
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
            if (result.isSuccess && _uiState.value.activeTab == MainTab.TASKS && !_uiState.value.isEditingMode) {
                announceTaskChange(target.blockId)
            }
        }
    }

    fun openPageActionsSheet() {
        _uiState.update { it.copy(showPageActionsSheet = true) }
    }

    fun dismissPageActionsSheet() {
        _uiState.update { it.copy(showPageActionsSheet = false) }
    }

    fun toggleOpenPageFavorite() {
        val page = _uiState.value.openPage ?: return
        treeScope.launch {
            repository.togglePageFavorite(page.id, !page.favorite)
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
            showSnackbar(if (page.favorite) "Removed from Favorites" else "Added to Favorites")
        }
    }

    fun toggleOpenPageDocumentMode() {
        val page = _uiState.value.openPage ?: return
        treeScope.launch {
            repository.setPageDocumentMode(page.id, !page.documentMode)
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
        }
    }

    fun enterEditOnOpenPage() {
        val page = _uiState.value.openPage ?: return
        val first = page.blocks.firstOrNull()
        if (first != null) {
            focusBlockForEdit(first)
        } else {
            onWriteFabClick()
        }
    }

    fun openSettings() {
        flushPendingSave()
        _uiState.update {
            it.copy(
                isSettingsOpen = true,
                settingsRoute = SettingsRoute.MAIN,
                isEditingMode = false,
                focusedBlockId = null
            )
        }
    }

    fun closeSettings() {
        _uiState.update { it.copy(isSettingsOpen = false, settingsRoute = SettingsRoute.MAIN, syncKey = null, syncToken = null, syncSetupError = null) }
    }

    fun updatePreferences(preferences: AppPreferences) {
        keyStore.savePreferences(preferences)
        _uiState.update { it.copy(preferences = preferences) }
    }

    fun triggerSyncNow() {
        if (!networkMonitor.isOnline.value) {
            return
        }
        treeScope.launch {
            _uiState.update { it.copy(syncState = SyncIndicatorState.SYNCING) }
            val result = repository.runSyncCycle()
            applyIncrementalChanges()
            _uiState.update { state ->
                state.copy(
                    lastSyncedAt = if (result.isSuccess) System.currentTimeMillis() else state.lastSyncedAt,
                    syncState = when {
                        result.isSuccess -> SyncIndicatorState.IDLE
                        !networkMonitor.isOnline.value -> SyncIndicatorState.IDLE
                        else -> SyncIndicatorState.ERROR
                    },
                    syncSummary = if (result.isFailure && networkMonitor.isOnline.value) {
                        "Sync failed"
                    } else {
                        state.syncSummary
                    }
                )
            }
        }
    }

    fun openSettingsRoute(route: SettingsRoute) {
        if (route == SettingsRoute.SYNC_SETUP_SERVER && _uiState.value.syncDraft.generatedKey == null) {
            val key = repository.generateSyncKey()
            _uiState.update { it.copy(syncDraft = it.syncDraft.copy(generatedKey = key)) }
        }
        _uiState.update { it.copy(settingsRoute = route, syncSetupError = null) }
        if (route == SettingsRoute.SYNC && _uiState.value.isSyncConfigured && _uiState.value.syncKey == null) {
            treeScope.launch {
                val creds = repository.loadSyncCredentials()
                _uiState.update { it.copy(syncKey = creds?.graphKey, syncToken = creds?.token?.ifBlank { null }) }
            }
        }
    }

    fun updateSyncDraft(draft: SyncDraft) {
        _uiState.update { it.copy(syncDraft = draft, syncSetupError = null) }
    }

    fun acceptSyncInvite(invite: SyncInvite) {
        _uiState.update {
            it.copy(
                syncDraft = SyncDraft(
                    server = ServerAddress.forField(invite.serverUrl),
                    graphId = invite.graphId,
                    key = RecoveryKeyText.clean(invite.key),
                    token = invite.token.orEmpty(),
                    hasTokenFromInvite = invite.token != null
                )
            )
        }
        openSettingsRoute(SettingsRoute.SYNC_JOIN)
    }

    fun showMessage(message: String) {
        showSnackbar(message)
    }

    fun isValidSyncKey(raw: String): Boolean = repository.validateSyncKey(raw)

    fun joinSync() {
        val draft = _uiState.value.syncDraft
        if (_uiState.value.isSyncConnecting || draft.graphId.isBlank()) return
        _uiState.update { it.copy(isSyncConnecting = true, syncSetupError = null) }
        changeTrees { current ->
            val created = Trees.add(current, draft.treeName.ifBlank { JOINED_TREE_NAME }, treeStore.newId())
            val tree = created.active
            val result = repository.joinIntoNewDatabase(
                path = treeStore.databaseFile(tree).absolutePath,
                treeId = tree.id,
                serverUrl = ServerAddress.resolve(draft.server),
                token = draft.token,
                graphKey = draft.key,
                graphId = draft.graphId
            )
            if (result.isSuccess) {
                useTrees(created)
                _uiState.update {
                    it.copy(
                        isSyncConnecting = false,
                        settingsRoute = SettingsRoute.SYNC,
                        syncDraft = SyncDraft(),
                        lastSyncedAt = System.currentTimeMillis()
                    )
                }
                showSnackbar("Joined as ${tree.name}")
            } else {
                treeStore.deleteFiles(tree)
                keyStore.clearSyncCredentials(tree.id)
                _uiState.update {
                    it.copy(isSyncConnecting = false, syncSetupError = setupErrorText(result.exceptionOrNull()))
                }
            }
        }
    }

    fun createSync() {
        if (_uiState.value.isSyncConnecting) return
        val draft = _uiState.value.syncDraft
        val key = draft.generatedKey ?: return
        treeScope.launch { connect(draft, key, null) }
    }

    private suspend fun connect(draft: SyncDraft, key: String, graphId: String?): Boolean {
        run {
            _uiState.update { it.copy(isSyncConnecting = true, syncSetupError = null, syncState = SyncIndicatorState.SYNCING) }
            val result = repository.configureAndSync(ServerAddress.resolve(draft.server), draft.token, key, graphId)
            val creds = repository.loadSyncCredentials()
            if (result.isSuccess) loadInitial() else applyIncrementalChanges()
            _uiState.update { state ->
                val connected = creds != null
                state.copy(
                    isSyncConnecting = false,
                    isSyncConfigured = connected,
                    syncServerUrl = creds?.serverUrl,
                    syncGraphId = creds?.graphId,
                    syncKey = creds?.graphKey,
                    syncToken = creds?.token?.ifBlank { null },
                    lastSyncedAt = if (result.isSuccess) System.currentTimeMillis() else state.lastSyncedAt,
                    syncState = when {
                        result.isSuccess -> SyncIndicatorState.IDLE
                        connected && networkMonitor.isOnline.value -> SyncIndicatorState.ERROR
                        else -> SyncIndicatorState.IDLE
                    },
                    settingsRoute = if (connected) SettingsRoute.SYNC else state.settingsRoute,
                    syncDraft = if (connected) SyncDraft() else state.syncDraft,
                    syncSetupError = if (connected) null else setupErrorText(result.exceptionOrNull())
                )
            }
            refreshTreeList()
            return creds != null
        }
    }

    fun switchTree(id: String) {
        changeTrees { current ->
            val target = current.entries.firstOrNull { it.id == id } ?: return@changeTrees
            if (id == current.activeId) return@changeTrees
            useTrees(current.copy(activeId = id))
            showSnackbar("Switched to ${target.name}")
        }
    }

    fun switchToNextTree() {
        if (trees.entries.size < 2) return
        switchTree(Trees.next(trees).id)
    }

    fun createTree(name: String) {
        changeTrees { current ->
            val next = Trees.add(current, name, treeStore.newId())
            useTrees(next)
            showSnackbar("Switched to ${next.active.name}")
        }
    }

    private fun changeTrees(change: suspend (TreeList) -> Unit) {
        val pending = pendingEdit()
        saveJob?.cancel()
        searchJob?.cancel()
        autoSyncJob?.cancel()
        viewModelScope.launch {
            treeMutex.withLock {
                pending?.let { (block, text) ->
                    runCatching { repository.updateBlockContent(block.id, text, block.version, activeUndoGroup) }
                }
                treeJob.children.toList().forEach { it.join() }
                change(trees)
            }
        }
    }

    fun renameTree(id: String, name: String) {
        viewModelScope.launch {
            treeMutex.withLock {
                trees = Trees.rename(trees, id, name)
                treeStore.save(trees)
                refreshTreeList()
            }
        }
    }

    fun deleteTree(id: String) {
        viewModelScope.launch {
            treeMutex.withLock {
                val entry = trees.entries.firstOrNull { it.id == id } ?: return@withLock
                val next = Trees.remove(trees, id) ?: return@withLock
                trees = next
                treeStore.save(next)
                treeStore.deleteFiles(entry)
                keyStore.clearSyncCredentials(id)
                refreshTreeList()
                showSnackbar("Deleted ${entry.name}")
            }
        }
    }

    private suspend fun useTrees(next: TreeList) {
        val switching = next.activeId != trees.activeId
        trees = next
        treeStore.save(next)
        if (!switching) {
            refreshTreeList()
            return
        }
        repository.switchDatabase(treeStore.databaseFile(next.active).absolutePath, next.active.id)
        activeDraftText = ""
        activeDraftCaret = 0
        _uiState.update {
            it.copy(
                journalSections = emptyList(),
                openPage = null,
                pageSummaries = emptyList(),
                trackedTags = emptyList(),
                taskSections = emptyList(),
                taskCounts = TaskCountsUi(),
                taskStatusFilter = null,
                taskChangeCount = 0,
                selectedTaskTag = null,
                searchResults = emptyList(),
                isEditingMode = false,
                focusedBlockId = null,
                taskSheetTarget = null,
                showPageActionsSheet = false,
                isSyncConfigured = false,
                syncServerUrl = null,
                syncGraphId = null,
                syncKey = null,
                syncToken = null,
                lastSyncedAt = null,
                syncPendingCount = 0L,
                syncState = SyncIndicatorState.IDLE
            )
        }
        refreshTreeList()
        loadInitial()
    }

    private fun refreshTreeList() {
        _uiState.update { state ->
            state.copy(
                trees = trees.entries.map { entry ->
                    TreeUi(
                        id = entry.id,
                        name = entry.name,
                        initial = Trees.initialOf(entry.name),
                        isActive = entry.id == trees.activeId,
                        isSynced = keyStore.hasSyncCredentials(entry.id)
                    )
                }
            )
        }
    }

    fun disconnectSync() {
        autoSyncJob?.cancel()
        keyStore.clearSyncCredentials()
        refreshTreeList()
        _uiState.update {
            it.copy(
                isSyncConfigured = false,
                syncServerUrl = null,
                syncGraphId = null,
                syncKey = null,
                syncToken = null,
                lastSyncedAt = null,
                syncState = SyncIndicatorState.IDLE,
                syncSummary = "Local only"
            )
        }
    }

    fun exitEditMode() {
        flushPendingSave()
        _completionSuggestions.value = emptyList()
        _uiState.update {
            it.copy(
                isEditingMode = false,
                focusedBlockId = null
            )
        }
    }

    fun clearSnackbar() {
        _uiState.update { it.copy(snackbarMessage = null, snackbarOffersUndo = false) }
    }

    private fun showSnackbar(message: String, offerUndo: Boolean = false) {
        _uiState.update { it.copy(snackbarMessage = message, snackbarOffersUndo = offerUndo) }
    }

    private fun pendingEdit(): Pair<BlockRowUi, String>? {
        val block = findFocusedBlock() ?: return null
        val draft = activeDraftText
        return if (saveJob?.isActive == true || draft != block.content) block to draft else null
    }

    private fun flushPendingSave() {
        val (block, draft) = pendingEdit() ?: return
        saveJob?.cancel()
        treeScope.launch {
            runCatching {
                repository.updateBlockContent(block.id, draft, block.version, activeUndoGroup)
            }
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
        }
    }

    private fun runBlockMutation(action: suspend (BlockRowUi) -> Unit) {
        val block = findFocusedBlock() ?: return
        val draft = activeDraftText
        saveJob?.cancel()
        treeScope.launch {
            if (draft != block.content) {
                runCatching {
                    repository.updateBlockContent(block.id, draft, block.version, activeUndoGroup)
                }
                applyIncrementalChanges()
            }
            val latest = findBlockById(block.id) ?: block
            runCatching { action(latest) }
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
        }
    }

    private fun findFocusedBlock(): BlockRowUi? {
        val id = _uiState.value.focusedBlockId ?: return null
        return findBlockById(id)
    }

    private fun findBlockById(blockId: String): BlockRowUi? {
        _uiState.value.openPage?.blocks?.firstOrNull { it.id == blockId }?.let { return it }
        for (section in _uiState.value.journalSections) {
            section.blocks.firstOrNull { it.id == blockId }?.let { return it }
        }
        return null
    }

    private fun formatSyncSummary(configured: Boolean, online: Boolean, pending: Long): String = when {
        !configured -> "Local only"
        !online && pending > 0L -> "Offline · $pending pending"
        !online -> "Offline · saved locally"
        pending > 0L -> "$pending pending"
        else -> "Synced"
    }
}

class PithViewModelFactory(
    private val repository: PithRepository,
    private val keyStore: SyncKeyStore,
    private val networkMonitor: NetworkMonitor,
    private val treeStore: TreeStore
) : ViewModelProvider.Factory {
    @Suppress("UNCHECKED_CAST")
    override fun <T : ViewModel> create(modelClass: Class<T>): T {
        return PithViewModel(repository, keyStore, networkMonitor, treeStore) as T
    }
}
