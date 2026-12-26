#!/usr/bin/env bash
set -euo pipefail

# Convertit la Safari Web Extension (Manifest V3) en projet Xcode macOS natif,
# et peut compiler directement « HTML2PDF Safari.app » (signature ad-hoc).
#
# Usage :
#   bash convert_to_xcode.sh [dossier_projet] [--build]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_LOCATION="$SCRIPT_DIR/XcodeProject"
APP_NAME="HTML2PDF Safari"
BUNDLE_ID="com.local.html2pdf.HTML2PDF-Safari"
DO_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --build)
      DO_BUILD=1
      ;;
    -h|--help)
      echo "Usage : bash \"$0\" [dossier_projet] [--build]"
      exit 0
      ;;
    *)
      PROJECT_LOCATION="$arg"
      ;;
  esac
done

DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
CONVERTER_BIN="/Applications/Xcode.app/Contents/Developer/usr/bin/safari-web-extension-converter"

if [[ ! -d "/Applications/Xcode.app" && ! -x "$CONVERTER_BIN" ]]; then
  cat <<EOF
❌ Xcode complet n'est pas installé.
   Répertoire développeur actuel : ${DEV_DIR:-"(aucun)"}

Les Command Line Tools seuls ne fournissent pas « safari-web-extension-converter ».

Pour compiler l'extension Safari :
  1. Installez Xcode depuis le Mac App Store.
  2. Activez Xcode dans le Terminal :
       sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
       sudo xcodebuild -license accept
       sudo xcodebuild -runFirstLaunch
  3. Relancez ce script :
       bash "$SCRIPT_DIR/convert_to_xcode.sh" --build

💡 Sans Xcode, vous pouvez déjà capturer Safari en un clic dès maintenant :
   • via le bouton « Capturer Safari » dans HTML2PDF.app
   • ou en ouvrant « SafariBookmarklet.html » dans Safari et en glissant le bouton dans votre barre des favoris.
EOF
  exit 1
fi

if ! xcodebuild -checkFirstLaunchStatus </dev/null >/dev/null 2>&1; then
  cat <<EOF
⚠️  Xcode est installé (${DEV_DIR:-"/Applications/Xcode.app"}), mais sa licence / première initialisation n'est pas encore terminée.

Exécutez une seule fois dans le Terminal (ou ouvrez Xcode.app une fois) :
  sudo xcodebuild -license accept
  sudo xcodebuild -runFirstLaunch

Puis relancez :
  bash "$SCRIPT_DIR/convert_to_xcode.sh" --build
EOF
  exit 69
fi

if ! xcrun --find safari-web-extension-converter </dev/null >/dev/null 2>&1; then
  cat <<EOF
❌ « safari-web-extension-converter » est introuvable dans le répertoire développeur actif : ${DEV_DIR:-"(aucun)"}.
Sélectionnez Xcode avec :
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
EOF
  exit 1
fi

mkdir -p "$PROJECT_LOCATION"

STAGING_DIR="$PROJECT_LOCATION/.staging"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"
trap 'rm -rf "$STAGING_DIR"' EXIT

cp "$SCRIPT_DIR/manifest.json" \
   "$SCRIPT_DIR/popup.html" \
   "$SCRIPT_DIR/popup.css" \
   "$SCRIPT_DIR/popup.js" \
   "$SCRIPT_DIR/content.js" \
   "$SCRIPT_DIR/background.js" \
   "$STAGING_DIR/"
cp -R "$SCRIPT_DIR/icons" "$STAGING_DIR/icons"

echo "🔨 Conversion de l'extension Safari vers un projet Xcode..."
echo "   Source      : $SCRIPT_DIR"
echo "   Destination : $PROJECT_LOCATION"

xcrun safari-web-extension-converter "$STAGING_DIR" \
  --macos-only \
  --project-location "$PROJECT_LOCATION" \
  --app-name "$APP_NAME" \
  --bundle-identifier "$BUNDLE_ID" \
  --swift \
  --copy-resources \
  --force \
  --no-open

XCODEPROJ="$PROJECT_LOCATION/$APP_NAME/$APP_NAME.xcodeproj"
echo "✅ Projet Xcode généré : $XCODEPROJ"

if [[ "$DO_BUILD" -eq 1 ]]; then
  DERIVED_DATA="$(mktemp -d)"
  PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
  OUT_APP="$PROJECT_ROOT/$APP_NAME.app"
  echo "⚙️  Compilation de « $APP_NAME.app » (signature ad-hoc)..."
  xcodebuild \
    -project "$XCODEPROJ" \
    -scheme "$APP_NAME" \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGN_IDENTITY="-" \
    DEVELOPMENT_TEAM="" \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGNING_REQUIRED=NO \
    AD_HOC_CODE_SIGNING_ALLOWED=YES \
    build

  BUILT_APP="$DERIVED_DATA/Build/Products/Release/$APP_NAME.app"
  if [[ ! -d "$BUILT_APP" ]]; then
    rm -rf "$DERIVED_DATA"
    echo "❌ Application compilée introuvable à : $BUILT_APP" >&2
    exit 1
  fi

  rm -rf "$OUT_APP"
  cp -R "$BUILT_APP" "$OUT_APP"
  rm -rf "$DERIVED_DATA"
  echo "✅ Application compilée et copiée vers : $OUT_APP"
fi

cat <<EOF

Étapes pour activer l'extension dans Safari :
  1. Lancez « $APP_NAME.app » une fois pour enregistrer l'extension auprès de macOS.
  2. Dans Safari : Réglages → Avancées → cochez « Afficher les fonctionnalités pour les développeurs web ».
  3. Dans la barre de menus Safari : Développement → cochez « Autoriser les extensions non signées » (nécessaire pour une signature ad-hoc locale).
  4. Dans Safari : Réglages → Extensions → cochez « HTML2PDF pour Safari ».
EOF
