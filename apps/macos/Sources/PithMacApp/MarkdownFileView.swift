import AppKit
import Combine
import PithCore
import PithMacCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum MarkdownAssociation {
    enum Outcome: Equatable {
        case claimed
        case alreadyDefault
        case needsInstalledApp
        case failed(String)

        var message: String {
            switch self {
            case .claimed: return "Markdown files now open in Pith"
            case .alreadyDefault: return "Pith already opens Markdown files"
            case .needsInstalledApp: return "Install Pith.app first, then make it the default from there"
            case let .failed(reason): return "Couldn't change the default app: \(reason)"
            }
        }
    }

    static let contentType = UTType("net.daringfireball.markdown")
        ?? UTType(filenameExtension: "md")
        ?? .plainText

    static var appURL: URL? {
        let url = Bundle.main.bundleURL
        return url.pathExtension == "app" ? url : nil
    }

    static var isDefault: Bool {
        guard let appURL else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: contentType)?.standardizedFileURL == appURL.standardizedFileURL
    }

    static func claim(completion: @escaping (Outcome) -> Void) {
        guard let appURL else {
            completion(.needsInstalledApp)
            return
        }
        guard !isDefault else {
            completion(.alreadyDefault)
            return
        }
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: contentType) { error in
            Task { @MainActor in
                completion(error.map { .failed($0.localizedDescription) } ?? .claimed)
            }
        }
    }

    static func pickFile(onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Open Markdown File"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let types = MarkdownLink.fileExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty {
            panel.allowedContentTypes = types
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in onSelect(url.path) }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }
}

struct MarkdownFileView: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var model: MarkdownFileModel
    @ObservedObject var find: FindState
    let contentLeading: CGFloat
    let contentWidth: CGFloat

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScreenHeader(title: model.name) {
                        Text(model.folder)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } trailing: {
                        EmptyView()
                    }
                    .padding(.bottom, 28)

                    if let failure = model.failure {
                        Text(failure)
                            .font(Typography.ui(TypeScale.listRow))
                            .foregroundColor(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let file = model.file {
                        if !file.properties.isEmpty {
                            PropertyChipsRow(props: file.properties, onEdit: nil)
                                .padding(.bottom, 16)
                        }
                        if file.text.isEmpty {
                            Text("This file is empty.")
                                .font(Typography.ui(TypeScale.block))
                                .foregroundColor(Theme.textTertiary)
                        } else {
                            MarkdownFileText(
                                controller: controller,
                                file: file,
                                revision: model.revision,
                                anchor: model.anchorRequest,
                                find: find,
                                width: contentWidth,
                                onOpenDiagram: { model.zoomedDiagram = $0 }
                            )
                            .frame(width: contentWidth, alignment: .leading)
                        }
                    }
                }
                .frame(width: contentWidth, alignment: .leading)
                .padding(.leading, contentLeading)
                .padding(.top, EditorLayout.contentTop)
                .padding(.bottom, 140)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(model.path)

            if find.isOpen {
                FindBar(controller: controller, find: find)
                    .padding(.top, 12)
                    .padding(.trailing, 24)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(5)
            }

            if let zoomedDiagram = model.zoomedDiagram {
                DiagramZoom(image: zoomedDiagram) { model.zoomedDiagram = nil }
                    .transition(.opacity)
                    .zIndex(6)
            }
        }
        .animation(Motion.fast, value: find.isOpen)
        .animation(Motion.fast, value: model.zoomedDiagram)
    }
}

struct MarkdownFileText: NSViewRepresentable {
    let controller: OutlinerController
    let file: FfiMarkdownFile
    let revision: UInt64
    let anchor: AnchorRequest?
    @ObservedObject var find: FindState
    let width: CGFloat
    var onOpenDiagram: (NSImage) -> Void = { _ in }
    @Environment(\.colorScheme) private var colorScheme

    struct Signature: Equatable {
        let revision: UInt64
        let width: CGFloat
        let colorScheme: ColorScheme
        let findOpen: Bool
        let matches: [FfiPageMatch]
        let activeIndex: Int

        func movedOnlyActiveMatch(to next: Signature) -> Bool {
            activeIndex != next.activeIndex && revision == next.revision && width == next.width
                && colorScheme == next.colorScheme && findOpen == next.findOpen && matches == next.matches
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> DocumentTextView {
        let view = DocumentTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: max(width, 120), height: .greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.selectedTextAttributes = [.backgroundColor: Theme.nsSelection]
        context.coordinator.wire(view, controller: controller)
        return view
    }

    func updateNSView(_ view: DocumentTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.controller = controller
        coordinator.onOpenDiagram = onOpenDiagram
        view.selectedTextAttributes = [.backgroundColor: Theme.nsSelection]
        let targetWidth = max(width, 120)
        if let container = view.textContainer, abs(container.containerSize.width - targetWidth) > 0.5 {
            container.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
        }
        let signature = Signature(
            revision: revision,
            width: targetWidth,
            colorScheme: colorScheme,
            findOpen: find.isOpen,
            matches: find.matches,
            activeIndex: find.activeIndex
        )
        if coordinator.signature != signature {
            let previous = coordinator.signature
            coordinator.signature = signature
            if previous?.revision != revision {
                coordinator.load(file, into: view)
            }
            let before = coordinator.matches
            coordinator.matches = find.isOpen ? Coordinator.ranges(of: find.matches, activeIndex: find.activeIndex, in: file.text) : []
            if let previous, previous.movedOnlyActiveMatch(to: signature) {
                coordinator.paint(view, .slots(coordinator.slots(holdingActiveOf: before, coordinator.matches)))
            } else {
                coordinator.paint(view)
            }
            let findMoved = previous?.matches != signature.matches || previous?.activeIndex != signature.activeIndex
            if findMoved, let active = coordinator.matches.first(where: \.isActive) {
                view.scrollRangeToVisible(NSRange(location: active.startUTF16, length: active.lengthUTF16))
            }
        }
        if coordinator.anchorSeq != anchor?.seq {
            coordinator.anchorSeq = anchor?.seq
            if let anchor {
                DispatchQueue.main.async { [weak view] in
                    guard let view else { return }
                    coordinator.scroll(toScalar: Int(anchor.offset), in: view)
                }
            }
        }
    }

    @MainActor
    final class Coordinator {
        typealias Match = (startUTF16: Int, lengthUTF16: Int, isActive: Bool)

        enum Repaint {
            case all
            case diagrams(source: String?)
            case slots(Set<Int>)
        }

        var controller: OutlinerController?
        var onOpenDiagram: ((NSImage) -> Void)?
        var signature: Signature?
        var anchorSeq: UInt64?
        var matches: [Match] = []
        private var slots: [(range: NSRange, look: DocumentLook)] = []
        private weak var textView: DocumentTextView?
        private var renderSubscription: AnyCancellable?

        func wire(_ view: DocumentTextView, controller: OutlinerController) {
            self.controller = controller
            textView = view
            renderSubscription = NotificationCenter.default
                .publisher(for: MermaidRenderer.didRender, object: MermaidRenderer.shared)
                .receive(on: RunLoop.main)
                .sink { [weak self] note in
                    guard let self, let view = self.textView else { return }
                    self.paint(view, .diagrams(source: note.userInfo?[MermaidRenderer.renderedSource] as? String))
                }
            view.onOpenPage = { [weak self] id in
                self?.controller?.openPage(id: id)
            }
            view.onRestoreDeletedPage = { [weak self] id, title in
                self?.controller?.pendingPageRestore = (id: id, title: title)
            }
            view.onOpenBlockRef = { [weak self] id in
                self?.controller?.openBlock(id: id)
            }
            view.onHoverPreview = { [weak self] target in
                switch target {
                case let .page(id): return self?.controller?.previewPage(id: id)
                case let .block(id): return self?.controller?.previewBlock(id: id)
                }
            }
            view.onOpenDiagram = { [weak self] image in
                self?.onOpenDiagram?(image)
            }
            view.onOpenExternal = { [weak self] raw in
                guard let url = self?.controller?.followFileLink(raw) else { return }
                if url.isFileURL {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        func load(_ file: FfiMarkdownFile, into view: DocumentTextView) {
            guard let storage = view.textStorage else { return }
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: file.text)
            let bounds = file.paragraphs.flatMap { [Int($0.start), Int($0.end)] }
            let offsets = TextOffsets.utf16(fromAscendingScalars: bounds, in: file.text)
            slots = file.paragraphs.enumerated().map { index, paragraph in
                let start = offsets[index * 2]
                return (NSRange(location: start, length: max(offsets[index * 2 + 1] - start, 0)), DocumentLook(paragraph.style))
            }
        }

        func targets(of scope: Repaint) -> [Int] {
            switch scope {
            case .all:
                return Array(slots.indices)
            case let .diagrams(source):
                return slots.indices.filter { index in
                    slots[index].look.diagrams.contains { source == nil || $0.source == source }
                }
            case let .slots(wanted):
                return wanted.filter(slots.indices.contains).sorted()
            }
        }

        func slots(holdingActiveOf lists: [Match]...) -> Set<Int> {
            Set(lists.compactMap { list in
                list.first(where: \.isActive).flatMap { active in
                    slots.firstIndex { NSLocationInRange(active.startUTF16, $0.range) }
                }
            })
        }

        func paint(_ view: DocumentTextView, _ scope: Repaint = .all) {
            guard let storage = view.textStorage else { return }
            let targets = targets(of: scope)
            if case .all = scope {} else if targets.isEmpty { return }
            let appearance = view.effectiveAppearance
            let rendering = DocumentRendering(width: view.textContainer?.containerSize.width ?? 0) { source in
                MermaidRenderer.shared.outcome(for: source, appearance: appearance)
            }
            storage.beginEditing()
            if case .all = scope {
                storage.setAttributes(BlockStyle.editingAttributes, range: NSRange(location: 0, length: storage.length))
            }
            var cursor = 0
            for index in targets {
                let slot = slots[index]
                while cursor < matches.count, matches[cursor].startUTF16 < slot.range.location {
                    cursor += 1
                }
                var inside: [Match] = []
                while cursor < matches.count, matches[cursor].startUTF16 < NSMaxRange(slot.range) {
                    inside.append(matches[cursor])
                    cursor += 1
                }
                DocumentStyle.applyParagraph(
                    slot.look,
                    to: storage,
                    paragraphRange: slot.range,
                    activeLine: nil,
                    findMatches: inside,
                    rendering: rendering
                )
            }
            storage.endEditing()
            view.invalidateIntrinsicContentSize()
            view.needsDisplay = true
        }

        func scroll(toScalar offset: Int, in view: DocumentTextView) {
            guard let layout = view.layoutManager, let container = view.textContainer,
                  let storage = view.textStorage, storage.length > 0 else { return }
            let location = min(TextOffsets.utf16(fromScalar: offset, in: storage.string), storage.length - 1)
            layout.ensureLayout(for: container)
            var rect = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: location), effectiveRange: nil)
            rect.origin.y += view.textContainerOrigin.y - MarkdownFileLayout.anchorMargin
            rect.size.height = max(view.enclosingScrollView?.contentView.bounds.height ?? rect.height, rect.height)
            view.scrollToVisible(rect)
        }

        static func ranges(of found: [FfiPageMatch], activeIndex: Int, in text: String) -> [Match] {
            let bounds = found.flatMap { [Int($0.start), Int($0.start + $0.len)] }
            let offsets = TextOffsets.utf16(fromAscendingScalars: bounds, in: text)
            return found.indices.map { index in
                let start = offsets[index * 2]
                return (startUTF16: start, lengthUTF16: offsets[index * 2 + 1] - start, isActive: index == activeIndex)
            }
        }
    }
}

struct DiagramZoom: View {
    let image: NSImage
    let onClose: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .padding(MarkdownFileLayout.zoomPadding)
                    .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .cursor(.pointingHand)
            }
        }
        .background(Theme.codeBg)
        .keyScope(.overlay, whileEditingText: true) { stroke in
            guard case (.escape, []) = (stroke.key, stroke.modifiers) else { return false }
            onClose()
            return true
        }
    }
}

enum MarkdownFileLayout {
    static let zoomPadding: CGFloat = 24
    static let anchorMargin: CGFloat = 12
}
