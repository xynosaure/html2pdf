import Foundation
import AppKit

// MARK: - CapturedPage

public struct CapturedPage: Sendable {
    public let title: String
    public let url: String
    public let html: String

    public init(title: String, url: String, html: String) {
        self.title = title
        self.url = url
        self.html = html
    }
}

// MARK: - SafariCapture

public final class SafariCapture: Sendable {

    private static let captureTimeoutSeconds: TimeInterval = 20.0

    /// Captures the active tab's title, URL, and full serialized DOM (`document.documentElement.outerHTML`)
    /// from Safari's front window via AppleScript (`osascript`).
    public static func captureActiveTab() async throws -> CapturedPage {
        // Fast check before invoking osascript so we give an instant, clean message if Safari is closed
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty {
            throw ConversionError.safariCaptureFailed(
                "Safari n'est pas ouvert. Ouvrez Safari sur la page à convertir puis réessayez."
            )
        }

        let separator = "<<<HTML2PDF_SAFARI_SEP_\(UUID().uuidString)>>>"

        let script = """
        on run argv
            set sep to item 1 of argv
            if application "Safari" is not running then
                return "ERR_NOT_RUNNING"
            end if
            tell application "Safari"
                if (count of windows) is 0 then
                    return "ERR_NO_WINDOW"
                end if
                try
                    set currentTab to current tab of front window
                on error
                    return "ERR_NO_TAB"
                end try
                set tabTitle to ""
                set tabURL to ""
                try
                    set tabTitle to name of currentTab
                end try
                try
                    set tabURL to URL of currentTab
                end try
                if tabURL is missing value or tabURL is "" then
                    return "ERR_EMPTY_PAGE"
                end if
                try
                    set pageHTML to do JavaScript "document.documentElement ? document.documentElement.outerHTML : ''" in currentTab
                on error errMsg number errNum
                    return "ERR_JS:" & (errNum as string) & ":" & errMsg
                end try
                if pageHTML is missing value or pageHTML is "" then
                    return "ERR_EMPTY_HTML"
                end if
                return "OK" & sep & tabTitle & sep & tabURL & sep & pageHTML
            end tell
        end run
        """

        let (exitCode, stdoutText, stderrText, timedOut) = try await runOsascript(
            script: script,
            arguments: [separator],
            timeout: captureTimeoutSeconds
        )

        if timedOut {
            throw ConversionError.safariCaptureFailed(
                "La capture de l'onglet Safari a expiré. Vérifiez si Safari ou macOS affiche une demande d'autorisation."
            )
        }

        let trimmedOut = stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedErr = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)

        if exitCode != 0 && trimmedOut.isEmpty {
            throw mapAppleScriptError(stderr: trimmedErr, exitCode: exitCode)
        }

        if trimmedOut == "ERR_NOT_RUNNING" {
            throw ConversionError.safariCaptureFailed(
                "Safari n'est pas ouvert. Ouvrez Safari sur la page à convertir puis réessayez."
            )
        }

        if trimmedOut == "ERR_NO_WINDOW" || trimmedOut == "ERR_NO_TAB" {
            throw ConversionError.safariCaptureFailed(
                "Aucune fenêtre ou aucun onglet actif n'est ouvert dans Safari."
            )
        }

        if trimmedOut == "ERR_EMPTY_PAGE" {
            throw ConversionError.safariCaptureFailed(
                "L'onglet actif de Safari ne contient aucune page web (page de démarrage ou onglet vide)."
            )
        }

        if trimmedOut == "ERR_EMPTY_HTML" {
            throw ConversionError.safariCaptureFailed(
                "Impossible de lire le contenu HTML de la page active dans Safari (page protégée ou vide)."
            )
        }

        if trimmedOut.hasPrefix("ERR_JS:") {
            let detail = String(trimmedOut.dropFirst("ERR_JS:".count))
            throw mapJavaScriptError(detail: detail)
        }

        let parts = stdoutText.components(separatedBy: separator)
        guard parts.count >= 4, parts[0].trimmingCharacters(in: .whitespacesAndNewlines) == "OK" else {
            if !trimmedErr.isEmpty {
                throw mapAppleScriptError(stderr: trimmedErr, exitCode: exitCode)
            }
            throw ConversionError.safariCaptureFailed(
                "Réponse inattendue de Safari lors de la capture de l'onglet."
            )
        }

        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let url = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        // Rejoin remaining components in case separator somehow appeared (practically impossible with UUID)
        let rawHTML = parts[3...].joined(separator: separator)
        let html = rawHTML.hasSuffix("\n") ? String(rawHTML.dropLast()) : rawHTML

        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversionError.safariCaptureFailed(
                "Le HTML récupéré depuis Safari est vide."
            )
        }

        let effectiveTitle = title.isEmpty ? (URL(string: url)?.host ?? "Page Safari") : title
        return CapturedPage(title: effectiveTitle, url: url, html: html)
    }

    // MARK: Error Formatting

    private static func mapJavaScriptError(detail: String) -> ConversionError {
        let lower = detail.lowercased()
        if lower.contains("apple events")
            || lower.contains("javascript")
            || lower.contains("autoriser")
            || lower.contains("develop")
            || lower.contains("-1728")
            || lower.contains("-10000")
        {
            return .safariCaptureFailed(
                """
                Safari bloque l'exécution de JavaScript via Apple Events. Pour activer la capture :
                1. Dans Safari, ouvrez Réglages → Avancées et cochez « Afficher les fonctionnalités pour les développeurs web ».
                2. Dans la barre de menus, ouvrez Développement et cochez « Autoriser JavaScript à partir d'Apple Events ».
                3. Réessayez la capture.
                """
            )
        }

        if lower.contains("-1743") || lower.contains("not authorized") || lower.contains("non autoris") {
            return .safariCaptureFailed(
                "L'application n'est pas autorisée à contrôler Safari. Ouvrez Réglages Système → Confidentialité et sécurité → Automatisation et activez Safari pour HTML2PDF."
            )
        }

        return .safariCaptureFailed(
            "Erreur lors de la lecture de la page Safari : \(detail)"
        )
    }

    private static func mapAppleScriptError(stderr: String, exitCode: Int32) -> ConversionError {
        let lower = stderr.lowercased()
        if lower.contains("-600") || lower.contains("n’est pas ouverte") || lower.contains("n'est pas ouverte") || lower.contains("isn’t running") || lower.contains("isn't running") {
            return .safariCaptureFailed(
                "Safari n'est pas ouvert. Ouvrez Safari sur la page à convertir puis réessayez."
            )
        }
        if lower.contains("-1743") || lower.contains("not authorized to send apple events") || lower.contains("non autoris") {
            return .safariCaptureFailed(
                "Autorisation macOS requise pour contrôler Safari. Ouvrez Réglages Système → Confidentialité et sécurité → Automatisation et activez Safari pour HTML2PDF."
            )
        }
        if lower.contains("apple events") || lower.contains("allow javascript") || lower.contains("autoriser javascript") {
            return mapJavaScriptError(detail: stderr)
        }
        let detail = stderr.isEmpty ? "Code d'erreur osascript \(exitCode)." : String(stderr.prefix(400))
        return .safariCaptureFailed("Impossible de communiquer avec Safari : \(detail)")
    }

    // MARK: Async osascript Runner

    private final class OsascriptCaptureState: @unchecked Sendable {
        private let lock = NSLock()
        private var stdoutData = Data()
        private var stderrData = Data()
        private var didResume = false
        private var didTimeOut = false

        func appendStdout(_ data: Data) {
            lock.lock()
            stdoutData.append(data)
            lock.unlock()
        }

        func appendStderr(_ data: Data, limit: Int = 65_536) {
            lock.lock()
            if stderrData.count < limit {
                stderrData.append(data)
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

        func finish() -> (stdout: String, stderr: String, timedOut: Bool)? {
            lock.lock()
            defer { lock.unlock() }
            guard !didResume else { return nil }
            didResume = true
            let outStr = String(data: stdoutData, encoding: .utf8) ?? ""
            let errStr = String(data: stderrData, encoding: .utf8) ?? ""
            return (outStr, errStr, didTimeOut)
        }

        func claimResumeOnLaunchError() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !didResume else { return false }
            didResume = true
            return true
        }
    }

    private static func runOsascript(
        script: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-"] + arguments

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let state = OsascriptCaptureState()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                state.appendStdout(chunk)
            }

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
                }
            }

            process.terminationHandler = { proc in
                timeoutWork.cancel()
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                if let remOut = try? stdoutPipe.fileHandleForReading.readToEnd(), !remOut.isEmpty {
                    state.appendStdout(remOut)
                }
                if let remErr = try? stderrPipe.fileHandleForReading.readToEnd(), !remErr.isEmpty {
                    state.appendStderr(remErr)
                }

                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()

                guard let result = state.finish() else { return }
                continuation.resume(returning: (proc.terminationStatus, result.stdout, result.stderr, result.timedOut))
            }

            do {
                try process.run()

                // Write AppleScript source to stdin and close EOF
                if let scriptData = script.data(using: .utf8) {
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: scriptData)
                }
                try? stdinPipe.fileHandleForWriting.close()

                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
            } catch {
                timeoutWork.cancel()
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                try? stdinPipe.fileHandleForWriting.close()
                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()

                if state.claimResumeOnLaunchError() {
                    continuation.resume(throwing: ConversionError.safariCaptureFailed(
                        "Impossible d'exécuter osascript : \(error.localizedDescription)"
                    ))
                }
            }
        }
    }
}
