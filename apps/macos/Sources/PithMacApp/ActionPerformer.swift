import AppKit
import PithMacCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ActionPerformer {
    let controller: OutlinerController
    let showSidebar: Binding<Bool>
    let sidebarCompact: Binding<Bool>
    let sidebarPeek: Binding<Bool>
    let themeMode: Binding<ThemeMode>
    let showSearch: Binding<Bool>
    var onDismissPalette: (() -> Void)? = nil

    func perform(_ action: AppAction) {
        switch action {
        case .openPalette:
            openPalette(.everything)
            return
        case .searchShortcuts:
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
            pickLogseqExport()
        case .importMarkdown:
            pickMarkdownSource()
        case .exportMarkdown:
            pickExportDirectory()
        default:
            controller.perform(action)
        }
    }

    private func pickLogseqExport() {
        let panel = NSOpenPanel()
        panel.title = "Import Logseq Graph"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let sqliteType = UTType(filenameExtension: "sqlite") {
            panel.allowedContentTypes = [sqliteType]
        }
        present(panel) { url in
            controller.startLogseqImport(sourcePath: url.path)
        }
    }

    private func pickMarkdownSource() {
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
            controller.startMarkdownImport(sourcePath: url.path)
        }
    }

    private func pickExportDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Export as Markdown"
        panel.prompt = "Export"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        present(panel) { url in
            controller.startMarkdownExport(outDir: url.path)
        }
    }

    private func present(_ panel: NSOpenPanel, onSelect: @escaping (URL) -> Void) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in onSelect(url) }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            onSelect(url)
        }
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
