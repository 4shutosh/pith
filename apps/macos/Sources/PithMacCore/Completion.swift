import PithCore

public struct CompletionItem: Equatable {
    public let label: String
    public let detail: String?
    public let value: String
    public let isNew: Bool
    public let slash: FfiSlashCommand?

    public init(label: String, detail: String?, value: String, isNew: Bool, slash: FfiSlashCommand? = nil) {
        self.label = label
        self.detail = detail
        self.value = value
        self.isNew = isNew
        self.slash = slash
    }
}

public struct CompletionState: Equatable {
    public let context: FfiCompletionContext
    public let items: [CompletionItem]
    public var selected: Int

    public init(context: FfiCompletionContext, items: [CompletionItem], selected: Int) {
        self.context = context
        self.items = items
        self.selected = selected
    }
}

struct BlockCompletionJob {
    let context: FfiCompletionContext
    let editing: String?
    let ticket: UInt64
}

public struct CompletionTrigger: Equatable {
    public let kind: FfiCompletionKind
    public let start: UInt32

    public init(_ context: FfiCompletionContext) {
        kind = context.kind
        start = context.start
    }
}

public struct CompletionDismissal: Equatable {
    private var dismissed: CompletionTrigger?

    public init() {}

    public mutating func dismiss(_ context: FfiCompletionContext?) {
        dismissed = context.map(CompletionTrigger.init)
    }

    public func isOpen(for context: FfiCompletionContext?) -> Bool {
        guard let context else { return false }
        return dismissed != CompletionTrigger(context)
    }

    public mutating func allows(_ context: FfiCompletionContext?) -> Bool {
        guard let context else {
            dismissed = nil
            return false
        }
        if dismissed == CompletionTrigger(context) {
            return false
        }
        dismissed = nil
        return true
    }
}
