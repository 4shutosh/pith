import Foundation
import PithCore

@MainActor
public final class UnlinkedReferencesModel: ObservableObject {
    @Published public private(set) var refs: [FfiUnlinkedRef] = []
    @Published public private(set) var pageId: String?

    public init() {}

    public func isLoaded(for pageId: String) -> Bool {
        self.pageId == pageId
    }

    public func refs(for pageId: String) -> [FfiUnlinkedRef] {
        self.pageId == pageId ? refs : []
    }

    func show(_ refs: [FfiUnlinkedRef], for pageId: String) {
        if self.refs != refs {
            self.refs = refs
        }
        if self.pageId != pageId {
            self.pageId = pageId
        }
    }
}
