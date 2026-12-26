# HTML2PDF for macOS

A native macOS SwiftUI application, CLI tool, Finder Quick Action, and Safari Web Extension to convert fixed-layout HTML slide decks (`pdf2html`-style `.page` layouts with embedded fonts & `@page` rules) and regular web pages into crisp vector PDFs.

> **Language note:** The application UI, Safari extension popup, bookmarklets, and Finder Quick Action are presented in **French**.

---

## Features

- **Native macOS App (`HTML2PDF.app`)**: Drag and drop `.html` / `.htm` files or entire folders onto the window or app icon, use Finder's **Open With → HTML2PDF**, or paste raw HTML directly from the clipboard.
- **Dual Rendering Engine**:
  - **Auto (`Chromium → WebKit`)** *(default)*: Automatically detects headless Chromium (`Google Chrome for Testing` via Playwright cache, Google Chrome, Brave, Microsoft Edge, or Chromium) for maximum fidelity with embedded fonts, SVG graphics, and `@page` slide dimensions, falling back cleanly to native **WebKit** (`WKWebView` + `PDFKit`).
  - Properly handles macOS NFD accented filenames, spaces, colons, and multi-page `.page` slide decks.
- **Batch CLI Mode**: Run `./HTML2PDF.app/Contents/MacOS/HTML2PDF --convert <files...>` silently from scripts or Finder Quick Actions.
- **Safari Integration (3 options)**:
  1. **Native Safari Web Extension (`HTML2PDF Safari.app`)**: Manifest V3 toolbar popup with 1-click handoff (`html2pdf://capture-safari`), full DOM + same-origin CSS export, and slide-aware print-to-PDF.
  2. **Built-in "Capturer Safari" button**: Reads the active Safari tab directly from `HTML2PDF.app` via Apple Events.
  3. **Zero-Xcode Safari Bookmarklets (`SafariBookmarklet.html`)**: Drag-and-drop favorites bar buttons for instant capture or standalone `.html` download.
- **Finder Quick Action**: Right-click any `.html` file(s) or folder in Finder → **Quick Actions → Convertir HTML en PDF**.

---

## Requirements

- **macOS 13 (Ventura) or later** (Apple Silicon `arm64` or Intel `x86_64`)
- **Swift Command Line Tools** (`xcode-select --install`) — sufficient to compile `HTML2PDF.app` (no full Xcode required)
- **Optional (recommended)**: Any Chromium-based browser (Google Chrome, Brave, Edge, Chromium, or Playwright's Chromium) for highest-fidelity `@page` rendering; otherwise native WebKit is used automatically
- **Optional**: Full **Xcode** only if you want to compile `HTML2PDF Safari.app`

---

## Quick Start

### 1. Build `HTML2PDF.app`

```bash
git clone https://github.com/xynosaure/html2pdf.git
cd html2pdf
./build.sh
```

This compiles the Swift sources directly with `swiftc`, generates `AppIcon.icns`, bundles `./HTML2PDF.app`, and ad-hoc signs it. You can run it in place or move `HTML2PDF.app` to `/Applications/`.

### 2. CLI Usage

```bash
./HTML2PDF.app/Contents/MacOS/HTML2PDF --convert slides.html folder/
./HTML2PDF.app/Contents/MacOS/HTML2PDF --convert --engine webkit --output ./pdfs slides.html
./HTML2PDF.app/Contents/MacOS/HTML2PDF --help
```

---

## Safari Integration

### Option A — Native Safari Web Extension (requires Xcode)

Generate the Xcode project and build `./HTML2PDF Safari.app` with ad-hoc signing:

```bash
./SafariExtension/convert_to_xcode.sh --build
```

To enable the extension in Safari:
1. Launch **`HTML2PDF Safari.app`** once to register the extension with macOS.
2. In Safari, open **Settings → Advanced** and enable **Show features for web developers**.
3. In Safari's menu bar, enable **Develop → Allow Unsigned Extensions** *(required for local ad-hoc builds)*.
4. Open **Safari → Settings → Extensions** and check **HTML2PDF pour Safari**.
5. For 1-click direct conversion (**Envoyer à HTML2PDF.app**), also enable **Develop → Allow JavaScript from Apple Events**.

### Option B — Built-in Capture & Zero-Xcode Bookmarklets

- **Direct capture from `HTML2PDF.app`**: Enable **Develop → Allow JavaScript from Apple Events** in Safari, then click **Capturer Safari** inside `HTML2PDF.app`.
- **Bookmarklets**: Open `SafariBookmarklet.html` in Safari, show the Favorites bar (`⇧⌘B`), and drag **« → HTML → PDF »** (triggers `html2pdf://capture-safari`) and/or **« Télécharger HTML complet »** (works with no Safari developer settings) onto your Favorites bar.

---

## Finder Quick Action

Generate and install `Convertir HTML en PDF.workflow` into `~/Library/Services/`:

```bash
./QuickAction/install_quick_action.sh --install
```

Right-click any `.html` file(s) or folder in Finder → **Quick Actions → Convertir HTML en PDF**.

To generate the `.workflow` locally without installing into `~/Library/Services/`:

```bash
./QuickAction/install_quick_action.sh
```

To remove it from `~/Library/Services/`:

```bash
./QuickAction/install_quick_action.sh --uninstall
```

---

## Project Structure

```text
html2pdf/
├── Sources/
│   ├── App.swift                  # App entry point, CLI --convert mode, URL scheme & Finder drop delegate
│   ├── ContentView.swift          # Main SwiftUI interface, queue view, paste-HTML sheet & settings
│   ├── DropZoneView.swift         # Drag-and-drop file/folder target view
│   ├── PDFConverter.swift         # Chromium headless + native WKWebView/PDFKit conversion engines
│   └── SafariCapture.swift        # Active Safari tab capture via Apple Events
├── SafariExtension/
│   ├── manifest.json              # Safari Web Extension (Manifest V3)
│   ├── popup.html / .css / .js    # Toolbar popup UI & actions
│   ├── content.js                 # Full DOM + same-origin CSS serializer, print helper & app handoff
│   ├── background.js              # Manifest V3 service worker
│   ├── icons/                     # 48, 96, 128, 256 px extension PNG icons
│   └── convert_to_xcode.sh        # Converts to Xcode project & optionally builds HTML2PDF Safari.app
├── QuickAction/
│   └── install_quick_action.sh    # Generates & installs the macOS Finder Quick Action workflow
├── Info.plist                     # Bundle metadata, document types & html2pdf:// URL scheme
├── build.sh                       # Zero-Xcode Swift build script & AppIcon.icns generator
├── SafariBookmarklet.html         # Self-contained Safari bookmarklets installer page
├── LICENSE                        # MIT License
└── README.md
```

---

## License

Released under the [MIT License](LICENSE).
