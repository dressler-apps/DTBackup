#!/bin/bash
# Baut dist/DTBackup-Mac.zip zur Weitergabe (ad-hoc signiert, Skript nur übersetzt). Installiert nichts.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(sed -n 's/.*current = "\([^"]*\)".*/\1/p' Version.swift)"
rm -rf dist; mkdir -p dist
xcodebuild -quiet -project DTBackupManager.xcodeproj -scheme DTBackupManager -configuration Release \
  -derivedDataPath dist/build MARKETING_VERSION="$VERSION" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  OTHER_SWIFT_FLAGS="-file-prefix-map $PWD=." DEBUG_INFORMATION_FORMAT=dwarf STRIP_INSTALLED_PRODUCT=YES \
  DEPLOYMENT_POSTPROCESSING=YES build
APP=dist/DTBackupManager.app
ditto dist/build/Build/Products/Release/DTBackupManager.app "$APP"; rm -rf dist/build
rm -f "$APP/Contents/Resources/"*.applescript
osacompile -x -o "$APP/Contents/Resources/DTBackup.scpt" Resources/DTBackup.applescript
printf 'DTBackup – Fremdlizenzen\n\nDTBackup enthält keine Bestandteile anderer Hersteller.\n' > dist/THIRD-PARTY-LICENSES.txt
cp dist/THIRD-PARTY-LICENSES.txt "$APP/Contents/Resources/"
codesign --force --sign - --entitlements DTBackupManager.entitlements "$APP"
ditto -c -k --keepParent "$APP" dist/DTBackup-Mac.zip
echo "$VERSION" > dist/version.txt
echo "Gebaut: dist/DTBackup-Mac.zip ($VERSION)"
