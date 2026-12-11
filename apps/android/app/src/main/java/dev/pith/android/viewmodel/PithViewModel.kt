package dev.pith.android.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import dev.pith.android.data.AppPreferences
import dev.pith.android.data.NetworkMonitor
import dev.pith.android.data.PithRepository
import dev.pith.android.data.SyncKeyStore
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.CompletionSuggestionUi
import dev.pith.android.model.JournalSectionUi
import dev.pith.android.model.LibraryTab
import dev.pith.android.model.MainTab
import dev.pith.android.model.OpenPageUi
import dev.pith.android.model.PageSummaryUi
import dev.pith.android.model.SearchHitUi
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TaskStatusFilter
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
    val libraryTab: LibraryTab = LibraryTab.JOURNALS,
    val journalSections: List<JournalSectionUi> = emptyList(),
    val openPage: OpenPageUi? = null,
    val pageSummaries: List<PageSummaryUi> = emptyList(),
    val writtenJournalDays: Set<LocalDate> = emptySet(),
    val selectedCalendarDate: LocalDate = LocalDate.now(),
    val selectedDayPreview: List<String> = emptyList(),
    val trackedTags: List<TrackedTagUi> = emptyList(),
    val tasks: List<TaskItemUi> = emptyList(),
    val selectedTaskTag: String? = null,
    val taskStatusFilter: TaskStatusFilter = TaskStatusFilter.OPEN,
    val isSearchOpen: Boolean = false,
    val searchQuery: String = "",
    val searchAutoFocusToken: Int = 0,
    val searchResults: List<SearchHitUi> = emptyList(),
    val isEditingMode: Boolean = false,
    val focusedBlockId: String? = null,
    val taskSheetTarget: TaskSheetTarget? = null,
    val showPageActionsSheet: Boolean = false,
    val isSettingsOpen: Boolean = false,
    val syncState: SyncIndicatorState = SyncIndicatorState.IDLE,
    val syncSummary: String = "Local only",
    val isSyncConfigured: Boolean = false,
    val syncServerUrl: String? = null,
    val syncGraphId: String? = null,
    val isOnline: Boolean = true,
    val preferences: AppPreferences = AppPreferences(),
    val snackbarMessage: String? = null
) {
    val hasInProgressTasks: Boolean
        get() = tasks.any { it.state == TaskMarkState.DOING }

    val openTaskCount: Int
        get() = tasks.count {
            it.state == TaskMarkState.TODO ||
                it.state == TaskMarkState.DOING ||
                it.state == TaskMarkState.WAITING
        }
}

class PithViewModel(
    private val repository: PithRepository,
    private val keyStore: SyncKeyStore,
    private val networkMonitor: NetworkMonitor
) : ViewModel() {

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
        viewModelScope.launch {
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
        val written = repository.loadWrittenJournalDays()
        val (tags, tasks) = repository.loadTasksAndTags()
        val preview = repository.loadDayPreview(_uiState.value.selectedCalendarDate)
        val creds = repository.loadSyncCredentials()
        val syncConfigured = creds != null
        val syncStatus = runCatching { repository.syncStatus() }.getOrNull()
        val online = networkMonitor.isOnline.value

        _uiState.update { state ->
            state.copy(
                journalSections = journals,
                pageSummaries = summaries,
                writtenJournalDays = written,
                selectedDayPreview = preview,
                trackedTags = tags,
                tasks = tasks,
                isSyncConfigured = syncConfigured,
                syncServerUrl = creds?.serverUrl,
                syncGraphId = creds?.graphId ?: syncStatus?.graphId,
                isOnline = online,
                syncState = SyncIndicatorState.IDLE,
                syncSummary = formatSyncSummary(syncConfigured, online, syncStatus?.pendingCount?.toLong() ?: 0L)
            )
        }
        repository.resetCursor()
        if (syncConfigured && online) {
            scheduleSilentSync(delayMs = 800)
        }
    }

    fun onAppResumed() {
        viewModelScope.launch {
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
        val summary = formatSyncSummary(syncConfigured, online, syncStatus?.pendingCount?.toLong() ?: 0L)

        if (patch.reloadAll) {
            val journals = repository.loadJournalSections()
            val summaries = repository.loadPageSummaries()
            val written = repository.loadWrittenJournalDays()
            val (tags, tasks) = repository.loadTasksAndTags()
            val currentOpen = _uiState.value.openPage
            val reloadedOpen = currentOpen?.let { repository.loadPage(it.id, it.zoomBlockId) }
            val preview = repository.loadDayPreview(_uiState.value.selectedCalendarDate)
            _uiState.update { state ->
                state.copy(
                    journalSections = journals,
                    openPage = reloadedOpen,
                    pageSummaries = summaries,
                    writtenJournalDays = written,
                    selectedDayPreview = preview,
                    trackedTags = tags,
                    tasks = tasks,
                    syncSummary = summary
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
        val nextWritten = if (patch.pagesChanged || journalsNeedReload) {
            repository.loadWrittenJournalDays()
        } else currentState.writtenJournalDays
        val (nextTags, nextTasks) = if (patch.tasksChanged) {
            repository.loadTasksAndTags()
        } else {
            currentState.trackedTags to currentState.tasks
        }

        _uiState.update { state ->
            state.copy(
                journalSections = nextJournals,
                openPage = nextOpenPage,
                pageSummaries = nextSummaries,
                writtenJournalDays = nextWritten,
                trackedTags = nextTags,
                tasks = nextTasks,
                syncSummary = summary
            )
        }
    }

    private fun scheduleSilentSync(delayMs: Long) {
        if (!_uiState.value.isSyncConfigured || !networkMonitor.isOnline.value) return
        autoSyncJob?.cancel()
        autoSyncJob = viewModelScope.launch {
            delay(delayMs)
            if (!networkMonitor.isOnline.value) return@launch
            _uiState.update { it.copy(syncState = SyncIndicatorState.SYNCING) }
            val result = repository.runSyncCycle()
            applyIncrementalChanges()
            _uiState.update { state ->
                state.copy(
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
                isSearchOpen = false,
                isEditingMode = false,
                focusedBlockId = null
            )
        }
    }

    fun pullDownToSearch() {
        flushPendingSave()
        _uiState.update { state ->
            state.copy(
                isSearchOpen = true,
                searchAutoFocusToken = state.searchAutoFocusToken + 1
            )
        }
    }

    fun closeSearch() {
        _uiState.update { it.copy(isSearchOpen = false) }
    }

    fun selectLibraryTab(tab: LibraryTab) {
        _uiState.update { it.copy(libraryTab = tab) }
    }

    fun selectCalendarDate(date: LocalDate) {
        _uiState.update { it.copy(selectedCalendarDate = date) }
        viewModelScope.launch {
            val preview = repository.loadDayPreview(date)
            _uiState.update { it.copy(selectedDayPreview = preview) }
        }
    }

    fun openJournalDate(date: LocalDate) {
        flushPendingSave()
        viewModelScope.launch {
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
        viewModelScope.launch {
            val page = repository.loadPage(pageId, zoomBlockId) ?: return@launch
            _uiState.update {
                it.copy(
                    openPage = page,
                    isSearchOpen = false,
                    isEditingMode = false,
                    focusedBlockId = null
                )
            }
        }
    }

    fun openPageByTitle(title: String) {
        flushPendingSave()
        viewModelScope.launch {
            val page = repository.loadPageByTitle(title)
            _uiState.update {
                it.copy(
                    openPage = page,
                    isSearchOpen = false,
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
    }

    fun zoomIntoBlock(block: BlockRowUi) {
        openPageById(block.pageId, zoomBlockId = block.id)
    }

    fun navigateBack(): Boolean {
        val state = _uiState.value
        if (state.isSettingsOpen) {
            closeSettings()
            return true
        }
        if (state.isSearchOpen) {
            closeSearch()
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
    }

    fun selectTaskStatus(filter: TaskStatusFilter) {
        _uiState.update { it.copy(taskStatusFilter = filter) }
    }

    fun updateSearchQuery(query: String) {
        _uiState.update { it.copy(searchQuery = query) }
        searchJob?.cancel()
        searchJob = viewModelScope.launch {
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
        viewModelScope.launch {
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
        saveJob = viewModelScope.launch {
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
        viewModelScope.launch {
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
        viewModelScope.launch {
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
        viewModelScope.launch {
            val undone = repository.undoLast()
            applyIncrementalChanges()
            if (undone) scheduleSilentSync(delayMs = 3000)
            showSnackbar(if (undone) "Undone" else "Nothing to undo")
        }
    }

    fun toggleCollapse(block: BlockRowUi) {
        viewModelScope.launch {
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
        val matchingBlock = findBlockById(item.blockId)
        _uiState.update {
            it.copy(
                taskSheetTarget = TaskSheetTarget(
                    blockId = item.blockId,
                    version = matchingBlock?.version ?: 1L,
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
        viewModelScope.launch {
            runCatching {
                repository.setTaskState(target.blockId, target.version, state)
            }
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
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
        viewModelScope.launch {
            repository.togglePageFavorite(page.id, !page.favorite)
            applyIncrementalChanges()
            scheduleSilentSync(delayMs = 3000)
            showSnackbar(if (page.favorite) "Removed from Favorites" else "Added to Favorites")
        }
    }

    fun toggleOpenPageDocumentMode() {
        val page = _uiState.value.openPage ?: return
        viewModelScope.launch {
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
                isEditingMode = false,
                focusedBlockId = null
            )
        }
    }

    fun closeSettings() {
        _uiState.update { it.copy(isSettingsOpen = false) }
    }

    fun updatePreferences(preferences: AppPreferences) {
        keyStore.savePreferences(preferences)
        _uiState.update { it.copy(preferences = preferences) }
    }

    fun triggerSyncNow() {
        if (!networkMonitor.isOnline.value) {
            return
        }
        viewModelScope.launch {
            _uiState.update { it.copy(syncState = SyncIndicatorState.SYNCING) }
            val result = repository.runSyncCycle()
            applyIncrementalChanges()
            _uiState.update { state ->
                state.copy(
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

    fun configureSync(serverUrl: String, token: String, graphKey: String, graphId: String?) {
        viewModelScope.launch {
            _uiState.update { it.copy(syncState = SyncIndicatorState.SYNCING) }
            val result = repository.configureAndSync(serverUrl, token, graphKey, graphId)
            val creds = repository.loadSyncCredentials()
            if (result.isSuccess) {
                loadInitial()
            } else {
                applyIncrementalChanges()
            }
            _uiState.update { state ->
                state.copy(
                    isSyncConfigured = creds != null,
                    syncServerUrl = creds?.serverUrl,
                    syncGraphId = creds?.graphId,
                    syncState = when {
                        result.isSuccess -> SyncIndicatorState.IDLE
                        !networkMonitor.isOnline.value -> SyncIndicatorState.IDLE
                        else -> SyncIndicatorState.ERROR
                    },
                    syncSummary = if (result.isFailure && networkMonitor.isOnline.value) {
                        result.exceptionOrNull()?.message ?: "Sync failed"
                    } else {
                        state.syncSummary
                    }
                )
            }
        }
    }

    fun disconnectSync() {
        autoSyncJob?.cancel()
        keyStore.clearSyncCredentials()
        _uiState.update {
            it.copy(
                isSyncConfigured = false,
                syncServerUrl = null,
                syncGraphId = null,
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
        _uiState.update { it.copy(snackbarMessage = null) }
    }

    private fun showSnackbar(message: String) {
        _uiState.update { it.copy(snackbarMessage = message) }
    }

    private fun flushPendingSave() {
        val block = findFocusedBlock() ?: return
        val draft = activeDraftText
        if (saveJob?.isActive == true || draft != block.content) {
            saveJob?.cancel()
            viewModelScope.launch {
                runCatching {
                    repository.updateBlockContent(block.id, draft, block.version, activeUndoGroup)
                }
                applyIncrementalChanges()
                scheduleSilentSync(delayMs = 3000)
            }
        }
    }

    private fun runBlockMutation(action: suspend (BlockRowUi) -> Unit) {
        val block = findFocusedBlock() ?: return
        val draft = activeDraftText
        saveJob?.cancel()
        viewModelScope.launch {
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
    private val networkMonitor: NetworkMonitor
) : ViewModelProvider.Factory {
    @Suppress("UNCHECKED_CAST")
    override fun <T : ViewModel> create(modelClass: Class<T>): T {
        return PithViewModel(repository, keyStore, networkMonitor) as T
    }
}
