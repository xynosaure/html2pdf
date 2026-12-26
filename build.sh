#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BUNDLE="${SCRIPT_DIR}/HTML2PDF.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
SOURCES_DIR="${SCRIPT_DIR}/Sources"

ARCH="$(uname -m)"
if [[ "${ARCH}" != "arm64" && "${ARCH}" != "x86_64" ]]; then
    ARCH="arm64"
fi
TARGET="${ARCH}-apple-macosx13.0"

# Préfère CommandLineTools (évite le blocage de licence Xcode.app si non acceptée)
if [[ -x "/Library/Developer/CommandLineTools/usr/bin/swiftc" && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk" ]]; then
    export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
    SWIFTC="/Library/Developer/CommandLineTools/usr/bin/swiftc"
    SDK_FLAGS=(-sdk "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk")
else
    SWIFTC="swiftc"
    SDK_FLAGS=()
fi

echo "==> Compilation de HTML2PDF.app (cible : ${TARGET})"

# Vérification des sources
if [[ ! -d "${SOURCES_DIR}" ]]; then
    echo "Erreur : dossier Sources introuvable dans ${SCRIPT_DIR}" >&2
    exit 1
fi

SWIFT_FILES=()
for f in "${SOURCES_DIR}"/*.swift; do
    if [[ -f "$f" ]]; then
        SWIFT_FILES+=("$f")
    fi
done

if [[ ${#SWIFT_FILES[@]} -eq 0 ]]; then
    echo "Erreur : aucun fichier .swift trouvé dans ${SOURCES_DIR}" >&2
    exit 1
fi

# Préparation de l'arborescence du bundle .app
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

# 1. Génération de l'icône vectorielle AppIcon.icns via CoreGraphics/AppKit
TMP_BUILD_DIR="$(mktemp -d "/tmp/html2pdf_build_XXXXXX")"
trap 'rm -rf "${TMP_BUILD_DIR}"' EXIT

MODULE_CACHE_DIR="/tmp/html2pdf_swift_module_cache"
mkdir -p "${MODULE_CACHE_DIR}"
export CLANG_MODULE_CACHE_PATH="${MODULE_CACHE_DIR}"

ICON_GEN_SWIFT="${TMP_BUILD_DIR}/gen_icon.swift"
cat > "${ICON_GEN_SWIFT}" <<'SWIFT_EOF'
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: gen_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputICNSPath = CommandLine.arguments[1]

func renderIcon(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS squircle padding (~9.5% margin)
    let margin = s * 0.085
    let cardRect = CGRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.035, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.14, green: 0.34, blue: 0.85, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient background inside squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        NSColor(calibratedRed: 0.12, green: 0.48, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.31, green: 0.25, blue: 0.86, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.17, green: 0.14, blue: 0.56, alpha: 1.0).cgColor
    ] as CFArray
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Soft top highlight sheen
    let sheenRect = CGRect(x: cardRect.minX - cardRect.width * 0.1, y: cardRect.midY + cardRect.height * 0.05, width: cardRect.width * 1.2, height: cardRect.height * 0.65)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.fillEllipse(in: sheenRect)
    ctx.restoreGState()

    // Inner subtle border
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // White document sheet
    let docW = cardRect.width * 0.56
    let docH = cardRect.height * 0.66
    let docX = cardRect.midX - docW * 0.5
    let docY = cardRect.midY - docH * 0.44
    let docRect = CGRect(x: docX, y: docY, width: docW, height: docH)
    let docRadius = docW * 0.12
    let foldSize = docW * 0.24

    let docPath = CGMutablePath()
    docPath.move(to: CGPoint(x: docRect.minX + docRadius, y: docRect.minY))
    docPath.addLine(to: CGPoint(x: docRect.maxX - docRadius, y: docRect.minY))
    docPath.addQuadCurve(to: CGPoint(x: docRect.maxX, y: docRect.minY + docRadius), control: CGPoint(x: docRect.maxX, y: docRect.minY))
    docPath.addLine(to: CGPoint(x: docRect.maxX, y: docRect.maxY - foldSize))
    docPath.addLine(to: CGPoint(x: docRect.maxX - foldSize, y: docRect.maxY))
    docPath.addLine(to: CGPoint(x: docRect.minX + docRadius, y: docRect.maxY))
    docPath.addQuadCurve(to: CGPoint(x: docRect.minX, y: docRect.maxY - docRadius), control: CGPoint(x: docRect.minX, y: docRect.maxY))
    docPath.addLine(to: CGPoint(x: docRect.minX, y: docRect.minY + docRadius))
    docPath.addQuadCurve(to: CGPoint(x: docRect.minX + docRadius, y: docRect.minY), control: CGPoint(x: docRect.minX, y: docRect.minY))
    docPath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    ctx.addPath(docPath)
    ctx.setFillColor(NSColor(calibratedWhite: 0.99, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Folded corner flap
    let foldPath = CGMutablePath()
    foldPath.move(to: CGPoint(x: docRect.maxX - foldSize, y: docRect.maxY))
    foldPath.addLine(to: CGPoint(x: docRect.maxX - foldSize, y: docRect.maxY - foldSize))
    foldPath.addLine(to: CGPoint(x: docRect.maxX, y: docRect.maxY - foldSize))
    foldPath.closeSubpath()
    ctx.addPath(foldPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.84, green: 0.88, blue: 0.96, alpha: 1.0).cgColor)
    ctx.fillPath()

    // "</>" HTML glyph inside upper half of document
    let codeFontSize = docW * 0.30
    let codeFont = NSFont.monospacedSystemFont(ofSize: codeFontSize, weight: .bold)
    let codeAttrs: [NSAttributedString.Key: Any] = [
        .font: codeFont,
        .foregroundColor: NSColor(calibratedRed: 0.16, green: 0.34, blue: 0.84, alpha: 1.0)
    ]
    let codeStr = NSAttributedString(string: "</>", attributes: codeAttrs)
    let codeSize = codeStr.size()
    let codePoint = CGPoint(
        x: docRect.midX - codeSize.width * 0.5,
        y: docRect.minY + docH * 0.44
    )
    codeStr.draw(at: codePoint)

    // Coral-red "PDF" pill badge overlapping bottom of document
    let badgeW = cardRect.width * 0.60
    let badgeH = cardRect.height * 0.235
    let badgeRect = CGRect(
        x: cardRect.midX - badgeW * 0.5,
        y: docRect.minY - badgeH * 0.18,
        width: badgeW,
        height: badgeH
    )
    let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: badgeH * 0.34, cornerHeight: badgeH * 0.34, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025, color: NSColor.black.withAlphaComponent(0.30).cgColor)
    ctx.addPath(badgePath)
    ctx.setFillColor(NSColor(calibratedRed: 0.91, green: 0.22, blue: 0.27, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Badge gradient
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.clip()
    let badgeColors = [
        NSColor(calibratedRed: 0.96, green: 0.30, blue: 0.31, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.80, green: 0.13, blue: 0.22, alpha: 1.0).cgColor
    ] as CFArray
    if let bGrad = CGGradient(colorsSpace: colorSpace, colors: badgeColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bGrad,
            start: CGPoint(x: badgeRect.midX, y: badgeRect.maxY),
            end: CGPoint(x: badgeRect.midX, y: badgeRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // "PDF" label centered in badge
    let pdfFont = NSFont.systemFont(ofSize: badgeH * 0.58, weight: .heavy)
    let pdfAttrs: [NSAttributedString.Key: Any] = [
        .font: pdfFont,
        .foregroundColor: NSColor.white,
        .kern: badgeH * 0.04
    ]
    let pdfStr = NSAttributedString(string: "PDF", attributes: pdfAttrs)
    let pdfSize = pdfStr.size()
    let pdfPoint = CGPoint(
        x: badgeRect.midX - pdfSize.width * 0.5,
        y: badgeRect.midY - pdfSize.height * 0.52
    )
    pdfStr.draw(at: pdfPoint)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let icnsEntries: [(String, Int)] = [
    ("icp4", 16),   // 16x16 @1x
    ("ic11", 32),   // 16x16 @2x
    ("icp5", 32),   // 32x32 @1x
    ("ic12", 64),   // 32x32 @2x
    ("ic07", 128),  // 128x128 @1x
    ("ic13", 256),  // 128x128 @2x
    ("ic08", 256),  // 256x256 @1x
    ("ic14", 512),  // 256x256 @2x
    ("ic09", 512),  // 512x512 @1x
    ("ic10", 1024)  // 512x512 @2x
]

var renderedCache: [Int: Data] = [:]
var body = Data()

for (chunkType, size) in icnsEntries {
    let pngData: Data
    if let cached = renderedCache[size] {
        pngData = cached
    } else {
        guard let data = renderIcon(pixelSize: size) else {
            fputs("Erreur lors du rendu de l'icône \(size)px\n", stderr)
            exit(1)
        }
        renderedCache[size] = data
        pngData = data
    }

    var chunkLen = UInt32(8 + pngData.count).bigEndian
    body.append(contentsOf: chunkType.utf8)
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(pngData)
}

var icnsData = Data()
var totalLen = UInt32(8 + body.count).bigEndian
icnsData.append(contentsOf: "icns".utf8)
withUnsafeBytes(of: &totalLen) { icnsData.append(contentsOf: $0) }
icnsData.append(body)

let outURL = URL(fileURLWithPath: outputICNSPath)
try icnsData.write(to: outURL)

// Vérification via NSImage
guard let img = NSImage(contentsOf: outURL), !img.representations.isEmpty else {
    fputs("Erreur : AppIcon.icns généré invalide\n", stderr)
    exit(1)
}
SWIFT_EOF

echo "==> Génération de AppIcon.icns…"
ICON_GEN_BIN="${TMP_BUILD_DIR}/gen_icon"
"${SWIFTC}" "${SDK_FLAGS[@]}" -module-cache-path "${MODULE_CACHE_DIR}" \
    -target "${TARGET}" \
    -framework AppKit \
    -framework CoreGraphics \
    -o "${ICON_GEN_BIN}" \
    "${ICON_GEN_SWIFT}"
"${ICON_GEN_BIN}" "${RESOURCES_DIR}/AppIcon.icns"

# 2. Copie et validation de Info.plist
echo "==> Copie et validation de Info.plist…"
cp "${SCRIPT_DIR}/Info.plist" "${CONTENTS_DIR}/Info.plist"
plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

# 3. Compilation Swift avec swiftc
echo "==> Compilation des sources Swift (${#SWIFT_FILES[@]} fichiers)…"
"${SWIFTC}" "${SDK_FLAGS[@]}" -O -parse-as-library \
    -module-cache-path "${MODULE_CACHE_DIR}" \
    -target "${TARGET}" \
    -framework SwiftUI \
    -framework AppKit \
    -framework WebKit \
    -framework PDFKit \
    -framework UniformTypeIdentifiers \
    -o "${MACOS_DIR}/HTML2PDF" \
    "${SWIFT_FILES[@]}"

chmod +x "${MACOS_DIR}/HTML2PDF"

# 4. Signature ad-hoc
echo "==> Signature ad-hoc du bundle…"
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> Compilation terminée avec succès : ${APP_BUNDLE}"
