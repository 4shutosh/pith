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
    let paneWidth: CGFloat
    let contentLeading: CGFloat
    let contentWidth: CGFloat

    var body: some View {
        let headings = model.file?.headings ?? []
        ZStack(alignment: .topTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScreenHeader(title: model.name) {
                        Text("Read-only · \(model.folder)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(model.path ?? "")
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
                                onOpenDiagram: { model.zoomedDiagram = $0 },
                                onActiveHeadingChanged: { model.updateActiveHeading($0) }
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

            if MarkdownOutline.showsMinimap(paneWidth: paneWidth, headingCount: headings.count),
               model.failure == nil,
               model.zoomedDiagram == nil {
                MarkdownOutlineMinimap(
                    headings: headings,
                    activeIndex: min(model.activeHeadingIndex, max(headings.count - 1, 0)),
                    isPinnedOpen: $model.isOutlineOpen,
                    onSelect: { heading in
                        model.isOutlineOpen = false
                        model.scroll(toAnchor: heading.slug)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 14)
                .zIndex(4)
            }

            if let zoomedDiagram = model.zoomedDiagram {
                DiagramZoom(source: zoomedDiagram) { model.zoomedDiagram = nil }
                    .id(zoomedDiagram)
                    .transition(.opacity)
                    .zIndex(6)
            }
        }
        .animation(Motion.fast, value: find.isOpen)
        .animation(Motion.fast, value: model.zoomedDiagram)
        .animation(Motion.fast, value: model.isOutlineOpen)
    }
}

struct MarkdownFileText: NSViewRepresentable {
    let controller: OutlinerController
    let file: FfiMarkdownFile
    let revision: UInt64
    let anchor: AnchorRequest?
    @ObservedObject var find: FindState
    let width: CGFloat
    var onOpenDiagram: (String) -> Void = { _ in }
    var onActiveHeadingChanged: (Int) -> Void = { _ in }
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
        coordinator.onActiveHeadingChanged = onActiveHeadingChanged
        coordinator.attachScrollObserver(for: view)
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
        var onOpenDiagram: ((String) -> Void)?
        var onActiveHeadingChanged: ((Int) -> Void)?
        var signature: Signature?
        var anchorSeq: UInt64?
        var matches: [Match] = []
        private var slots: [(range: NSRange, look: DocumentLook)] = []
        private var headingLocations: [Int] = []
        private var imageCache: [String: NSImage?] = [:]
        private weak var textView: DocumentTextView?
        private weak var observedClipView: NSClipView?
        private var renderSubscription: AnyCancellable?
        private var scrollSubscription: AnyCancellable?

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
            view.onOpenDiagram = { [weak self, weak view] location in
                guard let self, let text = view?.string, let source = self.diagramSource(at: location, in: text) else { return }
                self.onOpenDiagram?(source)
            }
            view.onHierarchyChanged = { [weak self, weak view] in
                guard let self, let view else { return }
                self.attachScrollObserver(for: view)
                self.reportActiveHeading(in: view)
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
            imageCache.removeAll()
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: file.text)
            let bounds = file.paragraphs.flatMap { [Int($0.start), Int($0.end)] }
            let offsets = TextOffsets.utf16(fromAscendingScalars: bounds, in: file.text)
            slots = file.paragraphs.enumerated().map { index, paragraph in
                let start = offsets[index * 2]
                return (NSRange(location: start, length: max(offsets[index * 2 + 1] - start, 0)), DocumentLook(paragraph.style))
            }
            headingLocations = TextOffsets.utf16(
                fromAscendingScalars: file.headings.map { Int($0.offset) },
                in: file.text
            )
            attachScrollObserver(for: view)
            reportActiveHeading(in: view)
        }

        func attachScrollObserver(for view: DocumentTextView) {
            guard let clipView = view.enclosingScrollView?.contentView, clipView !== observedClipView else { return }
            observedClipView = clipView
            clipView.postsBoundsChangedNotifications = true
            scrollSubscription = NotificationCenter.default
                .publisher(for: NSView.boundsDidChangeNotification, object: clipView)
                .sink { [weak self, weak view] _ in
                    guard let self, let view else { return }
                    self.reportActiveHeading(in: view)
                }
        }

        private func reportActiveHeading(in view: DocumentTextView) {
            guard !headingLocations.isEmpty,
                  let layout = view.layoutManager,
                  let storage = view.textStorage,
                  storage.length > 0,
                  let clipView = view.enclosingScrollView?.contentView else { return }
            let distancesFromTop: [CGFloat] = headingLocations.map { location in
                let clamped = min(max(location, 0), storage.length - 1)
                let glyph = layout.glyphIndexForCharacter(at: clamped)
                let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let pointInView = NSPoint(x: 0, y: rect.minY + view.textContainerOrigin.y)
                let yInClip = view.convert(pointInView, to: clipView).y
                return clipView.isFlipped ? (yInClip - clipView.bounds.minY) : (clipView.bounds.maxY - yInClip)
            }
            let active = MarkdownOutline.activeIndex(offsets: distancesFromTop, scrollTop: 0)
            onActiveHeadingChanged?(active)
        }

        func diagramSource(at location: Int, in text: String) -> String? {
            guard let slot = slots.first(where: { NSLocationInRange(location, $0.range) }) else { return nil }
            let before = (text as NSString).substring(with: NSRange(location: slot.range.location, length: location - slot.range.location))
            let offset = UInt32(before.unicodeScalars.count)
            return (slot.look.diagrams.first { $0.start == offset } ?? slot.look.diagrams.first)?.source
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
            let basePath = controller?.listScreen?.filePath
            let rendering = DocumentRendering(
                width: view.textContainer?.containerSize.width ?? 0,
                diagram: { source in
                    MermaidRenderer.shared.outcome(for: source, appearance: appearance)
                },
                image: { [weak self] src in
                    self?.loadImage(src: src, relativeTo: basePath)
                }
            )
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

        private func loadImage(src: String, relativeTo filePath: String?) -> NSImage? {
            if let cached = imageCache[src] {
                return cached
            }
            guard let filePath, let target = MarkdownLink.resolve(src, from: filePath),
                  case let .external(url) = target, url.isFileURL else {
                imageCache[src] = nil
                return nil
            }
            let image = NSImage(contentsOf: url)
            imageCache[src] = image
            return image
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
    let source: String
    let onClose: () -> Void
    @StateObject private var viewer = DiagramViewer()
    @State private var scale = DiagramZoomScale()
    @State private var natural: CGSize?
    @State private var failure: String?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                DiagramCanvas(viewer: viewer, source: source, scale: $scale, natural: $natural, failure: $failure) {
                    toggleFit(in: proxy.size)
                }
                if let failure {
                    Text("Mermaid: " + failure)
                        .font(Typography.ui(TypeScale.listRow))
                        .foregroundColor(Theme.danger)
                        .padding(MarkdownFileLayout.zoomPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                controls(in: proxy.size)
                    .padding(.top, 12)
                    .padding(.trailing, 24)
            }
            .keyScope(.overlay, whileEditingText: true) { stroke in
                handle(stroke, in: proxy.size)
            }
        }
        .background(Theme.codeBg)
    }

    private func controls(in viewport: CGSize) -> some View {
        HStack(spacing: 2) {
            ZoomGlyphButton(glyph: .minus, label: "Zoom out (⌘−)", disabled: !scale.canZoomOut) { scale.zoomOut() }
            Button { scale.set(1) } label: {
                Text("\(scale.percent)%")
                    .font(Typography.ui(TypeScale.meta, .medium))
                    .monospacedDigit()
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 44, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)
            .help("Actual size (⌘0)")
            .accessibilityLabel("Zoom \(scale.percent) percent, actual size")
            ZoomGlyphButton(glyph: .plus, label: "Zoom in (⌘+)", disabled: !scale.canZoomIn) { scale.zoomIn() }
            ZoomGlyphButton(glyph: .fit, label: "Fit to pane (⌘9)", disabled: natural == nil) { fit(in: viewport) }
            ZoomGlyphButton(glyph: .close, label: "Close (Esc)", disabled: false, action: onClose)
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(Theme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.elevatedBorder, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 16, y: 6)
    }

    private func fit(in viewport: CGSize) {
        guard let natural else { return }
        scale.fit(natural, in: viewport, padding: DiagramViewer.padding)
    }

    private func toggleFit(in viewport: CGSize) {
        var fitted = scale
        if let natural {
            fitted.fit(natural, in: viewport, padding: DiagramViewer.padding)
        }
        scale = scale == fitted ? DiagramZoomScale() : fitted
    }

    private func handle(_ stroke: KeyStroke, in viewport: CGSize) -> Bool {
        switch (stroke.key, stroke.modifiers.subtracting(.shift)) {
        case (.escape, []):
            onClose()
        case (.character("="), .command), (.character("+"), .command):
            scale.zoomIn()
        case (.character("-"), .command):
            scale.zoomOut()
        case (.character("0"), .command):
            scale.set(1)
        case (.character("9"), .command):
            fit(in: viewport)
        default:
            return false
        }
        return true
    }
}

private struct ZoomGlyphButton: View {
    enum Glyph {
        case minus
        case plus
        case fit
        case close
    }

    let glyph: Glyph
    let label: String
    let disabled: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Canvas { context, size in
                var path = Path()
                let near: CGFloat = 2
                let far = size.width - 2
                let middle = size.width / 2
                switch glyph {
                case .minus:
                    path.move(to: CGPoint(x: near, y: middle))
                    path.addLine(to: CGPoint(x: far, y: middle))
                case .plus:
                    path.move(to: CGPoint(x: near, y: middle))
                    path.addLine(to: CGPoint(x: far, y: middle))
                    path.move(to: CGPoint(x: middle, y: near))
                    path.addLine(to: CGPoint(x: middle, y: far))
                case .fit:
                    let arm: CGFloat = 2.5
                    for (x, y, dx, dy) in [(near, near, arm, arm), (far, near, -arm, arm), (near, far, arm, -arm), (far, far, -arm, -arm)] {
                        path.move(to: CGPoint(x: x + dx, y: y))
                        path.addLine(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x, y: y + dy))
                    }
                case .close:
                    path.move(to: CGPoint(x: near + 1, y: near + 1))
                    path.addLine(to: CGPoint(x: far - 1, y: far - 1))
                    path.move(to: CGPoint(x: far - 1, y: near + 1))
                    path.addLine(to: CGPoint(x: near + 1, y: far - 1))
                }
                context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 12, height: 12)
            .foregroundColor(disabled ? Theme.textTertiary.opacity(0.4) : (isHovered ? Theme.textPrimary : Theme.textSecondary))
            .frame(width: 24, height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(isHovered && !disabled ? Theme.hover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .cursor(disabled ? .arrow : .pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct DiagramCanvas: NSViewRepresentable {
    let viewer: DiagramViewer
    let source: String
    @Binding var scale: DiagramZoomScale
    @Binding var natural: CGSize?
    @Binding var failure: String?
    let onSmartMagnify: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    final class Coordinator {
        var presented: ColorScheme?
        var applied = DiagramZoomScale()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> DiagramWebView {
        viewer.webView
    }

    func updateNSView(_ view: DiagramWebView, context: Context) {
        let coordinator = context.coordinator
        view.onMagnify = { scale.magnify(by: $0) }
        view.onSmartMagnify = onSmartMagnify
        if coordinator.presented != colorScheme {
            coordinator.presented = colorScheme
            let appearance = view.effectiveAppearance
            let wanted = scale
            Task { @MainActor in
                switch await viewer.present(source, appearance: appearance) {
                case let .shown(size):
                    natural = size
                    failure = nil
                    coordinator.applied = wanted
                    await viewer.apply(wanted)
                case let .failed(message):
                    natural = nil
                    failure = message
                }
            }
        } else if coordinator.applied != scale {
            coordinator.applied = scale
            let wanted = scale
            Task { @MainActor in await viewer.apply(wanted) }
        }
    }
}

enum MarkdownFileLayout {
    static let zoomPadding: CGFloat = 24
    static let anchorMargin: CGFloat = 12
}

private struct MarkdownOutlineMinimap: View {
    let headings: [FfiMarkdownHeading]
    let activeIndex: Int
    @Binding var isPinnedOpen: Bool
    let onSelect: (FfiMarkdownHeading) -> Void

    @State private var isHovered = false
    @State private var hoveredRow: Int?

    private static let railWidth: CGFloat = 192
    private static let collapsedWidth: CGFloat = 24
    private static let maxHeight: CGFloat = 380

    private var minimumLevel: UInt8 {
        headings.map(\.level).min() ?? 1
    }

    private var showsRail: Bool {
        isHovered || isPinnedOpen
    }

    private func rowHeight(indent: Int) -> CGFloat {
        if showsRail {
            return indent == 0 ? 23 : 20
        }
        return indent == 0 ? 11 : 9
    }

    private func topGap(index: Int, indent: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        if showsRail {
            return indent == 0 ? 10 : 2
        }
        return indent == 0 ? 7 : 1
    }

    private var targetHeight: CGFloat {
        let minLevel = minimumLevel
        var total: CGFloat = 16
        for (index, heading) in headings.enumerated() {
            let indent = MarkdownOutline.indentLevel(for: heading.level, minimumLevel: minLevel)
            total += rowHeight(indent: indent) + topGap(index: index, indent: indent)
        }
        return min(total, Self.maxHeight)
    }

    var body: some View {
        let minLevel = minimumLevel
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(headings.enumerated()), id: \.offset) { index, heading in
                    let indent = MarkdownOutline.indentLevel(for: heading.level, minimumLevel: minLevel)
                    let isActive = index == activeIndex
                    let isRowHovered = hoveredRow == index
                    Button {
                        onSelect(heading)
                    } label: {
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isActive ? Theme.accent : Theme.textTertiary)
                                .opacity(showsRail ? (isActive ? 1 : 0) : (isActive ? 0.85 : 0.22))
                                .frame(
                                    width: showsRail ? 2 : MarkdownOutline.tickWidth(indent: indent, isActive: isActive),
                                    height: showsRail ? (isActive ? 12 : 1.5) : 1.5
                                )

                            Text(heading.title)
                                .font(Typography.ui(indent == 0 ? TypeScale.meta : TypeScale.label, isActive ? .medium : .regular))
                                .foregroundColor(
                                    isActive
                                        ? Theme.textStrong
                                        : (isRowHovered ? Theme.textPrimary : (indent == 0 ? Theme.textSecondary : Theme.textTertiary))
                                )
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: Self.railWidth - 20, alignment: .leading)
                                .padding(.leading, 12 + CGFloat(indent) * 10)
                                .mask(alignment: .leading) {
                                    Rectangle()
                                        .frame(width: showsRail ? Self.railWidth : 0)
                                }
                                .opacity(showsRail ? 1 : 0)
                                .allowsHitTesting(showsRail)
                        }
                        .frame(
                            width: showsRail ? Self.railWidth - 8 : Self.collapsedWidth - 8,
                            height: rowHeight(indent: indent),
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cursor(.pointingHand)
                    .padding(.top, topGap(index: index, indent: indent))
                    .onHover { inside in
                        if inside, showsRail {
                            hoveredRow = index
                        } else if hoveredRow == index {
                            hoveredRow = nil
                        }
                    }
                }
            }
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Theme.divider)
                    .frame(width: 1)
                    .padding(.leading, 0.5)
                    .opacity(showsRail ? 1 : 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
        .frame(width: showsRail ? Self.railWidth : Self.collapsedWidth, height: targetHeight, alignment: .leading)
        .contentShape(Rectangle())
        .animation(Motion.drawer, value: showsRail)
        .animation(Motion.fast, value: activeIndex)
        .onHover { inside in
            isHovered = inside
            if !inside {
                hoveredRow = nil
            }
        }
        .keyScope(.screen, whileEditingText: true, isActive: isPinnedOpen) { stroke in
            guard isPinnedOpen, case (.escape, []) = (stroke.key, stroke.modifiers) else { return false }
            isPinnedOpen = false
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Table of contents")
    }
}
