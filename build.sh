#!/bin/zsh
# Builds "build/Quadrille.app", and "build/Quadrille.mcpb", which connects it to the Claude app.
set -e
cd "${0:A:h}"
swift build -c release
app="build/new/Quadrille.app"  # built aside, so a copy that is running is left alone
rm -rf build/new
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Quadrille "$app/Contents/MacOS/Quadrille"
cp icon/AppIcon.icns "$app/Contents/Resources/"  # made by icon/compile.sh
cp fonts/ArchitectsDaughter-Regular.ttf fonts/OFL.txt "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Quadrille</string>
<key>CFBundleIdentifier</key><string>local.quadrille</string>
<key>CFBundleExecutable</key><string>Quadrille</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.16</string>
<key>CFBundleVersion</key><string>16</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Quadrille Drawing</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Owner</string>
<key>LSItemContentTypes</key><array><string>local.quadrille.drawing</string><string>local.scale-sketch.drawing</string></array>
<key>NSDocumentClass</key><string>SketchDocument</string>
</dict></array>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>local.quadrille.drawing</string>
<key>UTTypeDescription</key><string>Quadrille Drawing</string>
<key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>quadrille</string></array></dict>
</dict></array>
<!-- What the first versions saved. -->
<key>UTImportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>local.scale-sketch.drawing</string>
<key>UTTypeDescription</key><string>Scale Sketch Drawing</string>
<key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>scalesketch</string></array></dict>
</dict></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
if [[ -f icon/Assets.car ]]; then  # the light and dark versions
  cp icon/Assets.car "$app/Contents/Resources/"
  plutil -insert CFBundleIconName -string AppIcon "$app/Contents/Info.plist"
fi
codesign --force --sign - "$app"
rm -rf "build/Quadrille.app"
mv "$app" build/
mkdir build/new/server
cp .build/release/QuadrilleClaude build/new/server/
cp claude/manifest.json build/new/
sips -s format png -Z 256 icon/AppIcon.icns --out build/new/icon.png >/dev/null
rm -f build/Quadrille.mcpb
(cd build/new && zip -qrX ../Quadrille.mcpb manifest.json icon.png server)
rm -r build/new
echo "Built $PWD/build/Quadrille.app"
