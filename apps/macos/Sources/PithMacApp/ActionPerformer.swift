import AppKit
import PithMacCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum TreeFilePanels {
    static func pickNewTree(onSelect: @escaping (String, String) -> Void) {
        let panel = NSSavePanel()
        panel.title = "New Tree"
        panel.prompt = "Create"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "New Tree.db"
        let defaultDir = TreeStore.defaultTreesDirectory
        try? FileManager.default.createDirectory(atPath: defaultDir, withIntermediateDirectories: true)
        panel.directoryURL = URL(fileURLWithPath: defaultDir, isDirectory: true)
        if let dbType = UTType(filenameExtension: "db") {
            panel.allowedContentTypes = [dbType]
        }
        present(panel) { url in
            let path = url.pathExtension.isEmpty ? url.appendingPathExtension("db").path : url.path
            onSelect(TreeStore.defaultName(forPath: path), path)
        }
    }

    static func pickExistingTree(onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Open Tree"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let treesDir = TreeStore.defaultTreesDirectory
        if FileManager.default.fileExists(atPath: treesDir) {
            panel.directoryURL = URL(fileURLWithPath: treesDir, isDirectory: true)
        } else {
            let pithDir = (TreeStore.defaultDatabasePath as NSString).deletingLastPathComponent
            if FileManager.default.fileExists(atPath: pithDir) {
                panel.directoryURL = URL(fileURLWithPath: pithDir, isDirectory: true)
            }
        }
        let types = ["db", "sqlite", "sqlite3"].compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty {
            panel.allowedContentTypes = types
        }
        present(panel) { url in
            onSelect(url.path)
        }
    }

    private static func present(_ panel: NSSavePanel, onSelect: @escaping (URL) -> Void) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in onSelect(url) }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            onSelect(url)
        }
    }
}

@MainActor
enum TransferFilePanels {
    static func pickLogseqExport(onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Import Logseq Graph"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let types = ["sqlite", "db"].compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty {
            panel.allowedContentTypes = types
        }
        present(panel) { url in
            onSelect(url.path)
        }
    }

    static func pickMarkdownSource(onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Import Markdown"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if let mdType = UTType(filenameExtension: "md") {
            panel.allowedContentTypes = [mdType, .folder]
        }
        present(panel) { url in
            onSelect(url.path)
        }
    }

    static func pickExportDirectory(onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Export as Markdown"
        panel.prompt = "Export"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        present(panel) { url in
            onSelect(url.path)
        }
    }

    private static func present(_ panel: NSOpenPanel, onSelect: @escaping (URL) -> Void) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in onSelect(url) }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            onSelect(url)
        }
    }
}

@MainActor
struct ActionPerformer {
    let controller: OutlinerController
    var bootstrap: AppBootstrap? = nil
    var workspace: Workspace? = nil
    let showSidebar: Binding<Bool>
    let sidebarCompact: Binding<Bool>
    let sidebarPeek: Binding<Bool>
    let themeMode: Binding<ThemeMode>
    let showSearch: Binding<Bool>
    var onNewWindow: (() -> Void)? = nil
    var onCloseWindow: (() -> Void)? = nil
    var onDismissPalette: (() -> Void)? = nil

    func perform(_ action: AppAction) {
        FlightRecorder.shared.note("action \(action)")
        switch action {
        case .openPalette:
            controller.search.placement = nil
            openPalette(.everything)
            return
        case .newTab:
            controller.search.placement = .newTab
            controller.search.scope = .everything
            withAnimation(Motion.pop) { showSearch.wrappedValue = true }
            return
        case .splitRight:
            chooseSplit(.right)
            return
        case .splitDown:
            chooseSplit(.down)
            return
        case .searchShortcuts:
            controller.search.placement = nil
            openPalette(.shortcuts)
            return
        default:
            break
        }
        if showSearch.wrappedValue {
            withAnimation(Motion.fast) { showSearch.wrappedValue = false }
        }
        switch action {
        case .toggleSidebar:
            withAnimation(Motion.drawer) {
                if sidebarCompact.wrappedValue {
                    sidebarPeek.wrappedValue.toggle()
                } else {
                    showSidebar.wrappedValue.toggle()
                }
            }
        case .addTagToSidebar:
            withAnimation(Motion.drawer) {
                if sidebarCompact.wrappedValue {
                    sidebarPeek.wrappedValue = true
                } else {
                    showSidebar.wrappedValue = true
                }
            }
            controller.perform(action)
        case .toggleTheme:
            themeMode.wrappedValue = ThemeMode.toggled(currentlyDark: ThemeMode.isDark(NSApp.effectiveAppearance))
        case .importLogseqGraph:
            TransferFilePanels.pickLogseqExport { path in
                controller.startLogseqImport(sourcePath: path)
            }
        case .importMarkdown:
            TransferFilePanels.pickMarkdownSource { path in
                controller.startMarkdownImport(sourcePath: path)
            }
        case .exportMarkdown:
            TransferFilePanels.pickExportDirectory { path in
                controller.startMarkdownExport(outDir: path)
            }
        case .openMarkdownFile:
            MarkdownAssociation.pickFile { path in
                if let workspace {
                    workspace.openFile(path)
                } else {
                    controller.openFile(path: path)
                }
            }
        case .revealFileInFinder:
            guard let path = controller.listScreen?.filePath else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .copyFilePath:
            guard let path = controller.listScreen?.filePath else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
            workspace?.announce("File path copied")
        case .makeDefaultMarkdownViewer:
            MarkdownAssociation.claim { outcome in
                workspace?.announce(outcome.message)
            }
        case .copyPageLink:
            guard controller.isAvailable(.copyPageLink), let page = controller.currentPage else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("[[\(page.title)]]", forType: .string)
        case .toggleTableOfContents:
            guard controller.isAvailable(.toggleTableOfContents) else { return }
            AppSettings.shared.showTableOfContents.toggle()
        case .newTree:
            TreeFilePanels.pickNewTree { name, path in
                bootstrap?.createTree(name: name, path: path)
            }
        case .openTree:
            TreeFilePanels.pickExistingTree { path in
                bootstrap?.openExistingTree(path: path)
            }
        case .newWindow:
            onNewWindow?()
        case .closePane:
            if workspace?.closeFocusedPane() == false {
                onCloseWindow?()
            }
        default:
            if action.isPaneAction {
                workspace?.perform(action)
            } else {
                controller.perform(action)
            }
        }
    }

    func chooseSplit(_ direction: PaneDirection) {
        workspace?.splitChoosing(toward: direction)
    }

    private func openPalette(_ scope: PaletteScope) {
        if showSearch.wrappedValue && controller.search.scope == scope {
            if let onDismissPalette {
                onDismissPalette()
            } else {
                withAnimation(Motion.fast) { showSearch.wrappedValue = false }
            }
            return
        }
        controller.search.scope = scope
        withAnimation(Motion.pop) { showSearch.wrappedValue = true }
    }
}
