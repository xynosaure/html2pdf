import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ConversionStore

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            VStack(spacing: 14) {
                actionBar

                DropZoneView(
                    isCompact: !store.items.isEmpty,
                    onDropURLs: { urls in
                        store.enqueue(urls: urls)
                    },
                    onTapBrowse: {
                        store.openFilesPanel()
                    }
                )

                settingsStrip

                if let banner = store.bannerMessage {
                    bannerView(message: banner, isError: store.bannerIsError, showSafariTips: store.showSafariHelp)
                }

                queueSection
            }
            .padding(16)
        }
        .frame(minWidth: 620, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $store.showPasteSheet) {
            PasteHTMLSheet(
                destinationLabel: store.outputDirectory?.lastPathComponent ?? "Bureau",
                onConvert: { html, title in
                    store.convertPastedHTML(html: html, title: title)
                }
            )
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.14, green: 0.45, blue: 0.94), Color(red: 0.35, green: 0.28, blue: 0.88)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 36, height: 36)

                Image(systemName: "doc.richtext.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("HTML2PDF")
                    .font(.system(size: 16, weight: .bold))
                Text("Conversion vectorielle HTML vers PDF pour diapositives et pages web")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            chromiumStatusBadge
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var chromiumStatusBadge: some View {
        let detected = store.chromiumPath != nil
        return HStack(spacing: 6) {
            Circle()
                .fill(detected ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            Text(detected ? "Chromium détecté" : "WebKit natif uniquement")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(detected ? Color.green.opacity(0.12) : Color.orange.opacity(0.14))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(detected ? Color.green.opacity(0.32) : Color.orange.opacity(0.35), lineWidth: 1)
        )
        .help(store.chromiumPath ?? "Aucun navigateur Chromium détecté — le moteur WebKit natif sera utilisé.")
        .onTapGesture {
            store.refreshChromiumStatus()
        }
    }

    // MARK: - Action Bar

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button {
                store.openFilesPanel()
            } label: {
                Label("Fichiers HTML…", systemImage: "doc.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            Button {
                store.openFolderPanel()
            } label: {
                Label("Dossier…", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button {
                store.captureSafariTab()
            } label: {
                if store.isCapturingSafari {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Capture Safari…")
                    }
                } else {
                    Label("Capturer Safari", systemImage: "safari")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(store.isCapturingSafari)

            Button {
                store.showPasteSheet = true
            } label: {
                Label("Coller HTML", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Spacer()
        }
    }

    // MARK: - Settings Strip

    private var settingsStrip: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("Moteur :")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    Picker("", selection: $store.selectedEngine) {
                        ForEach(ConversionEngine.allCases) { engine in
                            Text(engine.rawValue).tag(engine)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 235)
                }

                Divider()
                    .frame(height: 18)

                HStack(spacing: 6) {
                    Text("Destination :")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    Menu {
                        Button {
                            store.outputDirectory = nil
                        } label: {
                            HStack {
                                Text("Même dossier que le HTML")
                                if store.outputDirectory == nil {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }

                        Divider()

                        Button("Choisir un dossier…") {
                            store.chooseOutputDirectoryPanel()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: store.outputDirectory == nil ? "folder" : "folder.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.accentColor)
                            Text(store.outputDirectory?.lastPathComponent ?? "Même dossier que le HTML")
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(store.outputDirectory?.path ?? "Chaque PDF est enregistré dans le même dossier que son fichier HTML source.")
                }

                Spacer(minLength: 8)
            }

            HStack {
                Toggle("Ouvrir le PDF après conversion", isOn: $store.openAfterConversion)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Spacer()

                if store.completedCount > 0 {
                    Text("\(store.completedCount) PDF · \(store.totalPagesConverted) pages")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Banner / Safari Help

    private func bannerView(message: String, isError: Bool, showSafariTips: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(isError ? Color.orange : Color.accentColor)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if showSafariTips {
                    Text("Pour activer la capture Safari : Safari → Réglages → Avancées → cochez « Afficher les fonctionnalités pour les développeurs web », puis menu Développement → cochez « Autoriser JavaScript à partir d'Apple Events ».")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()

            Button {
                store.clearBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Fermer ce message")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill((isError ? Color.orange : Color.accentColor).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((isError ? Color.orange : Color.accentColor).opacity(0.32), lineWidth: 1)
        )
    }

    // MARK: - Queue Section

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("File de conversion")
                    .font(.system(size: 13, weight: .semibold))

                if !store.items.isEmpty {
                    Text("\(store.items.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }

                Spacer()

                Button {
                    store.clearItems()
                } label: {
                    Label("Effacer la liste", systemImage: "trash")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .disabled(store.items.isEmpty)
            }

            Group {
                if store.items.isEmpty {
                    VStack(spacing: 6) {
                        Spacer()
                        Image(systemName: "tray")
                            .font(.system(size: 24))
                            .foregroundStyle(.tertiary)
                        Text("Aucune conversion pour le moment")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Glissez vos fichiers HTML ci-dessus, capturez l'onglet Safari ou utilisez le bouton « Fichiers HTML… ».")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(store.items) { item in
                                ConversionRowView(
                                    item: item,
                                    onReveal: { url in store.openInFinder(url) },
                                    onOpen: { url in store.openPDF(url) },
                                    onRetry: { store.retryItem(id: item.id) }
                                )
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
            )
        }
    }
}

// MARK: - Queue Row

private struct ConversionRowView: View {
    let item: ConversionItem
    let onReveal: (URL) -> Void
    let onOpen: (URL) -> Void
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            statusIcon
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(rowTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                subtitleView
            }

            Spacer(minLength: 8)

            trailingActions
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var rowTitle: String {
        if case .completed(let result) = item.status {
            return result.outputURL.lastPathComponent
        }
        return item.displayName
    }

    private var borderColor: Color {
        switch item.status {
        case .failed:
            return Color.red.opacity(0.32)
        case .converting:
            return Color.accentColor.opacity(0.38)
        default:
            return Color.secondary.opacity(0.14)
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.status {
        case .pending:
            Image(systemName: "clock")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        case .converting:
            ProgressView()
                .controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var subtitleView: some View {
        switch item.status {
        case .pending:
            Text("En attente…")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

        case .converting:
            Text("Conversion en cours…")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.accentColor)

        case .completed(let result):
            let pageLabel = result.pageCount == 1 ? "1 page" : "\(result.pageCount) pages"
            let sizeStr = formatFileSize(result.fileSizeBytes)
            let durStr = formatDuration(result.durationSeconds)
            Text("\(pageLabel) · \(sizeStr) · \(result.engineUsed) · \(durStr)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

        case .failed(let message):
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.red)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var trailingActions: some View {
        switch item.status {
        case .completed(let result):
            HStack(spacing: 6) {
                Button {
                    onReveal(result.outputURL)
                } label: {
                    Label("Afficher dans le Finder", systemImage: "folder")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Afficher dans le Finder")

                Button {
                    onOpen(result.outputURL)
                } label: {
                    Label("Ouvrir", systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Ouvrir le PDF")
            }

        case .failed:
            Button {
                onRetry()
            } label: {
                Label("Réessayer", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

        default:
            EmptyView()
        }
    }
}

// MARK: - Paste HTML Sheet

private struct PasteHTMLSheet: View {
    let destinationLabel: String
    let onConvert: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String = "Document HTML"
    @State private var htmlContent: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Coller du code HTML")
                        .font(.system(size: 15, weight: .bold))
                    Text("Le PDF sera enregistré dans : \(destinationLabel)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Depuis le presse-papiers") {
                    pasteFromClipboard()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Text("Nom du fichier :")
                    .font(.system(size: 12.5, weight: .medium))
                TextField("Nom du PDF (sans .pdf)", text: $title)
                    .textFieldStyle(.roundedBorder)
                Text(".pdf")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Code HTML :")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                TextEditor(text: $htmlContent)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 210)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
                    )
            }

            HStack {
                Spacer()
                Button("Annuler") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Convertir en PDF") {
                    onConvert(htmlContent, title)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(htmlContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 540, height: 390)
        .onAppear {
            prefillIfClipboardLooksLikeHTML()
        }
    }

    private func pasteFromClipboard() {
        if let str = NSPasteboard.general.string(forType: .html)
            ?? NSPasteboard.general.string(forType: .string) {
            htmlContent = str
        }
    }

    private func prefillIfClipboardLooksLikeHTML() {
        if let html = NSPasteboard.general.string(forType: .html), !html.isEmpty {
            htmlContent = html
            return
        }
        if let str = NSPasteboard.general.string(forType: .string) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.hasPrefix("<!doctype") || trimmed.hasPrefix("<html") || trimmed.contains("<body") || trimmed.contains("<div") {
                htmlContent = str
            }
        }
    }
}
