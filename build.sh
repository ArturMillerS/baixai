#!/bin/zsh
# Compila o Baixaí numa pasta temporária e instala em /Applications.
# (Compilar dentro do projeto deixava uma segunda cópia que aparecia no Spotlight.)
set -e
cd "${0:A:h}"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
TMP=$(mktemp -d)
APP="$TMP/Baixaí.app"
trap '$LSR -u "$APP" 2>/dev/null; rm -rf "$TMP"' EXIT
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 main.swift -o "$APP/Contents/MacOS/Baixai"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep -s - "$APP" 2>/dev/null
rm -rf "/Applications/Baixaí.app"
ditto "$APP" "/Applications/Baixaí.app"
$LSR -f "/Applications/Baixaí.app"
echo "Instalado em /Applications/Baixaí.app"
