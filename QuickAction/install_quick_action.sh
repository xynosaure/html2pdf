#!/usr/bin/env bash
set -euo pipefail

# Génère l'action rapide Finder « Convertir HTML en PDF.workflow » dans QuickAction/.
# Par défaut, n'écrit RIEN en dehors du dossier du projet.
# Options :
#   --install    Copie également l'action rapide dans ~/Library/Services/
#   --uninstall  Supprime l'action rapide de ~/Library/Services/
#   --help       Affiche l'aide

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LOCAL_APP_BIN="$PROJECT_ROOT/HTML2PDF.app/Contents/MacOS/HTML2PDF"
WORKFLOW_NAME="Convertir HTML en PDF.workflow"
LOCAL_WORKFLOW="$SCRIPT_DIR/$WORKFLOW_NAME"
SERVICES_DIR="$HOME/Library/Services"
INSTALLED_WORKFLOW="$SERVICES_DIR/$WORKFLOW_NAME"

DO_INSTALL=0
DO_UNINSTALL=0

for arg in "$@"; do
  case "$arg" in
    --install)
      DO_INSTALL=1
      ;;
    --uninstall)
      DO_UNINSTALL=1
      ;;
    -h|--help)
      cat <<HELP
Usage : bash "$0" [--install | --uninstall]

Sans option :
  Génère « $WORKFLOW_NAME » dans :
  $SCRIPT_DIR

Avec --install :
  Génère le workflow et l'installe dans ~/Library/Services/ pour l'activer
  dans Finder (clic droit sur un ou plusieurs fichiers .html → Actions rapides).

Avec --uninstall :
  Supprime « $WORKFLOW_NAME » de ~/Library/Services/.
HELP
      exit 0
      ;;
    *)
      echo "Option inconnue : $arg (utilisez --help)" >&2
      exit 1
      ;;
  esac
done

if [[ "$DO_UNINSTALL" -eq 1 ]]; then
  if [[ -d "$INSTALLED_WORKFLOW" ]]; then
    rm -rf "$INSTALLED_WORKFLOW"
    echo "✅ Action rapide supprimée de $SERVICES_DIR"
  else
    echo "ℹ️  Aucune action rapide installée à $INSTALLED_WORKFLOW"
  fi
  exit 0
fi

xml_escape() {
  local s="$1"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  s="${s//\"/&quot;}"
  printf '%s' "$s"
}

ESCAPED_LOCAL_APP_BIN="$(xml_escape "$LOCAL_APP_BIN")"

rm -rf "$LOCAL_WORKFLOW"
mkdir -p "$LOCAL_WORKFLOW/Contents"

cat > "$LOCAL_WORKFLOW/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSServices</key>
	<array>
		<dict>
			<key>NSBackgroundColorName</key>
			<string>background</string>
			<key>NSIconName</key>
			<string>NSActionTemplate</string>
			<key>NSMenuItem</key>
			<dict>
				<key>default</key>
				<string>Convertir HTML en PDF</string>
			</dict>
			<key>NSMessage</key>
			<string>runWorkflowAsService</string>
			<key>NSRequiredContext</key>
			<dict>
				<key>NSApplicationIdentifier</key>
				<string>com.apple.finder</string>
			</dict>
			<key>NSSendFileTypes</key>
			<array>
				<string>public.html</string>
				<string>public.folder</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
PLIST

cat > "$LOCAL_WORKFLOW/Contents/document.wflow" <<WFLOW
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AMApplicationBuild</key>
	<string>523</string>
	<key>AMApplicationVersion</key>
	<string>2.10</string>
	<key>AMDocumentVersion</key>
	<string>2</string>
	<key>actions</key>
	<array>
		<dict>
			<key>action</key>
			<dict>
				<key>AMAccepts</key>
				<dict>
					<key>Container</key>
					<string>List</string>
					<key>Optional</key>
					<true/>
					<key>Types</key>
					<array>
						<string>com.apple.cocoa.path</string>
					</array>
				</dict>
				<key>AMActionVersion</key>
				<string>2.0.3</string>
				<key>AMApplication</key>
				<array>
					<string>Automator</string>
				</array>
				<key>AMParameterProperties</key>
				<dict>
					<key>COMMAND_STRING</key>
					<dict/>
					<key>CheckedForUserDefaultShell</key>
					<dict/>
					<key>inputMethod</key>
					<dict/>
					<key>shell</key>
					<dict/>
					<key>source</key>
					<dict/>
				</dict>
				<key>AMProvides</key>
				<dict>
					<key>Container</key>
					<string>List</string>
					<key>Types</key>
					<array>
						<string>com.apple.cocoa.path</string>
					</array>
				</dict>
				<key>ActionBundlePath</key>
				<string>/System/Library/Automator/Run Shell Script.action</string>
				<key>ActionName</key>
				<string>Run Shell Script</string>
				<key>ActionParameters</key>
				<dict>
					<key>COMMAND_STRING</key>
					<string>APP_BIN=""
for candidate in \
  "/Applications/HTML2PDF.app/Contents/MacOS/HTML2PDF" \
  "\$HOME/Applications/HTML2PDF.app/Contents/MacOS/HTML2PDF" \
  "${ESCAPED_LOCAL_APP_BIN}"; do
  if [[ -x "\$candidate" ]]; then
    APP_BIN="\$candidate"
    break
  fi
done

if [[ -z "\$APP_BIN" ]]; then
  FOUND_APP="\$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == 'com.local.html2pdf'" | /usr/bin/head -n 1)"
  if [[ -n "\$FOUND_APP" &amp;&amp; -x "\$FOUND_APP/Contents/MacOS/HTML2PDF" ]]; then
    APP_BIN="\$FOUND_APP/Contents/MacOS/HTML2PDF"
  fi
fi

if [[ -z "\$APP_BIN" ]]; then
  /usr/bin/osascript -e 'display alert "HTML2PDF.app introuvable" message "Placez HTML2PDF.app dans /Applications ou compilez-la avec ./build.sh, puis réessayez." as critical'
  exit 1
fi

"\$APP_BIN" --convert "\$@"</string>
					<key>CheckedForUserDefaultShell</key>
					<true/>
					<key>inputMethod</key>
					<integer>1</integer>
					<key>shell</key>
					<string>/bin/zsh</string>
					<key>source</key>
					<string></string>
				</dict>
				<key>BundleIdentifier</key>
				<string>com.apple.RunShellScript</string>
				<key>CFBundleVersion</key>
				<string>2.0.3</string>
				<key>CanShowSelectedItemsWhenRun</key>
				<false/>
				<key>CanShowWhenRun</key>
				<true/>
				<key>Category</key>
				<array>
					<string>AMCategoryUtilities</string>
				</array>
				<key>Class Name</key>
				<string>RunShellScriptAction</string>
				<key>InputUUID</key>
				<string>7F4F6C6D-9B2D-4C24-8F3E-3A5D8F6B2A11</string>
				<key>Keywords</key>
				<array>
					<string>Shell</string>
					<string>Script</string>
					<string>Command</string>
					<string>Run</string>
					<string>Unix</string>
				</array>
				<key>OutputUUID</key>
				<string>B1C9E2A4-5F71-4A18-9D32-6C8E4B7A9F22</string>
				<key>UUID</key>
				<string>D8A2F4B6-3E19-4B7C-A5D1-2F9E8C4B6A33</string>
				<key>UnlocalizedApplications</key>
				<array>
					<string>Automator</string>
				</array>
			</dict>
			<key>isViewVisible</key>
			<integer>1</integer>
		</dict>
	</array>
	<key>connectors</key>
	<dict/>
	<key>workflowMetaData</key>
	<dict>
		<key>applicationBundleID</key>
		<string>com.apple.finder</string>
		<key>applicationBundleIDsByPath</key>
		<dict>
			<key>/System/Library/CoreServices/Finder.app</key>
			<string>com.apple.finder</string>
		</dict>
		<key>applicationPath</key>
		<string>/System/Library/CoreServices/Finder.app</string>
		<key>applicationPaths</key>
		<array>
			<string>/System/Library/CoreServices/Finder.app</string>
		</array>
		<key>inputTypeIdentifier</key>
		<string>com.apple.Automator.fileSystemObject</string>
		<key>outputTypeIdentifier</key>
		<string>com.apple.Automator.nothing</string>
		<key>presentationMode</key>
		<integer>15</integer>
		<key>processesInput</key>
		<integer>0</integer>
		<key>serviceApplicationBundleID</key>
		<string>com.apple.finder</string>
		<key>serviceApplicationPath</key>
		<string>/System/Library/CoreServices/Finder.app</string>
		<key>serviceInputTypeIdentifier</key>
		<string>com.apple.Automator.fileSystemObject</string>
		<key>serviceOutputTypeIdentifier</key>
		<string>com.apple.Automator.nothing</string>
		<key>serviceProcessesInput</key>
		<integer>0</integer>
		<key>systemImageName</key>
		<string>NSActionTemplate</string>
		<key>useAutomaticInputType</key>
		<integer>0</integer>
		<key>workflowTypeIdentifier</key>
		<string>com.apple.Automator.servicesMenu</string>
	</dict>
</dict>
</plist>
WFLOW

echo "✅ Action rapide générée : $LOCAL_WORKFLOW"

if [[ "$DO_INSTALL" -eq 1 ]]; then
  mkdir -p "$SERVICES_DIR"
  rm -rf "$INSTALLED_WORKFLOW"
  cp -R "$LOCAL_WORKFLOW" "$INSTALLED_WORKFLOW"
  echo "✅ Installée dans : $INSTALLED_WORKFLOW"
  echo "   Utilisez-la via clic droit sur un fichier .html dans le Finder → Actions rapides → Convertir HTML en PDF."
else
  echo "ℹ️  Pour l'installer dans le menu clic droit du Finder, exécutez :"
  echo "   bash \"$0\" --install"
  echo "   (ou double-cliquez sur « $WORKFLOW_NAME » dans le Finder)."
fi
