import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DropZoneView: View {
    let isCompact: Bool
    let onDropURLs: ([URL]) -> Void
    let onTapBrowse: () -> Void

    @State private var isTargeted = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.11) : Color(nsColor: .controlBackgroundColor).opacity(0.75))

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.32),
                    style: StrokeStyle(lineWidth: isTargeted ? 2.2 : 1.5, dash: [7, 5])
                )

            VStack(spacing: isCompact ? 6 : 10) {
                ZStack {
                    Circle()
                        .fill(isTargeted ? Color.accentColor.opacity(0.18) : Color.accentColor.opacity(0.10))
                        .frame(width: isCompact ? 42 : 54, height: isCompact ? 42 : 54)

                    Image(systemName: isTargeted ? "arrow.down.doc.fill" : "doc.badge.arrow.up")
                        .font(.system(size: isCompact ? 20 : 25, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(spacing: 3) {
                    Text(isTargeted ? "Relâchez pour convertir en PDF" : "Glissez-déposez vos fichiers HTML ou dossiers ici")
                        .font(.system(size: isCompact ? 13.5 : 15, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text("Fichiers .html / .htm ou dossiers complets — ou cliquez pour parcourir")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, isCompact ? 14 : 24)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: isCompact ? 112 : 162)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            onTapBrowse()
        }
        .animation(.easeInOut(duration: 0.16), value: isTargeted)
        .animation(.easeInOut(duration: 0.2), value: isCompact)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !validProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var collectedURLs: [URL] = []

        for provider in validProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }

                var resolvedURL: URL?
                if let data = item as? Data {
                    if let urlString = String(data: data, encoding: .utf8) {
                        resolvedURL = URL(string: urlString)
                    }
                    if resolvedURL == nil {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    }
                } else if let url = item as? URL {
                    resolvedURL = url
                } else if let nsURL = item as? NSURL {
                    resolvedURL = nsURL as URL
                }

                if let fileURL = resolvedURL, fileURL.isFileURL {
                    lock.lock()
                    collectedURLs.append(fileURL)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            if !collectedURLs.isEmpty {
                onDropURLs(collectedURLs)
            }
        }

        return true
    }
}
