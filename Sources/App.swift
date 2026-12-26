import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Models

enum ConversionSource {
    case file(URL)
    case htmlString(html: String, title: String, outputDirectory: URL, originLabel: String)
}

enum ConversionItemStatus {
    case pending
    case converting
    case completed(ConversionResult)
    case failed(String)

    var isFinished: Bool {
        switch self {
        case .completed, .failed:
            return true
        case .pending, .converting:
            return false
        }
    }
}

struct ConversionItem: Identifiable {
    let id: UUID
    let displayName: String
    let sourceDetail: String
    let source: ConversionSource
    var status: ConversionItemStatus

    init(
        id: UUID = UUID(),
        displayName: String,
        sourceDetail: String,
        source: ConversionSource,
        status: ConversionItemStatus = .pending
    ) {
        self.id = id
        self.displayName = displayName
        self.sourceDetail = sourceDetail
        self.source = source
        self.status = status
    }
}

// MARK: - Store

@MainActor
final class ConversionStore: ObservableObject {
    @Published var items: [ConversionItem] = []
    @Published var selectedEngine: ConversionEngine = .auto
    @Published var outputDirectory: URL? = nil
    @Published var openAfterConversion: Bool = false
    @Published var chromiumPath: String? = nil
    @Published var isCapturingSafari: Bool = false
    @Published var bannerMessage: String? = nil
    @Published var bannerIsError: Bool = false
    @Published var showSafariHelp: Bool = false
    @Published var showPasteSheet: Bool = false

    private var isProcessingQueue = false

    init() {
        refreshChromiumStatus()
    }

    var isBusy: Bool {
        isProcessingQueue || isCapturingSafari || items.contains {
            if case .converting = $0.status { return true }
            if case .pending = $0.status { return true }
            return false
        }
    }

    var completedCount: Int {
        items.filter {
            if case .completed = $0.status { return true }
            return false
        }.count
    }

    var failedCount: Int {
        items.filter {
            if case .failed = $0.status { return true }
            return false
        }.count
    }

    var totalPagesConverted: Int {
        items.reduce(0) { partial, item in
            if case .completed(let result) = item.status {
                return partial + result.pageCount
            }
            return partial
        }
    }

    func refreshChromiumStatus() {
        chromiumPath = PDFConverter.detectChromiumPath()
    }

    func clearBanner() {
        bannerMessage = nil
        bannerIsError = false
        showSafariHelp = false
    }

    func enqueue(urls: [URL]) {
        clearBanner()
        let htmlFiles = PDFConverter.collectHTMLFiles(from: urls)
        guard !htmlFiles.isEmpty else {
            bannerIsError = true
            bannerMessage = "Aucun fichier HTML (.html ou .htm) trouvé dans la sélection."
            return
        }

        for fileURL in htmlFiles {
            let item = ConversionItem(
                displayName: fileURL.lastPathComponent,
                sourceDetail: fileURL.deletingLastPathComponent().path,
                source: .file(fileURL),
                status: .pending
            )
            items.insert(item, at: 0)
        }

        processQueueIfNeeded()
    }

    func convertPastedHTML(html: String, title: String) {
        clearBanner()
        let trimmedHTML = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHTML.isEmpty else {
            bannerIsError = true
            bannerMessage = "Le contenu HTML est vide."
            return
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Document HTML"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let destDir = resolvedStandaloneOutputDirectory()

        let item = ConversionItem(
            displayName: "\(cleanTitle).pdf",
            sourceDetail: "HTML collé → \(destDir.path)",
            source: .htmlString(
                html: trimmedHTML,
                title: cleanTitle,
                outputDirectory: destDir,
                originLabel: "HTML collé"
            ),
            status: .pending
        )
        items.insert(item, at: 0)
        processQueueIfNeeded()
    }

    func captureSafariTab() {
        guard !isCapturingSafari else { return }
        clearBanner()
        isCapturingSafari = true

        Task { @MainActor in
            defer { self.isCapturingSafari = false }
            do {
                let captured = try await SafariCapture.captureActiveTab()
                let title = captured.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Capture Safari"
                    : captured.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let destDir = self.resolvedStandaloneOutputDirectory()

                let item = ConversionItem(
                    displayName: title,
                    sourceDetail: captured.url.isEmpty ? "Safari → \(destDir.path)" : captured.url,
                    source: .htmlString(
                        html: captured.html,
                        title: title,
                        outputDirectory: destDir,
                        originLabel: "Safari"
                    ),
                    status: .pending
                )
                self.items.insert(item, at: 0)
                self.processQueueIfNeeded()
            } catch {
                self.bannerIsError = true
                self.bannerMessage = error.localizedDescription
                self.showSafariHelp = true
            }
        }
    }

    func retryItem(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].status = .pending
        processQueueIfNeeded()
    }

    func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
    }

    func clearItems() {
        items.removeAll { $0.status.isFinished }
        if !isBusy {
            items.removeAll()
        }
    }

    func openFilesPanel() {
        let panel = NSOpenPanel()
        panel.title = "Sélectionner des fichiers HTML"
        panel.prompt = "Convertir"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.html]

        if panel.runModal() == .OK {
            enqueue(urls: panel.urls)
        }
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = "Sélectionner un dossier contenant des fichiers HTML"
        panel.prompt = "Convertir le dossier"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        if panel.runModal() == .OK {
            enqueue(urls: panel.urls)
        }
    }

    func chooseOutputDirectoryPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choisir le dossier de destination des PDF"
        panel.prompt = "Choisir"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if let current = outputDirectory {
            panel.directoryURL = current
        }

        if panel.runModal() == .OK, let url = panel.url {
            outputDirectory = url
        }
    }

    func openInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openPDF(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func handleIncomingURLs(_ urls: [URL]) {
        var fileURLs: [URL] = []

        for url in urls {
            if url.scheme?.lowercased() == "html2pdf" {
                handleCustomSchemeURL(url)
            } else if url.isFileURL {
                fileURLs.append(url)
            }
        }

        if !fileURLs.isEmpty {
            enqueue(urls: fileURLs)
        }
    }

    private func handleCustomSchemeURL(_ url: URL) {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()

        if host == "capture-safari" || path.contains("capture-safari") {
            captureSafariTab()
            return
        }

        if host == "convert" || path.contains("convert") {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return
            }

            if let engineParam = components.queryItems?.first(where: { $0.name == "engine" })?.value {
                if let parsedEngine = parseEngineArgument(engineParam) {
                    selectedEngine = parsedEngine
                }
            }

            if let outputParam = components.queryItems?.first(where: { $0.name == "output" })?.value,
               !outputParam.isEmpty {
                let outputURL = fileURLFromQueryValue(outputParam)
                outputDirectory = outputURL
            }

            let fileParams = (components.queryItems ?? [])
                .filter { $0.name == "file" || $0.name == "path" }
                .compactMap(\.value)
                .filter { !$0.isEmpty }
                .map { fileURLFromQueryValue($0) }

            if !fileParams.isEmpty {
                enqueue(urls: fileParams)
            } else {
                bannerIsError = true
                bannerMessage = "Aucun chemin de fichier fourni dans le lien html2pdf://convert."
            }
        }
    }

    private func fileURLFromQueryValue(_ rawValue: String) -> URL {
        if rawValue.hasPrefix("file://"), let parsed = URL(string: rawValue) {
            return parsed
        }
        return URL(fileURLWithPath: rawValue)
    }

    private func resolvedStandaloneOutputDirectory() -> URL {
        if let custom = outputDirectory {
            return custom
        }
        let fm = FileManager.default
        if let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first {
            return desktop
        }
        if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            return downloads
        }
        return fm.homeDirectoryForCurrentUser
    }

    private func processQueueIfNeeded() {
        guard !isProcessingQueue else { return }
        isProcessingQueue = true

        Task { @MainActor in
            defer { self.isProcessingQueue = false }

            while let nextIndex = self.items.lastIndex(where: {
                if case .pending = $0.status { return true }
                return false
            }) {
                let itemID = self.items[nextIndex].id
                let source = self.items[nextIndex].source
                let engine = self.selectedEngine
                let destinationDir = self.outputDirectory
                let shouldOpen = self.openAfterConversion

                self.items[nextIndex].status = .converting

                do {
                    let result: ConversionResult
                    switch source {
                    case .file(let inputURL):
                        let options = ConversionOptions(
                            engine: engine,
                            outputDirectory: destinationDir
                        )
                        result = try await PDFConverter.convertFile(at: inputURL, options: options)

                    case .htmlString(let html, let title, let targetDir, _):
                        let effectiveDir = destinationDir ?? targetDir
                        try FileManager.default.createDirectory(
                            at: effectiveDir,
                            withIntermediateDirectories: true
                        )
                        result = try await PDFConverter.convertHTMLString(
                            html,
                            title: title,
                            outputDirectory: effectiveDir,
                            engine: engine
                        )
                    }

                    if let currentIdx = self.items.firstIndex(where: { $0.id == itemID }) {
                        self.items[currentIdx].status = .completed(result)
                    }

                    if shouldOpen {
                        NSWorkspace.shared.open(result.outputURL)
                    }
                } catch {
                    if let currentIdx = self.items.firstIndex(where: { $0.id == itemID }) {
                        self.items[currentIdx].status = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }
}

// MARK: - Shared Helpers

func parseEngineArgument(_ raw: String) -> ConversionEngine? {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "auto":
        return .auto
    case "chromium", "chrome":
        return .chromium
    case "webkit", "safari", "native":
        return .webkit
    default:
        return nil
    }
}

func formatFileSize(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
    return formatter.string(fromByteCount: bytes)
}

func formatDuration(_ seconds: Double) -> String {
    if seconds < 1.0 {
        return "\(Int((seconds * 1000).rounded())) ms"
    }
    let formatted = String(format: "%.1f", seconds).replacingOccurrences(of: ".", with: ",")
    return "\(formatted) s"
}

// MARK: - AppDelegate (GUI Mode)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = ConversionStore()
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
        store.handleIncomingURLs(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return !store.isBusy
    }

    func showMainWindow() {
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let contentView = ContentView(store: store)
        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "HTML2PDF"
        window.setContentSize(NSSize(width: 760, height: 640))
        window.minSize = NSSize(width: 620, height: 520)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)

        self.mainWindow = window
    }

    // MARK: Menu Actions

    @objc private func menuOpenFiles(_ sender: Any?) {
        showMainWindow()
        store.openFilesPanel()
    }

    @objc private func menuOpenFolder(_ sender: Any?) {
        showMainWindow()
        store.openFolderPanel()
    }

    @objc private func menuCaptureSafari(_ sender: Any?) {
        showMainWindow()
        store.captureSafariTab()
    }

    @objc private func menuPasteHTML(_ sender: Any?) {
        showMainWindow()
        store.showPasteSheet = true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "HTML2PDF")
        appMenu.addItem(
            withTitle: "À propos de HTML2PDF",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Masquer HTML2PDF",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: "Masquer les autres",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "Tout afficher",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quitter HTML2PDF",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        // File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "Fichier")
        let openFiles = fileMenu.addItem(
            withTitle: "Ouvrir des fichiers HTML…",
            action: #selector(menuOpenFiles(_:)),
            keyEquivalent: "o"
        )
        openFiles.target = self

        let openFolder = fileMenu.addItem(
            withTitle: "Ouvrir un dossier…",
            action: #selector(menuOpenFolder(_:)),
            keyEquivalent: "O"
        )
        openFolder.keyEquivalentModifierMask = [.command, .shift]
        openFolder.target = self

        fileMenu.addItem(.separator())

        let captureSafari = fileMenu.addItem(
            withTitle: "Capturer l'onglet Safari",
            action: #selector(menuCaptureSafari(_:)),
            keyEquivalent: "S"
        )
        captureSafari.keyEquivalentModifierMask = [.command, .shift]
        captureSafari.target = self

        let pasteHTML = fileMenu.addItem(
            withTitle: "Coller du HTML…",
            action: #selector(menuPasteHTML(_:)),
            keyEquivalent: "V"
        )
        pasteHTML.keyEquivalentModifierMask = [.command, .shift]
        pasteHTML.target = self

        fileMenu.addItem(.separator())
        fileMenu.addItem(
            withTitle: "Fermer la fenêtre",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        fileMenuItem.submenu = fileMenu

        // Edit Menu (enables Cmd+C/V/X/A in TextFields & TextEditor)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Édition")
        editMenu.addItem(withTitle: "Annuler", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Rétablir", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Couper", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copier", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Coller", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Tout sélectionner", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        // Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Fenêtre")
        windowMenu.addItem(
            withTitle: "Placer dans le Dock",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "Réduire/agrandir",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}

// MARK: - CLI Batch Runner

private struct CLIConfig {
    var inputPaths: [String] = []
    var outputDirectory: URL? = nil
    var engine: ConversionEngine = .auto
    var notify: Bool = true
    var showHelp: Bool = false
}

private func parseCLIArguments(_ args: [String]) -> CLIConfig {
    var config = CLIConfig()
    var i = 1
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "--help", "-h":
            config.showHelp = true
        case "--convert":
            break
        case "--no-notify":
            config.notify = false
        case "--output", "-o":
            if i + 1 < args.count {
                i += 1
                config.outputDirectory = URL(fileURLWithPath: args[i])
            }
        case "--engine", "-e":
            if i + 1 < args.count {
                i += 1
                if let parsed = parseEngineArgument(args[i]) {
                    config.engine = parsed
                } else {
                    fputs("Avertissement : moteur inconnu '\(args[i])', utilisation de 'auto'.\n", stderr)
                }
            }
        default:
            if arg.hasPrefix("--output=") {
                let value = String(arg.dropFirst("--output=".count))
                if !value.isEmpty {
                    config.outputDirectory = URL(fileURLWithPath: value)
                }
            } else if arg.hasPrefix("--engine=") {
                let value = String(arg.dropFirst("--engine=".count))
                if let parsed = parseEngineArgument(value) {
                    config.engine = parsed
                }
            } else if !arg.hasPrefix("-") {
                config.inputPaths.append(arg)
            }
        }
        i += 1
    }
    return config
}

private func sendMacNotification(title: String, message: String) {
    let escapedTitle = title
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    let escapedMessage = message
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = [
        "-e",
        "display notification \"\(escapedMessage)\" with title \"\(escapedTitle)\""
    ]
    process.standardOutput = Pipe()
    process.standardError = Pipe()
    do {
        try process.run()
        process.waitUntilExit()
    } catch {
        // Ignore notification errors in headless/sandboxed environments
    }
}

private func printCLIUsage() {
    let text = """
    HTML2PDF — Convertisseur vectoriel HTML vers PDF (macOS)

    Usage :
      HTML2PDF --convert <fichier_ou_dossier> [...] [options]

    Options :
      --output, -o <dossier>           Dossier de sortie des PDF (défaut : même dossier que le HTML)
      --engine, -e <auto|chromium|webkit>  Moteur de rendu (défaut : auto)
      --no-notify                      Désactive la notification macOS en fin de traitement
      --help, -h                       Affiche cette aide
    """
    print(text)
}

@MainActor
private func runCLIBatchMode(args: [String]) {
    let config = parseCLIArguments(args)
    if config.showHelp {
        printCLIUsage()
        Foundation.exit(0)
    }

    let inputURLs = config.inputPaths.map { URL(fileURLWithPath: $0) }
    let htmlFiles = PDFConverter.collectHTMLFiles(from: inputURLs)

    guard !htmlFiles.isEmpty else {
        fputs("Erreur : aucun fichier HTML (.html ou .htm) trouvé.\n", stderr)
        Foundation.exit(1)
    }

    if let outDir = config.outputDirectory {
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            fputs("Erreur : impossible de créer le dossier de sortie '\(outDir.path)' : \(error.localizedDescription)\n", stderr)
            Foundation.exit(1)
        }
    }

    // Initialize NSApplication in prohibited mode so WebKit / WKWebView has a live RunLoop if needed
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    Task { @MainActor in
        let options = ConversionOptions(
            engine: config.engine,
            outputDirectory: config.outputDirectory
        )

        var successCount = 0
        var failCount = 0
        var totalPages = 0

        for fileURL in htmlFiles {
            do {
                let result = try await PDFConverter.convertFile(at: fileURL, options: options)
                successCount += 1
                totalPages += result.pageCount
                let sizeStr = formatFileSize(result.fileSizeBytes)
                let durStr = formatDuration(result.durationSeconds)
                print("OK  \(result.outputURL.path) (\(result.pageCount) p., \(sizeStr), \(result.engineUsed), \(durStr))")
                fflush(stdout)
            } catch {
                failCount += 1
                fputs("ERR \(fileURL.path) : \(error.localizedDescription)\n", stderr)
                fflush(stderr)
            }
        }

        if config.notify {
            if failCount == 0 {
                let label = successCount == 1
                    ? "1 PDF généré (\(totalPages) pages)"
                    : "\(successCount) PDF générés (\(totalPages) pages)"
                sendMacNotification(title: "HTML2PDF", message: label)
            } else {
                sendMacNotification(
                    title: "HTML2PDF",
                    message: "\(successCount) réussi(s), \(failCount) erreur(s)"
                )
            }
        }

        Foundation.exit(failCount == 0 ? 0 : 1)
    }

    app.run()
}

// MARK: - Main Entry Point

@main
enum HTML2PDFMain {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--convert") || args.contains("--help") || args.contains("-h") {
            runCLIBatchMode(args: args)
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
