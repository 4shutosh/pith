import Combine
import Foundation
import OSLog
import PithCore

@MainActor
public final class DocumentSession: ObservableObject {
    public struct Host {
        public let meta: (String, String) -> FfiTxMeta
        public let isShowing: (String) -> Bool
        public let didSave: () -> Void
        public let report: (Error) -> Void
        public let notice: (String?) -> Void
        public let debounceNanoseconds: () -> UInt64
    }

    public static let conflictNotice = "This paragraph changed elsewhere while you typed. Both versions are kept."

    @Published public private(set) var view: FfiDocumentView?
    @Published public private(set) var revision: UInt64 = 0
    @Published public private(set) var mapRevision: UInt64 = 0
    @Published public private(set) var focusRequestSeq: UInt64 = 0
    @Published public private(set) var insertTableSeq: UInt64 = 0
    @Published public private(set) var blurRequestSeq: UInt64 = 0
    @Published public private(set) var scrollRequest: AnchorRequest?
    public private(set) var isEditing = false
    public let editingBegan = PassthroughSubject<Void, Never>()
    public private(set) var draftText = ""
    public private(set) var refreshTask: Task<Void, Never>?
    var host: Host?

    private let graph: PithGraph
    private let worker: GraphWorker
    private let signposter = OSSignposter(subsystem: "app.pith", category: "document")
    private var baseText = ""
    private var storeText = ""
    private var generation: UInt64 = 0
    private var typingParagraph: String?
    private var undoGroup = newId()
    private var debounceTask: Task<Void, Never>?
    private var isComposing = false

    init(graph: PithGraph, worker: GraphWorker) {
        self.graph = graph
        self.worker = worker
    }

    public var pageId: String? {
        view?.page.id
    }

    public var isDirty: Bool {
        view != nil && draftText != storeText
    }

    public var blockIds: [String] {
        view?.paragraphs.map(\.blockId) ?? []
    }

    func open(pageId: String) throws -> FfiDocumentView {
        let doc = try graph.readDocument(pageId: pageId)
        generation &+= 1
        view = doc
        baseText = doc.text
        storeText = doc.text
        draftText = doc.text
        typingParagraph = nil
        revision &+= 1
        return doc
    }

    func close() {
        debounceTask?.cancel()
        debounceTask = nil
        generation &+= 1
        view = nil
        draftText = ""
        baseText = ""
        storeText = ""
        typingParagraph = nil
    }

    @discardableResult
    func refresh(pageId: String) -> Task<Void, Never> {
        generation &+= 1
        let expected = generation
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let doc = try await self.worker.run { try $0.readDocument(pageId: pageId) }
                guard expected == self.generation, self.host?.isShowing(pageId) == true else { return }
                if self.adopt(doc) {
                    self.host?.notice(Self.conflictNotice)
                }
            } catch FfiError.Core(code: "not_found", _), FfiError.Core(code: "deleted_entity", _) {
                return
            } catch {
                self.host?.report(error)
            }
        }
        refreshTask = task
        return task
    }

    @discardableResult
    public func updateDraft(_ text: String, isComposing: Bool = false, immediate: Bool = false) -> Int? {
        guard view != nil else { return nil }
        self.isComposing = isComposing
        debounceTask?.cancel()
        debounceTask = nil
        guard !isComposing else { return nil }
        draftText = text
        if immediate {
            return flush(adoptingProjection: true)
        }
        let delay = host?.debounceNanoseconds() ?? 0
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
        return nil
    }

    public func flush() {
        _ = flush(adoptingProjection: false)
    }

    @discardableResult
    private func flush(adoptingProjection: Bool) -> Int? {
        debounceTask?.cancel()
        debounceTask = nil
        guard !isComposing, isDirty else { return nil }
        return saveRecovering(adoptingProjection: adoptingProjection).caret
    }

    private func saveRecovering(adoptingProjection: Bool, exactEdit: DocumentEdit? = nil) -> (ok: Bool, caret: Int?) {
        guard let host, let pageId, view != nil else { return (true, nil) }
        let interval = signposter.beginInterval("save-doc")
        defer { signposter.endInterval("save-doc", interval) }
        do {
            let caret = try save(pageId: pageId, host: host, adoptingProjection: adoptingProjection, exactEdit: exactEdit)
            return (true, caret)
        } catch FfiError.Core(code: "version_mismatch", _),
                FfiError.Core(code: "not_found", _),
                FfiError.Core(code: "deleted_entity", _) {
            do {
                let overlapped = adopt(try graph.readDocument(pageId: pageId))
                let caret = try save(pageId: pageId, host: host, adoptingProjection: adoptingProjection)
                if overlapped {
                    host.notice(Self.conflictNotice)
                }
                return (true, caret)
            } catch FfiError.Core(code: "not_found", _), FfiError.Core(code: "deleted_entity", _) {
                return (false, nil)
            } catch {
                host.report(error)
                return (false, nil)
            }
        } catch {
            host.report(error)
            return (false, nil)
        }
    }

    public func style(_ segment: String, depth: UInt32) -> FfiDocumentParagraphStyle? {
        do {
            return try graph.styleDocumentParagraph(segment: segment, depth: depth)
        } catch {
            host?.report(error)
            return nil
        }
    }

    static func patched(_ doc: FfiDocumentView, with patch: FfiDocumentPatch) -> FfiDocumentView {
        let scalars = doc.text.unicodeScalars
        let from = scalars.index(scalars.startIndex, offsetBy: Int(patch.textStart))
        let to = scalars.index(from, offsetBy: Int(patch.textEnd - patch.textStart))
        let text = String(scalars[..<from]) + patch.text + String(scalars[to...])
        let shift = Int64(patch.text.unicodeScalars.count) - Int64(patch.textEnd - patch.textStart)
        let first = Int(patch.first)
        let after = first + Int(patch.removed)
        let shifted = doc.paragraphs[after...].map { paragraph -> FfiDocumentParagraph in
            var moved = paragraph
            moved.start = UInt32(Int64(paragraph.start) + shift)
            moved.end = UInt32(Int64(paragraph.end) + shift)
            return moved
        }
        return FfiDocumentView(
            page: patch.page,
            properties: patch.properties,
            text: text,
            paragraphs: Array(doc.paragraphs[..<first]) + patch.paragraphs + shifted
        )
    }

    func requestFocus() {
        focusRequestSeq &+= 1
    }

    func requestBlur() {
        guard isEditing else { return }
        blurRequestSeq &+= 1
    }

    public func noteEditing(_ editing: Bool) {
        guard editing != isEditing else { return }
        isEditing = editing
        if editing {
            editingBegan.send()
        }
    }

    func requestInsertTable() {
        insertTableSeq &+= 1
    }

    public func scroll(to offset: UInt32) {
        let nextSeq = (scrollRequest?.seq ?? 0) &+ 1
        scrollRequest = AnchorRequest(offset: offset, seq: nextSeq)
    }

    @discardableResult
    public func commit(_ edit: DocumentEdit, from before: String, to after: String) -> Int? {
        guard let host, let pageId, view != nil else { return nil }
        debounceTask?.cancel()
        debounceTask = nil
        isComposing = false
        draftText = before
        if isDirty {
            let flushed = saveRecovering(adoptingProjection: true)
            guard flushed.ok, !isDirty else { return nil }
        }
        if baseText != storeText {
            do {
                adopt(try graph.readDocument(pageId: pageId))
            } catch {
                host.report(error)
                return nil
            }
        }
        draftText = after
        guard storeText == before, baseText == before else {
            return saveRecovering(adoptingProjection: true).caret
        }
        return saveRecovering(adoptingProjection: true, exactEdit: edit).caret
    }

    private func save(pageId: String, host: Host, adoptingProjection: Bool, exactEdit: DocumentEdit? = nil) throws -> Int? {
        var overlapped = false
        if baseText != storeText {
            overlapped = adopt(try graph.readDocument(pageId: pageId))
        }
        guard let doc = view, let edit = exactEdit ?? DocumentEdit.between(baseText, draftText) else {
            if overlapped {
                host.notice(Self.conflictNotice)
            }
            return nil
        }
        let result = try graph.applyDocumentEdit(
            pageId: pageId,
            base: doc.paragraphs,
            edit: FfiDocumentEdit(start: UInt32(edit.start), end: UInt32(edit.end), replacement: edit.replacement),
            meta: host.meta("edit document", group(for: edit, in: doc.paragraphs)),
            withPatch: adoptingProjection
        )
        storeText = draftText
        let caret = result.caretOffset.map(Int.init)
        if result.applied.txnId == nil {
            adopt(doc)
        } else if adoptingProjection, let patch = result.patch {
            adopt(Self.patched(doc, with: patch))
        }
        host.didSave()
        host.notice(overlapped ? Self.conflictNotice : nil)
        return (adoptingProjection || result.applied.txnId == nil) ? caret : nil
    }

    @discardableResult
    private func adopt(_ doc: FfiDocumentView) -> Bool {
        let unsaved = DocumentEdit.between(storeText, draftText)
        let rebased = unsaved?.rebased(from: storeText, onto: doc.text)
        generation &+= 1
        view = doc
        baseText = doc.text
        storeText = doc.text
        mapRevision &+= 1
        let draft = rebased?.text ?? doc.text
        if draft != draftText {
            draftText = draft
            revision &+= 1
        }
        return rebased?.overlapped ?? false
    }

    private func group(for edit: DocumentEdit, in paragraphs: [FfiDocumentParagraph]) -> String {
        let typing = edit.typingParagraph(in: paragraphs)
        if typing == nil || typing != typingParagraph {
            undoGroup = newId()
        }
        typingParagraph = typing
        return undoGroup
    }
}
