import AppKit
import PithCore
@testable import PithMacCore
import XCTest

@MainActor
final class DocumentModeTests: XCTestCase {
    private func makeController() throws -> OutlinerController {
        let graph = try PithGraph.openInMemory()
        return try OutlinerController(graph: graph, shortcuts: ShortcutStore(defaults: try TestDefaults.make(self)))
    }

    func testConvertOutlineToDocumentAndBackAndJournalGuard() async throws {
        let controller = try makeController()
        controller.openTodayJournal()
        XCTAssertFalse(controller.isAvailable(.convertToDocument))
        XCTAssertFalse(controller.isAvailable(.convertToOutline))

        let started = try controller.graph.startPage(
            title: "Spec",
            meta: FfiTxMeta(writer: .user, actor: "me", session: nil, summary: "start", undoGroup: nil)
        )
        let page = try XCTUnwrap(try controller.graph.getPageByTitle(title: "Spec"))
        _ = try controller.graph.applyOps(
            ops: [.updateBlock(id: started.focusBlockId, content: "# Spec", expectedVersion: 1)],
            meta: FfiTxMeta(writer: .user, actor: "me", session: nil, summary: "edit", undoGroup: nil)
        )
        controller.applyChanges()
        controller.selectPage(page.id)

        XCTAssertFalse(controller.isDocumentPage)
        XCTAssertTrue(controller.isAvailable(.convertToDocument))
        XCTAssertFalse(controller.isAvailable(.convertToOutline))
        XCTAssertTrue(controller.isAvailable(.expandAll))

        controller.perform(.convertToDocument)
        XCTAssertTrue(controller.isDocumentPage)
        XCTAssertFalse(controller.isAvailable(.convertToDocument))
        XCTAssertTrue(controller.isAvailable(.convertToOutline))
        XCTAssertFalse(controller.isAvailable(.expandAll))
        XCTAssertTrue(controller.isAvailable(.bold))
        for blockOnly in [AppAction.cycleTask, .moveBlockUp, .moveBlockDown, .toggleBlockCollapse, .copyBlockMarkdown] {
            XCTAssertFalse(controller.isAvailable(blockOnly), "\(blockOnly)")
        }
        XCTAssertEqual(controller.document.view?.text, "# Spec")

        controller.document.updateDraft("# Spec\n\nSecond paragraph", immediate: true)
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.paragraphs.count, 2)
        XCTAssertEqual(controller.document.view?.paragraphs.first?.blockId, started.focusBlockId)

        controller.updateFindQuery("Second")
        XCTAssertEqual(controller.find.matches.count, 1)
        XCTAssertEqual(controller.find.matches.first?.start, 0)
        XCTAssertEqual(controller.find.matches.first?.len, 6)

        controller.undo()
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.text, "# Spec")

        controller.perform(.convertToOutline)
        XCTAssertFalse(controller.isDocumentPage)
        XCTAssertEqual(controller.rows.count, 1)
        XCTAssertEqual(controller.rows.first?.renderedContent, "# Spec")
    }

    func testDocumentStyleHidesMarkersWhenInactiveAndShowsWhenActive() throws {
        let graph = try PithGraph.openInMemory()
        let text = "Hello **bold** world"
        let style = try graph.styleDocumentParagraph(segment: text, depth: 0)

        let inactiveStorage = NSTextStorage(string: text)
        DocumentStyle.applyParagraph(
            DocumentLook(style),
            to: inactiveStorage,
            paragraphRange: NSRange(location: 0, length: inactiveStorage.length),
            activeLine: nil
        )
        XCTAssertEqual(inactiveStorage.attribute(.pithHidden, at: 6, effectiveRange: nil) as? Bool, true)
        XCTAssertNil(inactiveStorage.attribute(.pithHidden, at: 8, effectiveRange: nil))

        let activeStorage = NSTextStorage(string: text)
        DocumentStyle.applyParagraph(
            DocumentLook(style),
            to: activeStorage,
            paragraphRange: NSRange(location: 0, length: activeStorage.length),
            activeLine: NSRange(location: 0, length: activeStorage.length)
        )
        XCTAssertNil(activeStorage.attribute(.pithHidden, at: 6, effectiveRange: nil))
        XCTAssertEqual(activeStorage.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor, Theme.nsBracket)
    }

    func testBackgroundMarkdownImportArrivesViaChangeFeed() async throws {
        let controller = try makeController()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pith-swift-md-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "# Imported Note\n\nBody paragraph.".write(
            to: dir.appendingPathComponent("Imported Note.md"),
            atomically: true,
            encoding: .utf8
        )

        controller.startMarkdownImport(sourcePath: dir.path)
        for _ in 0..<100 {
            if !controller.transfer.isRunning {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard case let .finished(summary) = controller.transfer.phase else {
            return XCTFail("expected finished transfer, got \(controller.transfer.phase)")
        }
        XCTAssertEqual(summary.kind, .importMarkdown)
        let imported = controller.library.byId.values.first(where: { $0.title == "Imported Note" })
        XCTAssertNotNil(imported)
        XCTAssertEqual(imported?.documentMode, true)
    }

    private func makeDocument(_ text: String) throws -> (OutlinerController, String) {
        let controller = try makeController()
        let meta = FfiTxMeta(writer: .user, actor: "me", session: nil, summary: "seed", undoGroup: nil)
        _ = try controller.graph.startPage(title: "Doc", meta: meta)
        let page = try XCTUnwrap(try controller.graph.getPageByTitle(title: "Doc"))
        _ = try controller.graph.setPageDocumentMode(pageId: page.id, documentMode: true, meta: meta)
        let empty = try controller.graph.readDocument(pageId: page.id)
        _ = try controller.graph.applyDocumentEdit(pageId: page.id, base: empty.paragraphs, edit: FfiDocumentEdit(start: 0, end: 0, replacement: text), meta: meta, withPatch: false)
        controller.applyChanges()
        controller.selectPage(page.id)
        return (controller, page.id)
    }

    private func agentEdit(_ controller: OutlinerController, paragraph index: Int, to content: String) throws {
        let para = try XCTUnwrap(controller.document.view?.paragraphs[index])
        _ = try controller.graph.applyOps(
            ops: [.updateBlock(id: para.blockId, content: content, expectedVersion: nil)],
            meta: FfiTxMeta(writer: .agent, actor: "agent", session: nil, summary: "agent edit", undoGroup: nil)
        )
    }

    func testStructuralEditsKeepTheSessionsViewIdenticalToAFreshRead() throws {
        let (controller, pageId) = try makeDocument("One\n\nTwo\n\nThree")
        let session = controller.document
        let steps: [(DocumentEdit, String)] = [
            (DocumentEdit(start: 8, end: 8, replacement: "\n\n"), "One\n\nTwo\n\n\n\nThree"),
            (DocumentEdit(start: 9, end: 9, replacement: "\nx\n"), "One\n\nTwo\n\nx\n\n\n\nThree"),
            (DocumentEdit(start: 3, end: 4, replacement: ""), "One\nTwo\n\nx\n\n\n\nThree"),
            (DocumentEdit(start: 9, end: 14, replacement: ""), "One\nTwo\n\nThree"),
        ]
        for (edit, expected) in steps {
            let before = session.draftText
            let after = try XCTUnwrap(edit.applied(to: before))
            session.commit(edit, from: before, to: after)
            let fresh = try controller.graph.readDocument(pageId: pageId)
            XCTAssertEqual(fresh.text, expected)
            XCTAssertEqual(session.view?.text, fresh.text)
            XCTAssertEqual(session.view?.paragraphs.map { [$0.blockId, "\($0.start)", "\($0.end)", "\($0.version)"] }, fresh.paragraphs.map { [$0.blockId, "\($0.start)", "\($0.end)", "\($0.version)"] })
            XCTAssertEqual(session.draftText, expected)
        }
    }

    func testCommitRecoversFromVersionMismatchWithoutReportingAnError() throws {
        let (controller, pageId) = try makeDocument("One\n\nTwo")
        let session = controller.document
        let doc = try XCTUnwrap(session.view)
        let agentMeta = FfiTxMeta(writer: .agent, actor: "agent:test", session: nil, summary: "agent edit", undoGroup: nil)
        _ = try controller.graph.applyOps(
            ops: [.updateBlock(id: doc.paragraphs[0].blockId, content: "Oxe", expectedVersion: doc.paragraphs[0].version)],
            meta: agentMeta
        )
        let edit = DocumentEdit(start: 0, end: 3, replacement: "Mine\n\nInserted")
        let after = try XCTUnwrap(edit.applied(to: "One\n\nTwo"))
        session.commit(edit, from: "One\n\nTwo", to: after)

        XCTAssertEqual(controller.errorMessage, DocumentSession.conflictNotice)
        let fresh = try controller.graph.readDocument(pageId: pageId)
        XCTAssertEqual(fresh.text, "OxeMine\n\nInserted\n\nTwo")
    }

    func testOutOfBoundsEditApplicationAndCompositionReturnNilInsteadOfCrashing() {
        let edit = DocumentEdit(start: 10, end: 12, replacement: "x")
        XCTAssertNil(edit.applied(to: "short"))
        XCTAssertNil(DocumentEdit.compose([(before: "short", edit: edit)]))
        XCTAssertNil(DocumentEdit(start: 5, end: 3, replacement: "x").applied(to: "abcdef"))
    }

    func testCommitReturnsCoreCaretOffsetDirectly() throws {
        let (controller, _) = try makeDocument("One\n\nTwo")
        let session = controller.document
        let edit = DocumentEdit(start: 3, end: 3, replacement: "\n\n")
        let caret = session.commit(edit, from: "One\n\nTwo", to: try XCTUnwrap(edit.applied(to: "One\n\nTwo")))
        XCTAssertEqual(caret, 5)
    }

    func testCommitReportsAnErrorOnlyOnceWhenLeadingFlushFails() throws {
        let (controller, pageId) = try makeDocument("One\n\nTwo")
        let session = controller.document
        var reportedErrors = 0
        let originalHost = try XCTUnwrap(session.host)
        session.host = DocumentSession.Host(
            meta: originalHost.meta,
            isShowing: originalHost.isShowing,
            didSave: originalHost.didSave,
            report: { error in
                reportedErrors += 1
                originalHost.report(error)
            },
            notice: originalHost.notice,
            debounceNanoseconds: originalHost.debounceNanoseconds
        )
        let page = try XCTUnwrap(try controller.graph.getPage(id: pageId))
        _ = try controller.graph.applyOps(
            ops: [.deletePage(id: pageId, expectedVersion: page.version)],
            meta: FfiTxMeta(writer: .agent, actor: "agent:test", session: nil, summary: "delete", undoGroup: nil)
        )
        let edit = DocumentEdit(start: 4, end: 4, replacement: "\n\n")
        let caret = session.commit(edit, from: "One!\n\nTwo", to: "One!\n\n\n\nTwo")
        XCTAssertNil(caret)
        XCTAssertEqual(reportedErrors, 1)
    }

    func testTwoEditsInARowComposeIntoTheOneEditTheyMakeTogether() {
        let removeThenInsert = DocumentEdit.compose([
            (before: "Q?\n\nかなWhy", edit: DocumentEdit(start: 4, end: 6, replacement: "")),
            (before: "Q?\n\nWhy", edit: DocumentEdit(start: 3, end: 3, replacement: "\n仮名\n")),
        ])
        XCTAssertEqual(removeThenInsert?.before, "Q?\n\nかなWhy")
        XCTAssertEqual(removeThenInsert?.edit, DocumentEdit(start: 3, end: 6, replacement: "\n仮名\n\n"))
        XCTAssertEqual(removeThenInsert?.edit.applied(to: "Q?\n\nかなWhy"), "Q?\n\n仮名\n\nWhy")

        let typedThenPaired = DocumentEdit.compose([
            (before: "a🙂b", edit: DocumentEdit(start: 2, end: 2, replacement: "(")),
            (before: "a🙂(b", edit: DocumentEdit(start: 3, end: 3, replacement: ")")),
        ])
        XCTAssertEqual(typedThenPaired?.edit, DocumentEdit(start: 2, end: 2, replacement: "()"))

        XCTAssertNil(DocumentEdit.compose([
            (before: "one", edit: DocumentEdit(start: 3, end: 3, replacement: "!")),
            (before: "other", edit: DocumentEdit(start: 0, end: 0, replacement: "x")),
        ]))
    }

    func testTheEditBetweenTwoTextsIsTheChangedRangeInScalars() {
        XCTAssertNil(DocumentEdit.between("same", "same"))
        XCTAssertEqual(DocumentEdit.between("one two", "one 2 two"), DocumentEdit(start: 4, end: 4, replacement: "2 "))
        XCTAssertEqual(DocumentEdit.between("a🙂b", "a🙂xb"), DocumentEdit(start: 2, end: 2, replacement: "x"))
        XCTAssertEqual(DocumentEdit.between("aaa", "aa"), DocumentEdit(start: 2, end: 3, replacement: ""))
        XCTAssertEqual(DocumentEdit.between("A\n\nB", "A B"), DocumentEdit(start: 1, end: 3, replacement: " "))
    }

    func testACaretKeepsItsPlaceWhenTextChangesElsewhere() {
        XCTAssertEqual(DocumentEdit.mapOffset(2, from: "ab cd", to: "ab XX cd"), 2)
        XCTAssertEqual(DocumentEdit.mapOffset(4, from: "ab cd", to: "XX ab cd"), 7)
        XCTAssertEqual(DocumentEdit.mapOffset(4, from: "ab cd ef", to: "ab Q ef"), 4)
        XCTAssertEqual(DocumentEdit.mapOffset(9, from: "ab", to: "abc"), 2)
    }

    func testOnlyAnEditInsideOneParagraphCountsAsTyping() throws {
        let (controller, _) = try makeDocument("First\n\nSecond")
        let paragraphs = try XCTUnwrap(controller.document.view?.paragraphs)
        XCTAssertEqual(DocumentEdit(start: 3, end: 3, replacement: "x").typingParagraph(in: paragraphs), paragraphs[0].blockId)
        XCTAssertEqual(DocumentEdit(start: 13, end: 13, replacement: "!").typingParagraph(in: paragraphs), paragraphs[1].blockId)
        XCTAssertNil(DocumentEdit(start: 3, end: 3, replacement: "\n\n").typingParagraph(in: paragraphs))
        XCTAssertNil(DocumentEdit(start: 4, end: 8, replacement: "").typingParagraph(in: paragraphs))
    }

    func testAnAgentEditShowsUpWhenNothingIsUnsaved() async throws {
        let (controller, _) = try makeDocument("First\n\nSecond")
        let revision = controller.document.revision
        try agentEdit(controller, paragraph: 1, to: "Second, edited by an agent")
        controller.applyChanges()
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.text, "First\n\nSecond, edited by an agent")
        XCTAssertEqual(controller.document.draftText, "First\n\nSecond, edited by an agent")
        XCTAssertGreaterThan(controller.document.revision, revision)
    }

    func testUnsavedTypingAndAnAgentEditToAnotherParagraphBothSurvive() async throws {
        let (controller, pageId) = try makeDocument("First\n\nSecond")
        controller.document.updateDraft("First typed\n\nSecond")
        try agentEdit(controller, paragraph: 1, to: "Second by agent")
        controller.applyChanges()
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.draftText, "First typed\n\nSecond by agent")
        controller.document.flush()
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "First typed\n\nSecond by agent")
        XCTAssertEqual(controller.document.draftText, "First typed\n\nSecond by agent")
    }

    func testUnsavedTypingAndAnAgentEditToTheSameParagraphAreMergedNeverOverwritten() throws {
        let (controller, pageId) = try makeDocument("First\n\nSecond")
        controller.document.updateDraft("First typed\n\nSecond")
        try agentEdit(controller, paragraph: 0, to: "First by agent")
        controller.document.flush()
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "First typed by agent\n\nSecond")
        XCTAssertEqual(controller.document.draftText, "First typed by agent\n\nSecond")
        XCTAssertNil(controller.errorMessage)

        controller.document.updateDraft("Hi typed by agent\n\nSecond")
        try agentEdit(controller, paragraph: 0, to: "Fist typed by agent")
        controller.document.flush()
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "FistHi typed by agent\n\nSecond")
        XCTAssertNotNil(controller.errorMessage)

        controller.document.updateDraft("FistHi typed by agent\n\nSecond!")
        controller.document.flush()
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "FistHi typed by agent\n\nSecond!")
    }

    func testRebasingMovesAnEditPastChangesAndKeepsBothSidesWhenTheyOverlap() {
        let insert = DocumentEdit(start: 5, end: 5, replacement: " typed")
        XCTAssertEqual(insert.rebased(from: "First\n\nSecond", onto: "Intro\n\nFirst\n\nSecond").text, "Intro\n\nFirst typed\n\nSecond")
        XCTAssertFalse(insert.rebased(from: "First\n\nSecond", onto: "Intro\n\nFirst\n\nSecond").overlapped)
        let replace = DocumentEdit(start: 0, end: 5, replacement: "Hi")
        let merged = replace.rebased(from: "First\n\nSecond", onto: "Fist\n\nSecond")
        XCTAssertEqual(merged.text, "FistHi\n\nSecond")
        XCTAssertTrue(merged.overlapped)
    }

    func testCompositionTextIsNeverSaved() throws {
        let (controller, pageId) = try makeDocument("First")
        controller.document.updateDraft("First かな", isComposing: true)
        controller.document.flush()
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "First")
        controller.document.updateDraft("First 仮名")
        controller.document.flush()
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "First 仮名")
    }

    func testTypingThenSplittingThenTypingUndoesOneStepAtATime() async throws {
        let (controller, pageId) = try makeDocument("Alpha")
        controller.document.updateDraft("Alpha b", immediate: true)
        controller.document.updateDraft("Alpha be", immediate: true)
        controller.document.updateDraft("Alpha be\n\n", immediate: true)
        let afterSplit = "Alpha be\n\n"
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.text, afterSplit)
        controller.document.updateDraft("Alpha be\n\nGamma", immediate: true)
        XCTAssertEqual(try controller.graph.readDocument(pageId: pageId).text, "Alpha be\n\nGamma")

        controller.undo()
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.text, afterSplit)
        XCTAssertEqual(controller.document.draftText, afterSplit)
        controller.undo()
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.text, "Alpha be")
        controller.undo()
        await controller.document.refreshTask?.value
        XCTAssertEqual(controller.document.view?.text, "Alpha")
    }

    func testOnlyTheCaretLineShowsItsMarkersAndEveryLineShowsItsBullet() throws {
        let graph = try PithGraph.openInMemory()
        let text = "- one **a**\n- two **b**"
        let style = try graph.styleDocumentParagraph(segment: text, depth: 0)
        let storage = NSTextStorage(string: text)
        let caretLine = DocumentStyle.caretLine(at: 15, in: text)
        XCTAssertEqual(caretLine, NSRange(location: 12, length: 11))
        DocumentStyle.applyParagraph(
            DocumentLook(style),
            to: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            activeLine: caretLine
        )
        XCTAssertEqual(storage.attribute(.pithBullet, at: 0, effectiveRange: nil) as? Int, BulletShape.disc.rawValue)
        XCTAssertEqual(storage.attribute(.pithHidden, at: 6, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(storage.attribute(.pithBullet, at: 12, effectiveRange: nil) as? Int, BulletShape.disc.rawValue)
        XCTAssertNil(storage.attribute(.pithHidden, at: 18, effectiveRange: nil))
    }

    func testAHeadingOnALaterLineOfAParagraphIsStyledAsAHeading() throws {
        let graph = try PithGraph.openInMemory()
        let text = "Intro\n## Two\n#### Four"
        let style = try graph.styleDocumentParagraph(segment: text, depth: 0)
        let storage = NSTextStorage(string: text)
        DocumentStyle.applyParagraph(
            DocumentLook(style),
            to: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            activeLine: nil
        )
        let font = { (at: Int) in (storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont)?.pointSize ?? 0 }
        XCTAssertEqual(font(0), BlockStyle.fontSize, accuracy: 0.1)
        XCTAssertEqual(font(9), TypeScale.searchInput, accuracy: 0.1)
        XCTAssertEqual(storage.attribute(.pithHidden, at: 6, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(font(20), TypeScale.block, accuracy: 0.1)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 20, effectiveRange: nil) as? NSColor, Theme.nsTextSecondary)
    }

    func testTableColumnsKeepTheirWidthWhenTheyFitAndShrinkAboveAFloorWhenNot() {
        XCTAssertEqual(TableLayout.columnWidths(natural: [80, 120], available: 400, minimum: 48), [80, 120])
        let shrunk = TableLayout.columnWidths(natural: [100, 300], available: 200, minimum: 48)
        XCTAssertEqual(shrunk[0], 48 + 52.0 / 304.0 * 104.0, accuracy: 0.001)
        XCTAssertEqual(shrunk[1], 48 + 252.0 / 304.0 * 104.0, accuracy: 0.001)
        XCTAssertEqual(shrunk.reduce(0, +), 200, accuracy: 0.001)
    }

    func testATableAndARenderedDiagramReplaceTheirSourceUntilTheCaretIsInThem() throws {
        let graph = try PithGraph.openInMemory()
        let text = "| A | B |\n| - | - |\n| 1 | 2 |\n```mermaid\ngraph TD\n```"
        let style = try graph.styleDocumentParagraph(segment: text, depth: 0)
        XCTAssertEqual(style.tables.count, 1)
        XCTAssertEqual(style.diagrams.map(\.source), ["graph TD"])
        let paint = { (activeLine: NSRange?, outcome: MermaidRenderer.Outcome?) -> NSTextStorage in
            let storage = NSTextStorage(string: text)
            DocumentStyle.applyParagraph(
                DocumentLook(style),
                to: storage,
                paragraphRange: NSRange(location: 0, length: storage.length),
                activeLine: activeLine,
                rendering: DocumentRendering(width: 400) { _ in outcome }
            )
            return storage
        }
        let idle = paint(nil, .failure("bad"))
        let table = try XCTUnwrap(idle.attribute(.pithReplacement, at: 0, effectiveRange: nil) as? BlockReplacement)
        XCTAssertEqual(table.height, 2 * DocumentLayout.tableRowHeight + 1)
        XCTAssertEqual(idle.attribute(.pithHidden, at: 12, effectiveRange: nil) as? Bool, true)
        let diagram = try XCTUnwrap(idle.attribute(.pithReplacement, at: 30, effectiveRange: nil) as? BlockReplacement)
        guard case .diagramError("bad") = diagram.content else { return XCTFail("expected the render error") }

        let editingTable = paint(NSRange(location: 10, length: 9), .failure("bad"))
        XCTAssertNil(editingTable.attribute(.pithReplacement, at: 0, effectiveRange: nil))
        XCTAssertNotNil(editingTable.attribute(.pithReplacement, at: 30, effectiveRange: nil))

        let pending = paint(nil, nil)
        XCTAssertNil(pending.attribute(.pithReplacement, at: 30, effectiveRange: nil))
    }

    func testInsertTableIsOfferedOnlyOnDocumentPages() throws {
        let (controller, _) = try makeDocument("Notes")
        XCTAssertTrue(controller.isAvailable(.insertTable))
        let before = controller.document.insertTableSeq
        controller.perform(.insertTable)
        XCTAssertEqual(controller.document.insertTableSeq, before + 1)
        controller.perform(.convertToOutline)
        XCTAssertFalse(controller.isAvailable(.insertTable))
    }

    func testLeadingPropertiesArePageMetadataNotEditableText() throws {
        let (controller, _) = try makeDocument("status:: draft\nowner:: me\n\nBody")
        XCTAssertEqual(controller.document.view?.text, "Body")
        XCTAssertEqual(controller.document.view?.properties.map(\.key), ["status", "owner"])
        XCTAssertEqual(controller.document.draftText, "Body")
    }
}
