import Foundation
import AppKit
import WebKit
import PDFKit

// MARK: - Public Types

public enum ConversionEngine: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto (Chromium → WebKit)"
    case chromium = "Chromium (fidélité maximale)"
    case webkit = "WebKit natif (Safari)"

    public var id: String { rawValue }
}

public struct ConversionOptions: Sendable {
    public var engine: ConversionEngine
    public var outputDirectory: URL? // nil => same directory as input HTML

    public init(engine: ConversionEngine = .auto, outputDirectory: URL? = nil) {
        self.engine = engine
        self.outputDirectory = outputDirectory
    }
}

public struct ConversionResult: Sendable {
    public let inputURL: URL
    public let outputURL: URL
    public let pageCount: Int
    public let fileSizeBytes: Int64
    public let engineUsed: String
    public let durationSeconds: Double

    public init(
        inputURL: URL,
        outputURL: URL,
        pageCount: Int,
        fileSizeBytes: Int64,
        engineUsed: String,
        durationSeconds: Double
    ) {
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.pageCount = pageCount
        self.fileSizeBytes = fileSizeBytes
        self.engineUsed = engineUsed
        self.durationSeconds = durationSeconds
    }
}

public enum ConversionError: LocalizedError, Sendable {
    case chromiumNotFound
    case invalidInput(String)
    case conversionFailed(String)
    case safariCaptureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .chromiumNotFound:
            return "Aucun navigateur Chromium/Chrome n'a été détecté sur ce Mac. Installez Google Chrome, Brave, Edge ou Playwright Chromium, ou sélectionnez le moteur WebKit natif."
        case .invalidInput(let detail):
            return "Entrée invalide : \(detail)"
        case .conversionFailed(let detail):
            return "Échec de la conversion PDF : \(detail)"
        case .safariCaptureFailed(let detail):
            return detail
        }
    }
}

// MARK: - PDFConverter

public final class PDFConverter: Sendable {

    private static let chromiumTimeoutSeconds: TimeInterval = 60.0
    private static let webkitTimeoutSeconds: TimeInterval = 45.0

    // MARK: Chromium Detection

    /// Dynamically locates an installed Chromium-based browser executable.
    /// Searches Playwright's cache (newest revision first, preferring full Chrome for Testing
    /// over headless shell) and then standard macOS browser bundles.
    public static func detectChromiumPath() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        // 1. Scan ~/Library/Caches/ms-playwright (newest revision first)
        let playwrightCache = home
            .appendingPathComponent("Library")
            .appendingPathComponent("Caches")
            .appendingPathComponent("ms-playwright")

        if let entries = try? fm.contentsOfDirectory(
            at: playwrightCache,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            #if arch(arm64)
            let chromeArchDirs = ["chrome-mac-arm64", "chrome-mac-x64", "chrome-mac"]
            let shellArchDirs = ["chrome-headless-shell-mac-arm64", "chrome-headless-shell-mac-x64", "chrome-headless-shell-mac", "chrome-mac"]
            #else
            let chromeArchDirs = ["chrome-mac-x64", "chrome-mac-arm64", "chrome-mac"]
            let shellArchDirs = ["chrome-headless-shell-mac-x64", "chrome-headless-shell-mac-arm64", "chrome-headless-shell-mac", "chrome-mac"]
            #endif

            let chromiumDirs = entries
                .filter { $0.lastPathComponent.hasPrefix("chromium-") }
                .sorted { revisionNumber(from: $0.lastPathComponent) > revisionNumber(from: $1.lastPathComponent) }

            for dir in chromiumDirs {
                for archDir in chromeArchDirs {
                    let candidates = [
                        dir.appendingPathComponent(archDir)
                            .appendingPathComponent("Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"),
                        dir.appendingPathComponent(archDir)
                            .appendingPathComponent("Chromium.app/Contents/MacOS/Chromium")
                    ]
                    for candidate in candidates where fm.isExecutableFile(atPath: candidate.path) {
                        return candidate.path
                    }
                }
            }

            let shellDirs = entries
                .filter { $0.lastPathComponent.hasPrefix("chromium_headless_shell-") }
                .sorted { revisionNumber(from: $0.lastPathComponent) > revisionNumber(from: $1.lastPathComponent) }

            for dir in shellDirs {
                for archDir in shellArchDirs {
                    let candidates = [
                        dir.appendingPathComponent(archDir).appendingPathComponent("chrome-headless-shell"),
                        dir.appendingPathComponent(archDir).appendingPathComponent("headless_shell")
                    ]
                    for candidate in candidates where fm.isExecutableFile(atPath: candidate.path) {
                        return candidate.path
                    }
                }
            }
        }

        // 2. Standard macOS browser installations (/Applications and ~/Applications)
        let standardRelativePaths = [
            "Google Chrome.app/Contents/MacOS/Google Chrome",
            "Brave Browser.app/Contents/MacOS/Brave Browser",
            "Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
            "Chromium.app/Contents/MacOS/Chromium"
        ]

        let appRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]

        for root in appRoots {
            for rel in standardRelativePaths {
                let candidate = root.appendingPathComponent(rel).path
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }

        return nil
    }

    private static func revisionNumber(from folderName: String) -> Int {
        guard let dashIndex = folderName.lastIndex(of: "-") else { return 0 }
        let suffix = folderName[folderName.index(after: dashIndex)...]
        return Int(suffix) ?? 0
    }

    private static func friendlyChromiumName(for path: String) -> String {
        if path.contains("Google Chrome for Testing") {
            return "Chromium (Chrome for Testing)"
        } else if path.contains("chrome-headless-shell") || path.contains("headless_shell") {
            return "Chromium (Headless Shell)"
        } else if path.contains("Google Chrome.app") {
            return "Chromium (Google Chrome)"
        } else if path.contains("Brave Browser.app") {
            return "Chromium (Brave)"
        } else if path.contains("Microsoft Edge.app") {
            return "Chromium (Edge)"
        } else {
            return "Chromium"
        }
    }

    // MARK: HTML File Collection

    /// Collects `.html` and `.htm` files from a mix of files and directories.
    /// Non-hidden files inside directories are enumerated and sorted by name; duplicates are removed.
    public static func collectHTMLFiles(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var collected: [URL] = []

        func appendIfValidHTML(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard ext == "html" || ext == "htm" else { return }
            let name = fileURL.lastPathComponent
            guard !name.hasPrefix(".") else { return }

            let standardized = fileURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), !isDir.boolValue else {
                return
            }

            let canonicalKey = standardized.resolvingSymlinksInPath().path
            if seenPaths.insert(canonicalKey).inserted {
                collected.append(standardized)
            }
        }

        for rawURL in urls {
            guard rawURL.isFileURL else { continue }
            let url = rawURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                var dirFiles: [URL] = []
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    for case let itemURL as URL in enumerator {
                        let ext = itemURL.pathExtension.lowercased()
                        if ext == "html" || ext == "htm" {
                            dirFiles.append(itemURL)
                        }
                    }
                }
                dirFiles.sort {
                    $0.path.localizedStandardCompare($1.path) == .orderedAscending
                }
                for file in dirFiles {
                    appendIfValidHTML(file)
                }
            } else {
                appendIfValidHTML(url)
            }
        }

        return collected
    }

    // MARK: Public Conversion APIs

    public static func convertFile(
        at inputURL: URL,
        options: ConversionOptions = ConversionOptions()
    ) async throws -> ConversionResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        let fm = FileManager.default

        guard inputURL.isFileURL else {
            throw ConversionError.invalidInput("L'URL fournie n'est pas un fichier local.")
        }

        let normalizedInput = URL(fileURLWithPath: inputURL.standardizedFileURL.path)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: normalizedInput.path, isDirectory: &isDir), !isDir.boolValue else {
            throw ConversionError.invalidInput("Le fichier « \(normalizedInput.lastPathComponent) » est introuvable.")
        }

        let outputDir: URL
        if let customDir = options.outputDirectory {
            outputDir = URL(fileURLWithPath: customDir.standardizedFileURL.path, isDirectory: true)
        } else {
            outputDir = normalizedInput.deletingLastPathComponent()
        }

        do {
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            throw ConversionError.conversionFailed("Impossible de créer le dossier de destination : \(error.localizedDescription)")
        }

        let baseName = normalizedInput.deletingPathExtension().lastPathComponent
        let safeBaseName = baseName.isEmpty ? "Document" : baseName
        let outputURL = outputDir
            .appendingPathComponent(safeBaseName)
            .appendingPathExtension("pdf")

        let engineUsed: String
        switch options.engine {
        case .chromium:
            guard let chromiumPath = detectChromiumPath() else {
                throw ConversionError.chromiumNotFound
            }
            try await convertWithChromium(inputURL: normalizedInput, outputURL: outputURL, chromiumPath: chromiumPath)
            engineUsed = friendlyChromiumName(for: chromiumPath)

        case .webkit:
            try await convertWithWebKit(inputURL: normalizedInput, outputURL: outputURL)
            engineUsed = "WebKit natif"

        case .auto:
            if let chromiumPath = detectChromiumPath() {
                do {
                    try await convertWithChromium(inputURL: normalizedInput, outputURL: outputURL, chromiumPath: chromiumPath)
                    engineUsed = friendlyChromiumName(for: chromiumPath)
                } catch {
                    // Fallback transparently to native WebKit if Chromium fails unexpectedly
                    do {
                        try await convertWithWebKit(inputURL: normalizedInput, outputURL: outputURL)
                        engineUsed = "WebKit natif (repli)"
                    } catch let webkitError {
                        throw ConversionError.conversionFailed(
                            "Chromium a échoué (\(error.localizedDescription)) et le repli WebKit a également échoué (\(webkitError.localizedDescription))."
                        )
                    }
                }
            } else {
                try await convertWithWebKit(inputURL: normalizedInput, outputURL: outputURL)
                engineUsed = "WebKit natif"
            }
        }

        let attrs = try? fm.attributesOfItem(atPath: outputURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let pageCount = countPDFPages(at: outputURL)

        guard fileSize > 0, pageCount > 0 else {
            throw ConversionError.conversionFailed("Le fichier PDF généré est vide ou invalide.")
        }

        let duration = max(0, CFAbsoluteTimeGetCurrent() - startTime)
        return ConversionResult(
            inputURL: normalizedInput,
            outputURL: outputURL,
            pageCount: pageCount,
            fileSizeBytes: fileSize,
            engineUsed: engineUsed,
            durationSeconds: duration
        )
    }

    public static func convertHTMLString(
        _ html: String,
        title: String,
        outputDirectory: URL,
        engine: ConversionEngine = .auto
    ) async throws -> ConversionResult {
        let trimmedHTML = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHTML.isEmpty else {
            throw ConversionError.invalidInput("Le contenu HTML est vide.")
        }

        let sanitizedTitle = sanitizeFilename(title)
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("html2pdf-str-\(UUID().uuidString)", isDirectory: true)

        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let tempHTMLURL = tempDir
            .appendingPathComponent(sanitizedTitle)
            .appendingPathExtension("html")

        do {
            try html.write(to: tempHTMLURL, atomically: true, encoding: .utf8)
        } catch {
            throw ConversionError.conversionFailed("Impossible d'écrire le fichier HTML temporaire : \(error.localizedDescription)")
        }

        let options = ConversionOptions(engine: engine, outputDirectory: outputDirectory)
        return try await convertFile(at: tempHTMLURL, options: options)
    }

    public static func countPDFPages(at url: URL) -> Int {
        guard let doc = PDFDocument(url: url) else { return 0 }
        return doc.pageCount
    }

    // MARK: Filename & URL Helpers

    private static func sanitizeFilename(_ rawTitle: String) -> String {
        var cleaned = rawTitle
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove forbidden / problematic macOS & POSIX filename characters
        let forbidden: Set<Character> = ["/", ":", "\\", "\0", "*", "?", "\"", "<", ">", "|"]
        cleaned = String(cleaned.map { char in
            if forbidden.contains(char) || char.isNewline {
                return "-"
            }
            if let scalar = char.unicodeScalars.first, CharacterSet.controlCharacters.contains(scalar) {
                return " "
            }
            return char
        })

        // Collapse repeated spaces and dashes
        while cleaned.contains("  ") {
            cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
        }

        // Remove leading dots so file is never hidden, and trim trailing spaces/dots
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " ."))

        // Strip trailing .html/.htm/.pdf if user included an extension in the title
        for suffix in [".html", ".htm", ".pdf"] {
            if cleaned.lowercased().hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
            }
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))

        // Enforce a safe length (keeping well below macOS 255-byte UTF-8 filename limit)
        if cleaned.utf8.count > 180 {
            var truncated = ""
            for ch in cleaned {
                if (truncated + String(ch)).utf8.count > 180 {
                    break
                }
                truncated.append(ch)
            }
            cleaned = truncated.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        }

        return cleaned.isEmpty ? "Document" : cleaned
    }

    /// Builds a properly percent-encoded `file://` URL string for Chromium,
    /// handling macOS NFD combining accents, spaces, colons, `#`, `?`, `%`, etc.
    private static func encodedFileURLString(for fileURL: URL) -> String {
        let canonical = URL(fileURLWithPath: fileURL.standardizedFileURL.path)
        return canonical.absoluteString
    }

    /// Atomically moves (or copies across volumes) a generated temporary PDF to `destinationURL`.
    private static func installPDF(from tempPDFURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        guard isValidPDF(at: tempPDFURL) else {
            throw ConversionError.conversionFailed("Le fichier produit n'est pas un PDF valide.")
        }

        if fm.fileExists(atPath: destinationURL.path) {
            do {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempPDFURL)
                return
            } catch {
                // Fallback if replaceItemAt fails across volumes
                try? fm.removeItem(at: destinationURL)
            }
        }

        do {
            try fm.moveItem(at: tempPDFURL, to: destinationURL)
        } catch {
            try fm.copyItem(at: tempPDFURL, to: destinationURL)
            try? fm.removeItem(at: tempPDFURL)
        }
    }

    private static func isValidPDF(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 5),
              let headerStr = String(data: header, encoding: .ascii),
              headerStr == "%PDF-" else {
            return false
        }
        return countPDFPages(at: url) > 0
    }

    // MARK: Chromium Engine

    private static func convertWithChromium(
        inputURL: URL,
        outputURL: URL,
        chromiumPath: String
    ) async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory
            .appendingPathComponent("html2pdf-chromium-\(UUID().uuidString)", isDirectory: true)
        let profileDir = workDir.appendingPathComponent("profile", isDirectory: true)
        let tempPDFURL = workDir.appendingPathComponent("output.pdf")

        try fm.createDirectory(at: profileDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let executableName = URL(fileURLWithPath: chromiumPath).lastPathComponent.lowercased()
        let headlessArg = (executableName.contains("headless-shell") || executableName.contains("headless_shell"))
            ? "--headless"
            : "--headless=new"

        let fileURLString = encodedFileURLString(for: inputURL)

        let args = [
            headlessArg,
            "--disable-gpu",
            "--no-sandbox",
            "--no-pdf-header-footer",
            "--disable-extensions",
            "--disable-background-networking",
            "--disable-default-apps",
            "--no-first-run",
            "--user-data-dir=\(profileDir.path)",
            "--print-to-pdf=\(tempPDFURL.path)",
            fileURLString
        ]

        let (exitCode, stderrText, timedOut) = try await runProcess(
            executablePath: chromiumPath,
            arguments: args,
            timeout: chromiumTimeoutSeconds
        )

        if timedOut {
            throw ConversionError.conversionFailed("Chromium a dépassé le délai maximal de \(Int(chromiumTimeoutSeconds)) secondes.")
        }

        if exitCode != 0 && !isValidPDF(at: tempPDFURL) {
            let trimmedErr = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            let excerpt = trimmedErr.isEmpty ? "Code de sortie \(exitCode)" : String(trimmedErr.prefix(400))
            throw ConversionError.conversionFailed("Chromium a échoué (code \(exitCode)) : \(excerpt)")
        }

        guard fm.fileExists(atPath: tempPDFURL.path),
              let attrs = try? fm.attributesOfItem(atPath: tempPDFURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0 else {
            let trimmedErr = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = trimmedErr.isEmpty ? "Aucun fichier PDF produit." : String(trimmedErr.prefix(400))
            throw ConversionError.conversionFailed("Chromium n'a pas généré de PDF : \(detail)")
        }

        try installPDF(from: tempPDFURL, to: outputURL)
    }

    private final class ProcessCaptureState: @unchecked Sendable {
        private let lock = NSLock()
        private var stderrBuffer = Data()
        private var didResume = false
        private var didTimeOut = false

        func appendStderr(_ data: Data, limit: Int = 65_536) {
            lock.lock()
            if stderrBuffer.count < limit {
                stderrBuffer.append(data)
            }
            lock.unlock()
        }

        func markTimedOutIfPending() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if didResume { return false }
            didTimeOut = true
            return true
        }

        func finish() -> (stderr: String, timedOut: Bool)? {
            lock.lock()
            defer { lock.unlock() }
            guard !didResume else { return nil }
            didResume = true
            let errString = String(data: stderrBuffer, encoding: .utf8) ?? ""
            return (errString, didTimeOut)
        }

        func claimResumeOnLaunchError() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !didResume else { return false }
            didResume = true
            return true
        }
    }

    private static func runProcess(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> (exitCode: Int32, stderr: String, timedOut: Bool) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice

            let stderrPipe = Pipe()
            process.standardError = stderrPipe

            let state = ProcessCaptureState()

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                state.appendStderr(chunk)
            }

            let timeoutWork = DispatchWorkItem {
                guard state.markTimedOutIfPending() else { return }
                if process.isRunning {
                    process.terminate()
                    let pid = process.processIdentifier
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                        if process.isRunning {
                            kill(pid, SIGKILL)
                        }
                    }
                }
            }

            process.terminationHandler = { proc in
                timeoutWork.cancel()
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                if let remaining = try? stderrPipe.fileHandleForReading.readToEnd(), !remaining.isEmpty {
                    state.appendStderr(remaining)
                }
                try? stderrPipe.fileHandleForReading.close()

                guard let result = state.finish() else { return }
                continuation.resume(returning: (proc.terminationStatus, result.stderr, result.timedOut))
            }

            do {
                try process.run()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
            } catch {
                timeoutWork.cancel()
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                try? stderrPipe.fileHandleForReading.close()
                if state.claimResumeOnLaunchError() {
                    continuation.resume(throwing: ConversionError.conversionFailed("Impossible de lancer Chromium : \(error.localizedDescription)"))
                }
            }
        }
    }

    // MARK: WebKit Native Engine

    private static func convertWithWebKit(inputURL: URL, outputURL: URL) async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory
            .appendingPathComponent("html2pdf-webkit-\(UUID().uuidString)", isDirectory: true)
        let tempPDFURL = workDir.appendingPathComponent("output.pdf")

        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        try await WebKitPDFRenderer.render(
            inputURL: inputURL,
            outputPDFURL: tempPDFURL,
            timeout: webkitTimeoutSeconds
        )

        try installPDF(from: tempPDFURL, to: outputURL)
    }
}

// MARK: - @MainActor WebKit PDF Renderer

@MainActor
private final class WebKitPDFRenderer: NSObject, WKNavigationDelegate {

    private var webView: WKWebView!
    private var window: NSWindow!
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    private struct PageBox {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    private struct LayoutInspection {
        let pages: [PageBox]
        let scrollWidth: Double
        let scrollHeight: Double
    }

    static func render(inputURL: URL, outputPDFURL: URL, timeout: TimeInterval) async throws {
        // Ensure AppKit is initialized even when invoked from a headless CLI invocation
        _ = NSApplication.shared

        let renderer = WebKitPDFRenderer()
        try await renderer.performRender(inputURL: inputURL, outputPDFURL: outputPDFURL, timeout: timeout)
    }

    private func performRender(inputURL: URL, outputPDFURL: URL, timeout: TimeInterval) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()

        let initialRect = NSRect(x: 0, y: 0, width: 1200, height: 900)
        webView = WKWebView(frame: initialRect, configuration: config)
        webView.navigationDelegate = self

        // Attach to an offscreen window so WebKit performs full layout and loads webfonts
        window = NSWindow(
            contentRect: NSRect(x: -16000, y: -16000, width: 1200, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 1.0
        window.contentView = webView
        window.orderBack(nil)

        defer {
            timeoutTask?.cancel()
            webView.navigationDelegate = nil
            webView.stopLoading()
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }

        // 1. Load HTML file and wait for navigation completion
        try await loadFile(inputURL: inputURL, timeout: timeout)

        // 2. Wait for webfonts, images, and layout stabilization
        try await waitForResourcesAndLayout()

        // 3. Inspect whether fixed-layout `.page` slide elements exist (e.g., pdf2html)
        let hasPages = try await detectSlidePages()

        if hasPages {
            try await renderSlidePages(to: outputPDFURL)
        } else {
            try await renderGenericDocument(to: outputPDFURL)
        }
    }

    private func loadFile(inputURL: URL, timeout: TimeInterval) async throws {
        let readAccessDir = inputURL.deletingLastPathComponent()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.loadContinuation = continuation

            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, let cont = self.loadContinuation else { return }
                self.loadContinuation = nil
                self.webView.stopLoading()
                cont.resume(throwing: ConversionError.conversionFailed("WebKit a dépassé le délai de chargement (\(Int(timeout)) s)."))
            }

            self.webView.loadFileURL(inputURL, allowingReadAccessTo: readAccessDir)
        }
    }

    private func waitForLayoutFlush(timeoutMs: Int = 150) async throws {
        // Note: On macOS, WebKit suspends requestAnimationFrame indefinitely for offscreen/occluded
        // windows or .prohibited CLI apps. Always race rAF against a short setTimeout + forced layout read.
        let js = """
        void document.documentElement.offsetHeight;
        await Promise.race([
            new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))),
            new Promise(r => setTimeout(r, \(timeoutMs)))
        ]);
        void document.documentElement.offsetHeight;
        return true;
        """
        _ = try await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
    }

    private func waitForResourcesAndLayout() async throws {
        let js = """
        try {
            if (document.fonts && document.fonts.ready) {
                await Promise.race([
                    document.fonts.ready,
                    new Promise(r => setTimeout(r, 3000))
                ]);
            }
        } catch (e) {}
        try {
            const imgs = Array.from(document.images || []);
            await Promise.all(imgs.map(img =>
                img.complete ? Promise.resolve() : new Promise(resolve => {
                    img.addEventListener('load', resolve, { once: true });
                    img.addEventListener('error', resolve, { once: true });
                    setTimeout(resolve, 3000);
                })
            ));
        } catch (e) {}
        return true;
        """
        _ = try await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
        try await waitForLayoutFlush(timeoutMs: 150)
    }

    private func detectSlidePages() async throws -> Bool {
        let js = """
        (() => {
            const pages = Array.from(document.querySelectorAll('.page'));
            if (pages.length === 0) return false;
            return pages.some(p => {
                const r = p.getBoundingClientRect();
                return r.width > 10 && r.height > 10;
            });
        })()
        """
        let result = try await webView.evaluateJavaScript(js)
        return (result as? Bool) ?? false
    }

    private func renderSlidePages(to outputPDFURL: URL) async throws {
        // Inject print-clean CSS so margins/shadows around `.page` slides don't bleed into PDF pages
        let injectCSS = """
        (function() {
            const existing = document.getElementById('__html2pdf_webkit_clean');
            if (existing) existing.remove();
            const style = document.createElement('style');
            style.id = '__html2pdf_webkit_clean';
            style.textContent = `
                html, body {
                    margin: 0 !important;
                    padding: 0 !important;
                    background: #ffffff !important;
                    overflow: visible !important;
                }
                .page {
                    margin: 0 !important;
                    box-shadow: none !important;
                }
            `;
            (document.head || document.documentElement).appendChild(style);
            window.scrollTo(0, 0);
            void document.documentElement.offsetHeight;
        })();
        return true;
        """
        _ = try await webView.callAsyncJavaScript(injectCSS, arguments: [:], in: nil, contentWorld: .page)
        try await waitForLayoutFlush(timeoutMs: 150)

        // First measure page widths to resize viewport width cleanly before final rect read
        var inspection = try await inspectSlideBoxes()
        let maxPageWidth = inspection.pages.map(\.width).max() ?? 1200
        let targetWidth = max(ceil(maxPageWidth), ceil(inspection.scrollWidth), 320)
        // Ensure webView height is large enough to cover the slides smoothly (clamped safely)
        let targetHeight = min(max(ceil(inspection.scrollHeight), 900), 16384)

        let newSize = NSSize(width: targetWidth, height: targetHeight)
        window.setContentSize(newSize)
        webView.frame = NSRect(origin: .zero, size: newSize)

        _ = try await webView.evaluateJavaScript("(() => { window.scrollTo(0, 0); void document.documentElement.offsetHeight; return true; })()")
        try await waitForLayoutFlush(timeoutMs: 150)

        // Re-measure exact bounding rects after viewport resize
        inspection = try await inspectSlideBoxes()
        guard !inspection.pages.isEmpty else {
            throw ConversionError.conversionFailed("Aucun élément .page visible trouvé pour la conversion WebKit.")
        }

        let combinedPDF = PDFDocument()
        for box in inspection.pages {
            let pdfConfig = WKPDFConfiguration()
            pdfConfig.rect = CGRect(x: box.x, y: box.y, width: box.width, height: box.height)

            let pageData = try await webView.pdf(configuration: pdfConfig)
            guard let singleDoc = PDFDocument(data: pageData),
                  let page = singleDoc.page(at: 0) else {
                throw ConversionError.conversionFailed("WebKit n'a pas pu extraire une page PDF.")
            }
            combinedPDF.insert(page, at: combinedPDF.pageCount)
        }

        guard combinedPDF.pageCount > 0, combinedPDF.write(to: outputPDFURL) else {
            throw ConversionError.conversionFailed("Impossible d'enregistrer le PDF assemblé par WebKit.")
        }
    }

    private func inspectSlideBoxes() async throws -> LayoutInspection {
        let js = """
        (() => {
            const sx = window.scrollX || 0;
            const sy = window.scrollY || 0;
            const pages = Array.from(document.querySelectorAll('.page'))
                .map(el => {
                    const r = el.getBoundingClientRect();
                    return { x: r.left + sx, y: r.top + sy, width: r.width, height: r.height };
                })
                .filter(b => b.width > 10 && b.height > 10);
            return {
                pages,
                scrollWidth: Math.max(document.documentElement.scrollWidth || 0, document.body ? document.body.scrollWidth : 0),
                scrollHeight: Math.max(document.documentElement.scrollHeight || 0, document.body ? document.body.scrollHeight : 0)
            };
        })()
        """
        guard let dict = try await webView.evaluateJavaScript(js) as? [String: Any],
              let rawPages = dict["pages"] as? [[String: Any]] else {
            return LayoutInspection(pages: [], scrollWidth: 0, scrollHeight: 0)
        }

        let boxes: [PageBox] = rawPages.compactMap { item in
            guard let x = (item["x"] as? NSNumber)?.doubleValue,
                  let y = (item["y"] as? NSNumber)?.doubleValue,
                  let w = (item["width"] as? NSNumber)?.doubleValue,
                  let h = (item["height"] as? NSNumber)?.doubleValue else {
                return nil
            }
            return PageBox(x: x, y: y, width: w, height: h)
        }
        let scrollWidth = (dict["scrollWidth"] as? NSNumber)?.doubleValue ?? 0
        let scrollHeight = (dict["scrollHeight"] as? NSNumber)?.doubleValue ?? 0
        return LayoutInspection(pages: boxes, scrollWidth: scrollWidth, scrollHeight: scrollHeight)
    }

    private func renderGenericDocument(to outputPDFURL: URL) async throws {
        // Lay out at A4 printable width (794px @ 96dpi) and paginate asynchronously via WKWebView.pdf
        // (avoids NSPrintOperation.run() modal/PrintCore hangs in headless or CLI .prohibited mode)
        let viewportWidth: CGFloat = 794
        let initialHeight: CGFloat = 1123
        window.setContentSize(NSSize(width: viewportWidth, height: initialHeight))
        webView.frame = NSRect(x: 0, y: 0, width: viewportWidth, height: initialHeight)

        try await waitForLayoutFlush(timeoutMs: 150)

        let metricsJS = """
        (() => ({
            width: Math.max(document.documentElement.scrollWidth || 0, document.body ? document.body.scrollWidth : 0, 794),
            height: Math.max(document.documentElement.scrollHeight || 0, document.body ? document.body.scrollHeight : 0, 100)
        }))()
        """
        let metrics = (try? await webView.evaluateJavaScript(metricsJS) as? [String: Any]) ?? [:]
        let contentWidth = max((metrics["width"] as? NSNumber)?.doubleValue ?? Double(viewportWidth), 320)
        let contentHeight = max((metrics["height"] as? NSNumber)?.doubleValue ?? 1123, 100)

        let layoutSize = NSSize(width: ceil(contentWidth), height: min(max(ceil(contentHeight), initialHeight), 16384))
        window.setContentSize(layoutSize)
        webView.frame = NSRect(origin: .zero, size: layoutSize)
        try await waitForLayoutFlush(timeoutMs: 120)

        // A4 aspect ratio (841.89 / 595.28 ≈ 1.4142)
        let pageSliceHeight = contentWidth * (841.89 / 595.28)
        let combinedPDF = PDFDocument()

        var offsetY: Double = 0
        while offsetY < contentHeight - 1 {
            let sliceH = min(pageSliceHeight, contentHeight - offsetY)
            let pdfConfig = WKPDFConfiguration()
            pdfConfig.rect = CGRect(x: 0, y: offsetY, width: contentWidth, height: sliceH)
            let data = try await webView.pdf(configuration: pdfConfig)
            if let singleDoc = PDFDocument(data: data), let page = singleDoc.page(at: 0) {
                combinedPDF.insert(page, at: combinedPDF.pageCount)
            }
            offsetY += pageSliceHeight
        }

        guard combinedPDF.pageCount > 0, combinedPDF.write(to: outputPDFURL) else {
            throw ConversionError.conversionFailed("WebKit n'a pas pu convertir la page HTML en PDF.")
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        timeoutTask?.cancel()
        guard let cont = loadContinuation else { return }
        loadContinuation = nil
        cont.resume()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        timeoutTask?.cancel()
        guard let cont = loadContinuation else { return }
        loadContinuation = nil
        cont.resume(throwing: ConversionError.conversionFailed("Erreur de chargement WebKit : \(error.localizedDescription)"))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        timeoutTask?.cancel()
        guard let cont = loadContinuation else { return }
        loadContinuation = nil
        cont.resume(throwing: ConversionError.conversionFailed("Impossible d'ouvrir le fichier HTML dans WebKit : \(error.localizedDescription)"))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        timeoutTask?.cancel()
        guard let cont = loadContinuation else { return }
        loadContinuation = nil
        cont.resume(throwing: ConversionError.conversionFailed("Le processus WebKit s'est arrêté de manière inattendue."))
    }
}
