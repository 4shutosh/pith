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
            } catch {
                self.host?.report(error)
            }
        }
        refreshTask = task
        return task
    }

    public func updateDraft(_ text: String, isComposing: Bool = false, immediate: Bool = false) {
        guard view != nil else { return }
        self.isComposing = isComposing
        debounceTask?.cancel()
        debounceTask = nil
        guard !isComposing else { return }
        draftText = text
        if immediate {
            flush()
            return
        }
        let delay = host?.debounceNanoseconds() ?? 0
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    public func flush() {
        debounceTask?.cancel()
        debounceTask = nil
        guard let host, !isComposing, isDirty, let pageId else { return }
        let interval = signposter.beginInterval("save-doc")
        defer { signposter.endInterval("save-doc", interval) }
        do {
            try save(pageId: pageId, host: host)
        } catch FfiError.Core(code: "version_mismatch", _) {
            do {
                let overlapped = adopt(try graph.readDocument(pageId: pageId))
                try save(pageId: pageId, host: host)
                if overlapped {
                    host.notice(Self.conflictNotice)
                }
            } catch {
                host.report(error)
            }
        } catch {
            host.report(error)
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

    func requestFocus() {
        focusRequestSeq &+= 1
    }

    func requestInsertTable() {
        insertTableSeq &+= 1
    }

    private func save(pageId: String, host: Host) throws {
        var overlapped = false
        if baseText != storeText {
            overlapped = adopt(try graph.readDocument(pageId: pageId))
        }
        guard let doc = view, let edit = DocumentEdit.between(baseText, draftText) else {
            if overlapped {
                host.notice(Self.conflictNotice)
            }
            return
        }
        _ = try graph.applyDocumentEdit(
            pageId: pageId,
            base: doc.paragraphs,
            editStart: UInt32(edit.start),
            editEnd: UInt32(edit.end),
            replacement: edit.replacement,
            meta: host.meta("edit document", group(for: edit, in: doc.paragraphs))
        )
        storeText = draftText
        host.didSave()
        host.notice(overlapped ? Self.conflictNotice : nil)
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
