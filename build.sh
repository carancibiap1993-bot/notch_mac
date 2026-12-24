#!/bin/bash
# build.sh — compila Notch.app, la instala en Aplicaciones y la abre.
set -e
cd "$(dirname "$0")"

APP="Notch.app"
echo "→ Cerrando la versión anterior (si está abierta)..."
pkill -x Notch 2>/dev/null || true

echo "→ Compilando..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -target arm64-apple-macos13 \
  Notch.swift -o "$APP/Contents/MacOS/Notch"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Notch</string>
  <key>CFBundleDisplayName</key><string>Notch</string>
  <key>CFBundleIdentifier</key><string>com.solidpixel.notch</string>
  <key>CFBundleExecutable</key><string>Notch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Notch muestra y controla la música que estás escuchando.</string>
</dict>
</plist>
PLIST

# Firma con una identidad fija: así macOS reconoce que es la misma app en cada
# compilación y no se pierde el permiso de Accesibilidad.
codesign --force --sign - --identifier com.solidpixel.notch \
  -r='designated => identifier "com.solidpixel.notch"' "$APP"

echo "→ Instalando en Aplicaciones..."
rm -rf "/Applications/$APP"
cp -R "$APP" /Applications/
open "/Applications/$APP"
echo "✓ Listo. Notch está corriendo (no aparece en el Dock)."
echo "  Clic derecho sobre el notch para ver el menú."
