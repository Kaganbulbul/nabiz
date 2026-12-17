#!/bin/bash
# Derler ve build/Nabız.app paketini oluşturur.
set -e
cd "$(dirname "$0")"
swift build -c release
APP="build/Nabız.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp .build/release/Nabiz "$APP/Contents/MacOS/Nabiz"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Nabız</string>
<key>CFBundleIdentifier</key><string>com.kann.nabiz</string>
<key>CFBundleExecutable</key><string>Nabiz</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
codesign --force -s - "$APP"
echo "Hazır: $APP"
# Kalıcı kopya: açılışta başlatma ~/Applications/Nabız.app'i kullanır.
rm -rf "$HOME/Applications/Nabız.app" && cp -R "$APP" "$HOME/Applications/"
echo "Kuruldu: ~/Applications/Nabız.app"
