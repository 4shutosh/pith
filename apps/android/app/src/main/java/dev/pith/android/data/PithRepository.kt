package dev.pith.android.data

import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.CalendarLayout
import dev.pith.android.model.CompletionSuggestionUi
import dev.pith.android.model.DisplayRunUi
import dev.pith.android.model.GraphPatchUi
import dev.pith.android.model.JournalSectionUi
import dev.pith.android.model.LinkedRefUi
import dev.pith.android.model.OpenPageUi
import dev.pith.android.model.PagePropertyUi
import dev.pith.android.model.PageSummaryUi
import dev.pith.android.model.RunStyleUi
import dev.pith.android.model.SearchHitKind
import dev.pith.android.model.SearchHitUi
import dev.pith.android.model.SearchSegmentUi
import dev.pith.android.model.TaskCountsUi
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TrackedTagUi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import uniffi.pith_ffi.FfiBlockKind
import uniffi.pith_ffi.FfiChangeCursor
import uniffi.pith_ffi.FfiCompletionKind
import uniffi.pith_ffi.FfiFlatBlockRow
import uniffi.pith_ffi.FfiOp
import uniffi.pith_ffi.FfiRunStyle
import uniffi.pith_ffi.FfiSearchHit
import uniffi.pith_ffi.FfiSyncStatus
import uniffi.pith_ffi.FfiTaskCounts
import uniffi.pith_ffi.FfiTaskState
import uniffi.pith_ffi.FfiTxMeta
import uniffi.pith_ffi.FfiWriter
import uniffi.pith_ffi.syncGenerateKey
import uniffi.pith_ffi.syncValidateKey
import uniffi.pith_ffi.PithGraph
import uniffi.pith_ffi.applyCompletion
import uniffi.pith_ffi.completionContext
import uniffi.pith_ffi.journalTitle
import uniffi.pith_ffi.newId
import uniffi.pith_ffi.orderKeyBetween
import java.time.LocalDate
import java.time.format.DateTimeFormatter

class PithRepository(
    dbPath: String,
    private val keyStore: SyncKeyStore
) {
    @Volatile
    private var dbPath: String = dbPath

    private val openMutex = Mutex()
    private val syncMutex = Mutex()
    @Volatile
    private var graphInstance: PithGraph? = null
    @Volatile
    private var lastCursor: FfiChangeCursor? = null

    private suspend fun graph(): PithGraph {
        graphInstance?.let { return it }
        return openMutex.withLock {
            graphInstance ?: PithGraph.open(dbPath).also { opened ->
                graphInstance = opened
                lastCursor = opened.changeCursor()
            }
        }
    }

    suspend fun switchDatabase(path: String, treeId: String) = withContext(Dispatchers.IO) {
        syncMutex.withLock {
            openMutex.withLock {
                graphInstance?.close()
                graphInstance = null
                lastCursor = null
                dbPath = path
                keyStore.treeId = treeId
            }
        }
    }

    private fun userMeta(summary: String, undoGroup: String? = null): FfiTxMeta = FfiTxMeta(
        writer = FfiWriter.USER,
        actor = "me",
        session = null,
        summary = summary,
        undoGroup = undoGroup
    )

    suspend fun hasSyncCredentials(): Boolean = withContext(Dispatchers.IO) {
        keyStore.loadSyncCredentials() != null
    }

    suspend fun loadSyncCredentials(): SyncCredentials? = withContext(Dispatchers.IO) {
        keyStore.loadSyncCredentials()
    }

    suspend fun resetCursor() = withContext(Dispatchers.IO) {
        lastCursor = graph().changeCursor()
    }

    suspend fun pollIncrementalChanges(): GraphPatchUi = withContext(Dispatchers.IO) {
        val g = graph()
        val cursor = lastCursor ?: run {
            lastCursor = g.changeCursor()
            return@withContext GraphPatchUi(
                reloadAll = true,
                pagesChanged = true,
                restructuredPageIds = emptySet(),
                updatedBlocks = emptyMap(),
                tasksChanged = true
            )
        }
        val changes = g.changesAfter(cursor)
        lastCursor = changes.cursor

        val patchedBlocks = if (!changes.reloadAll && changes.staleBlocks.isNotEmpty()) {
            g.blockRows(changes.staleBlocks, null).associate { it.id to it.toUi() }
        } else {
            emptyMap()
        }

        GraphPatchUi(
            reloadAll = changes.reloadAll,
            pagesChanged = changes.pages.isNotEmpty(),
            restructuredPageIds = changes.restructuredPages.toSet(),
            updatedBlocks = patchedBlocks,
            tasksChanged = changes.tasksChanged
        )
    }

    suspend fun loadJournalSections(today: LocalDate = LocalDate.now()): List<JournalSectionUi> =
        withContext(Dispatchers.IO) {
            val g = graph()
            val todayIso = today.format(DateTimeFormatter.ISO_LOCAL_DATE)
            val todayPage = g.journalPage(todayIso)
            val todayRows = if (todayPage != null) {
                g.readPageWindow(todayPage.id, 0UL, 500UL).rows.map { it.toUi() }
            } else {
                emptyList()
            }

            val sections = mutableListOf(
                JournalSectionUi(
                    pageId = todayPage?.id,
                    dateIso = todayIso,
                    title = "Today",
                    subtitle = CalendarLayout.formatDaySubtitle(today),
                    isToday = true,
                    blocks = todayRows
                )
            )

            val earlier = g.journalsBefore(todayIso, 20U)
            val yesterday = today.minusDays(1)
            val shortDateFmt = DateTimeFormatter.ofPattern("MMM d", java.util.Locale.getDefault())
            for (page in earlier) {
                val rows = g.readPageWindow(page.id, 0UL, 200UL).rows.map { it.toUi() }
                if (rows.isEmpty()) continue
                val parsedDate = page.journalDay?.let { raw ->
                    val s = raw.toString()
                    when (s.length) {
                        8 -> runCatching {
                            LocalDate.of(s.substring(0, 4).toInt(), s.substring(4, 6).toInt(), s.substring(6, 8).toInt())
                        }.getOrNull()
                        else -> runCatching { LocalDate.parse(s) }.getOrNull()
                    }
                }
                val title = when (parsedDate) {
                    yesterday -> "Yesterday"
                    null -> page.title
                    else -> parsedDate.format(shortDateFmt)
                }
                val subtitle = parsedDate?.let { CalendarLayout.formatDaySubtitle(it) } ?: page.title
                sections += JournalSectionUi(
                    pageId = page.id,
                    dateIso = page.journalDay?.toString() ?: page.id,
                    title = title,
                    subtitle = subtitle,
                    isToday = false,
                    blocks = rows
                )
            }
            sections
        }

    suspend fun loadPage(pageId: String, zoomBlockId: String? = null): OpenPageUi? =
        withContext(Dispatchers.IO) {
            val g = graph()
            val page = g.getPage(pageId) ?: return@withContext null
            val window = if (zoomBlockId != null) {
                g.readBlockWindow(zoomBlockId, 0UL, 500UL)
            } else {
                g.readPageWindow(page.id, 0UL, 500UL)
            }
            val blocks = window.rows.map { it.toUi() }
            val zoomRow = zoomBlockId?.let { g.blockRow(it) }

            val docView = if (page.documentMode && zoomBlockId == null) {
                runCatching { g.readDocument(page.id) }.getOrNull()
            } else null

            val props = docView?.properties?.map { PagePropertyUi(it.key, it.value) }
                ?: window.rows.firstOrNull()?.props?.map { PagePropertyUi(it.key, it.value) }
                ?: emptyList()

            val refs = if (zoomBlockId == null && page.showLinkedRefs) {
                g.linkedReferences(page.id).flatMap { group ->
                    group.items.mapNotNull { item ->
                        val row = item.rows.firstOrNull() ?: return@mapNotNull null
                        LinkedRefUi(
                            sourcePageId = group.pageId,
                            sourcePageTitle = group.pageTitle,
                            blockId = item.blockId,
                            snippet = row.renderedContent
                        )
                    }
                }
            } else emptyList()

            OpenPageUi(
                id = page.id,
                title = page.title,
                subtitle = "${blocks.size} blocks",
                isJournal = page.journalDay != null,
                favorite = page.favorite,
                documentMode = page.documentMode,
                properties = props,
                blocks = blocks,
                documentText = docView?.text,
                linkedRefs = refs,
                zoomBlockId = zoomBlockId,
                zoomTitle = zoomRow?.renderedContent
            )
        }

    suspend fun loadPageByTitle(title: String): OpenPageUi = withContext(Dispatchers.IO) {
        val g = graph()
        val existing = g.getPageByTitle(title)
        val pageId = if (existing != null) {
            existing.id
        } else {
            val outcome = g.startPage(title, userMeta("start page"))
            g.getPageByTitle(title)?.id ?: outcome.focusBlockId
        }
        loadPage(pageId) ?: OpenPageUi(
            id = pageId,
            title = title,
            subtitle = "0 blocks",
            isJournal = false,
            favorite = false,
            documentMode = false,
            properties = emptyList(),
            blocks = emptyList(),
            documentText = null,
            linkedRefs = emptyList()
        )
    }

    suspend fun openOrStartJournalDate(date: LocalDate): OpenPageUi = withContext(Dispatchers.IO) {
        val g = graph()
        val iso = date.format(DateTimeFormatter.ISO_LOCAL_DATE)
        val page = g.journalPage(iso) ?: run {
            g.startJournal(iso, userMeta("start journal"))
            g.journalPage(iso)
        }
        page?.let { loadPage(it.id) } ?: OpenPageUi(
            id = iso,
            title = runCatching { journalTitle(iso) }.getOrDefault(iso),
            subtitle = CalendarLayout.formatDaySubtitle(date),
            isJournal = true,
            favorite = false,
            documentMode = false,
            properties = emptyList(),
            blocks = emptyList(),
            documentText = null,
            linkedRefs = emptyList()
        )
    }

    suspend fun loadDayPreview(date: LocalDate): List<String> = withContext(Dispatchers.IO) {
        val g = graph()
        val iso = date.format(DateTimeFormatter.ISO_LOCAL_DATE)
        val page = g.journalPage(iso) ?: return@withContext emptyList()
        g.readPageWindow(page.id, 0UL, 5UL).rows
            .map { it.renderedContent.trim() }
            .filter { it.isNotEmpty() }
    }

    suspend fun loadWrittenJournalDays(): Set<LocalDate> = withContext(Dispatchers.IO) {
        graph().journalActivity().mapNotNull { day ->
            runCatching { LocalDate.parse(day.date) }.getOrNull()
        }.toSet()
    }

    suspend fun loadPageSummaries(): List<PageSummaryUi> = withContext(Dispatchers.IO) {
        graph().listPageSummaries().map { summary ->
            PageSummaryUi(
                id = summary.page.id,
                title = summary.page.title,
                isJournal = summary.page.journalDay != null,
                journalDay = summary.page.journalDay,
                favorite = summary.page.favorite,
                blockCount = summary.blockCount.toInt(),
                updatedAt = summary.page.updatedAt
            )
        }
    }

    suspend fun loadTaskOverview(): Pair<List<TrackedTagUi>, TaskCountsUi> = withContext(Dispatchers.IO) {
        val overview = graph().taskOverview()
        val tags = overview.tags.map { tag ->
            TrackedTagUi(
                pageId = tag.page.id,
                name = tag.page.title,
                isDefault = tag.page.defaultTag,
                counts = tag.counts.toUi()
            )
        }
        tags to overview.counts.toUi()
    }

    suspend fun loadTaskPage(
        tagId: String?,
        state: TaskMarkState?,
        offset: Int,
        limit: Int
    ): Pair<List<TaskItemUi>, Int> = withContext(Dispatchers.IO) {
        val g = graph()
        val tagNameById = g.taskOverview().tags.associate { it.page.id to it.page.title }
        val page = g.taskPage(tagId, state?.toFfi(), false, offset.toUInt(), limit.toUInt())
        val items = page.items.map { item ->
            TaskItemUi(
                blockId = item.row.id,
                version = item.row.version,
                pageId = item.row.pageId,
                source = taskSource(item.pageJournalDay, item.crumbs.firstOrNull()?.label),
                text = item.row.display.runs
                    .filter { it.style !is FfiRunStyle.Marker }
                    .joinToString("") { it.display }
                    .ifBlank { item.row.renderedContent },
                state = item.state.toUi(),
                tags = item.tagIds.mapNotNull { tagNameById[it] }
            )
        }
        items to page.total.toInt()
    }

    suspend fun taskStateOf(blockId: String): TaskMarkState? = withContext(Dispatchers.IO) {
        parseTaskState(graph().blockRow(blockId)?.display?.taskState)
    }

    suspend fun toggleTaskDone(blockId: String, baseVersion: Long) = withContext(Dispatchers.IO) {
        graph().toggleTaskDone(blockId, baseVersion, userMeta("toggle task done"))
    }

    suspend fun search(query: String): List<SearchHitUi> = withContext(Dispatchers.IO) {
        if (query.isBlank()) return@withContext emptyList()
        graph().search(query.trim(), 40U).map { hit ->
            when (hit) {
                is FfiSearchHit.Page -> SearchHitUi(
                    id = "page-${hit.pageId}",
                    pageId = hit.pageId,
                    blockId = null,
                    kind = if (hit.journalDay != null) SearchHitKind.JOURNAL else SearchHitKind.PAGE,
                    segments = hit.highlightedTitle.map { SearchSegmentUi(it.text, it.highlighted) },
                    subtitle = if (hit.backlinkCount > 0U) "${hit.backlinkCount} backlinks" else ""
                )
                is FfiSearchHit.Block -> SearchHitUi(
                    id = "block-${hit.blockId}",
                    pageId = hit.pageId,
                    blockId = hit.blockId,
                    kind = SearchHitKind.BLOCK,
                    segments = hit.snippet.map { SearchSegmentUi(it.text, it.highlighted) },
                    subtitle = hit.pageTitle
                )
            }
        }
    }

    suspend fun appendTodayBlock(text: String = ""): String = withContext(Dispatchers.IO) {
        val g = graph()
        val todayIso = LocalDate.now().format(DateTimeFormatter.ISO_LOCAL_DATE)
        val existing = g.journalPage(todayIso)
        if (existing == null) {
            val outcome = g.startJournal(todayIso, userMeta("start journal"))
            if (text.isNotEmpty()) {
                val row = g.blockRow(outcome.focusBlockId)
                if (row != null) {
                    g.applyOps(
                        listOf(FfiOp.UpdateBlock(row.id, text, row.version)),
                        userMeta("update block")
                    )
                }
            }
            outcome.focusBlockId
        } else {
            val existingRows = g.readPageWindow(existing.id, 0UL, 500UL).rows
            val lastEmpty = existingRows.lastOrNull()?.takeIf { it.rawContent.isBlank() }
            if (lastEmpty != null && text.isEmpty()) {
                lastEmpty.id
            } else {
                g.appendBlock(existing.id, text, userMeta("append block")).focusBlockId
            }
        }
    }

    suspend fun appendBlockToPage(pageId: String, text: String = ""): String = withContext(Dispatchers.IO) {
        graph().appendBlock(pageId, text, userMeta("append block")).focusBlockId
    }

    suspend fun appendChildBlock(pageId: String, parentId: String, text: String = ""): String =
        withContext(Dispatchers.IO) {
            val g = graph()
            val window = g.readBlockWindow(parentId, 0UL, 500UL)
            val lastDirectOrder = window.rows.lastOrNull { it.parentId == parentId }?.orderKey
            val orderKey = orderKeyBetween(lastDirectOrder, null)
            val blockId = newId()
            g.applyOps(
                listOf(FfiOp.InsertBlock(blockId, pageId, parentId, orderKey, text)),
                userMeta("insert child block")
            )
            blockId
        }

    suspend fun updateBlockContent(blockId: String, content: String, expectedVersion: Long, undoGroup: String) =
        withContext(Dispatchers.IO) {
            graph().applyOps(
                listOf(FfiOp.UpdateBlock(blockId, content, expectedVersion)),
                userMeta("edit block", undoGroup)
            )
        }

    suspend fun splitBlock(blockId: String, baseVersion: Long, before: String, after: String): String =
        withContext(Dispatchers.IO) {
            graph().splitBlock(blockId, baseVersion, before, after, userMeta("split block")).focusBlockId
        }

    suspend fun indentBlock(blockId: String, baseVersion: Long) = withContext(Dispatchers.IO) {
        graph().indentBlock(blockId, baseVersion, userMeta("indent block"))
    }

    suspend fun outdentBlock(blockId: String, baseVersion: Long) = withContext(Dispatchers.IO) {
        graph().outdentBlock(blockId, baseVersion, userMeta("outdent block"))
    }

    suspend fun moveBlockUp(blockId: String, baseVersion: Long) = withContext(Dispatchers.IO) {
        graph().moveBlockUp(blockId, baseVersion, userMeta("move block up"))
    }

    suspend fun moveBlockDown(blockId: String, baseVersion: Long) = withContext(Dispatchers.IO) {
        graph().moveBlockDown(blockId, baseVersion, userMeta("move block down"))
    }

    suspend fun toggleCollapsed(blockId: String, collapsed: Boolean) = withContext(Dispatchers.IO) {
        graph().applyOps(listOf(FfiOp.SetCollapsed(blockId, collapsed)), userMeta("toggle collapse"))
    }

    suspend fun setTaskState(blockId: String, baseVersion: Long, state: TaskMarkState?) =
        withContext(Dispatchers.IO) {
            graph().setTaskState(blockId, baseVersion, state?.toFfi(), userMeta("set task state"))
        }

    suspend fun cycleTask(blockId: String, baseVersion: Long) = withContext(Dispatchers.IO) {
        graph().cycleTask(blockId, baseVersion, userMeta("cycle task"))
    }

    suspend fun togglePageFavorite(pageId: String, favorite: Boolean) = withContext(Dispatchers.IO) {
        graph().applyOps(listOf(FfiOp.SetPageFavorite(pageId, favorite)), userMeta("toggle favorite"))
    }

    suspend fun setPageDocumentMode(pageId: String, documentMode: Boolean) = withContext(Dispatchers.IO) {
        graph().setPageDocumentMode(pageId, documentMode, userMeta("toggle document mode"))
    }

    suspend fun undoLast(): Boolean = withContext(Dispatchers.IO) {
        graph().undoLast("me", false) != null
    }

    suspend fun computeCompletions(text: String, caret: Int): List<CompletionSuggestionUi> =
        withContext(Dispatchers.IO) {
            val ctx = completionContext(text, caret.coerceAtLeast(0).toUInt()) ?: return@withContext emptyList()
            val g = graph()
            when (ctx.kind) {
                FfiCompletionKind.PAGE -> g.suggestPages(ctx.query, 8U).map { page ->
                    CompletionSuggestionUi(value = page.title, label = "[[${page.title}]]", isTag = false)
                }
                FfiCompletionKind.TAG -> g.suggestTags(ctx.query, 8U).map { tag ->
                    CompletionSuggestionUi(value = tag.title, label = "#${tag.title}", isTag = true)
                }
                else -> emptyList()
            }
        }

    suspend fun applyCompletionValue(text: String, caret: Int, value: String): Pair<String, Int>? =
        withContext(Dispatchers.IO) {
            val ctx = completionContext(text, caret.coerceAtLeast(0).toUInt()) ?: return@withContext null
            val edit = applyCompletion(text, ctx, value)
            edit.text to edit.caret.toInt()
        }

    suspend fun syncStatus(): FfiSyncStatus = withContext(Dispatchers.IO) {
        graph().syncStatus()
    }

    suspend fun joinIntoNewDatabase(
        path: String,
        treeId: String,
        serverUrl: String,
        token: String,
        graphKey: String,
        graphId: String
    ): Result<Unit> = withContext(Dispatchers.IO) {
        syncMutex.withLock {
            runCatching {
                val cleanUrl = serverUrl.trim()
                val cleanToken = token.trim()
                val cleanKey = graphKey.trim()
                PithGraph.open(path).use { joined ->
                    val status = joined.syncJoin(cleanUrl, cleanToken, cleanKey, graphId.trim())
                    keyStore.saveSyncCredentials(cleanUrl, cleanToken, cleanKey, status.graphId ?: graphId.trim(), treeId)
                    runCatching { joined.syncCycle(cleanUrl, cleanToken, cleanKey) }
                }
                Unit
            }
        }
    }

    suspend fun runSyncCycle(): Result<String> = withContext(Dispatchers.IO) {
        syncMutex.withLock {
            val creds = keyStore.loadSyncCredentials()
                ?: return@withLock Result.failure(IllegalStateException("Sync not configured"))
            runCatching {
                graph().syncCycle(creds.serverUrl, creds.token, creds.graphKey)
                "Synced"
            }
        }
    }

    fun generateSyncKey(): String = syncGenerateKey()

    fun validateSyncKey(raw: String): Boolean = syncValidateKey(raw)

    suspend fun configureAndSync(
        serverUrl: String,
        token: String,
        graphKey: String,
        graphId: String?
    ): Result<String> = withContext(Dispatchers.IO) {
        syncMutex.withLock {
            runCatching {
                val cleanUrl = serverUrl.trim()
                val cleanToken = token.trim()
                val cleanKey = graphKey.trim()
                val cleanGraphId = graphId?.trim()?.ifEmpty { null }

                val g = graph()
                val status = if (cleanGraphId != null) {
                    g.syncJoin(cleanUrl, cleanToken, cleanKey, cleanGraphId)
                } else {
                    g.syncInit(cleanUrl, cleanToken, cleanKey, null)
                }
                keyStore.saveSyncCredentials(cleanUrl, cleanToken, cleanKey, status.graphId ?: cleanGraphId)
                g.syncCycle(cleanUrl, cleanToken, cleanKey)
                "Connected & synced"
            }
        }
    }
}

private fun FfiFlatBlockRow.toUi(): BlockRowUi = BlockRowUi(
    id = id,
    pageId = pageId,
    depth = depth.toInt(),
    content = renderedContent,
    version = version,
    collapsed = collapsed,
    hasChildren = hasChildren,
    taskState = parseTaskState(display.taskState),
    subtaskDone = taskRollup?.done?.toInt() ?: 0,
    subtaskTotal = taskRollup?.total?.toInt() ?: 0,
    runs = display.runs.map { run ->
        DisplayRunUi(
            shown = run.display,
            source = run.source,
            style = run.style.toUi()
        )
    },
    isHeading = kind is FfiBlockKind.Heading
)

private fun parseTaskState(raw: String?): TaskMarkState? = when (raw?.uppercase()) {
    "TODO", "LATER" -> TaskMarkState.TODO
    "DOING", "NOW" -> TaskMarkState.DOING
    "WAITING" -> TaskMarkState.WAITING
    "DONE" -> TaskMarkState.DONE
    "CANCELED" -> TaskMarkState.CANCELED
    else -> null
}

private fun FfiTaskCounts.toUi(): TaskCountsUi = TaskCountsUi(
    todo = todo.toInt(),
    doing = doing.toInt(),
    waiting = waiting.toInt(),
    done = done.toInt(),
    canceled = canceled.toInt()
)

private val taskSourceDateFormat = DateTimeFormatter.ofPattern("EEE, d MMM", java.util.Locale.getDefault())

private fun taskSource(journalDay: Int?, pageTitle: String?): String {
    val date = journalDay?.let { raw ->
        val digits = raw.toString()
        if (digits.length == 8) {
            runCatching {
                LocalDate.of(digits.substring(0, 4).toInt(), digits.substring(4, 6).toInt(), digits.substring(6, 8).toInt())
            }.getOrNull()
        } else null
    }
    return date?.format(taskSourceDateFormat) ?: pageTitle ?: "Page"
}

private fun FfiTaskState.toUi(): TaskMarkState = when (this) {
    FfiTaskState.TODO -> TaskMarkState.TODO
    FfiTaskState.DOING -> TaskMarkState.DOING
    FfiTaskState.WAITING -> TaskMarkState.WAITING
    FfiTaskState.DONE -> TaskMarkState.DONE
    FfiTaskState.CANCELED -> TaskMarkState.CANCELED
}

private fun TaskMarkState.toFfi(): FfiTaskState = when (this) {
    TaskMarkState.TODO -> FfiTaskState.TODO
    TaskMarkState.DOING -> FfiTaskState.DOING
    TaskMarkState.WAITING -> FfiTaskState.WAITING
    TaskMarkState.DONE -> FfiTaskState.DONE
    TaskMarkState.CANCELED -> FfiTaskState.CANCELED
}

private fun FfiRunStyle.toUi(): RunStyleUi = when (this) {
    is FfiRunStyle.Plain -> RunStyleUi.PLAIN
    is FfiRunStyle.Bold -> RunStyleUi.BOLD
    is FfiRunStyle.Italic -> RunStyleUi.ITALIC
    is FfiRunStyle.Strike -> RunStyleUi.STRIKE
    is FfiRunStyle.Highlight -> RunStyleUi.HIGHLIGHT
    is FfiRunStyle.Code -> RunStyleUi.CODE
    is FfiRunStyle.Link -> RunStyleUi.PAGE_LINK
    is FfiRunStyle.Tag -> RunStyleUi.TAG
    is FfiRunStyle.BlockRef -> RunStyleUi.BLOCK_REF
    is FfiRunStyle.ExternalLink -> RunStyleUi.LINK
    is FfiRunStyle.Marker -> RunStyleUi.HIDDEN
    is FfiRunStyle.Bullet -> RunStyleUi.PLAIN
}
