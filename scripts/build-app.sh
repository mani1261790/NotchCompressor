#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/select-xcode.sh
source config/release.env
bash scripts/build-ffmpeg.sh
# Use the Xcode resource accessor, which resolves package bundles in Contents/Resources.
# Native SwiftPM on Swift 6.2 searches the app root or the build machine path instead.
xcrun swift build --build-system xcode -c release
bin_dir="$(xcrun swift build --build-system xcode -c release --show-bin-path)"
app_dir="$PWD/dist/NotchCompressor.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources/Licenses"
cp ".build/vendor/install-$(uname -m)/bin/ffmpeg" ".build/vendor/install-$(uname -m)/bin/ffprobe" "$app_dir/Contents/MacOS/"
cp LICENSE NOTICE THIRD_PARTY_NOTICES.md "$app_dir/Contents/Resources/Licenses/"
cp .build/vendor/ffmpeg-9.0.1/COPYING.LGPLv2.1 "$app_dir/Contents/Resources/Licenses/FFmpeg-LGPL-2.1.txt"
cp .build/vendor/ffmpeg-9.0.1/LICENSE.md "$app_dir/Contents/Resources/Licenses/FFmpeg-LICENSE.md"
xcrun swift scripts/make-icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$app_dir/Contents/Resources/AppIcon.icns"
cp "$bin_dir/NotchCompressor" "$app_dir/Contents/MacOS/NotchCompressor"
cp "$bin_dir/NotchImageWorker" "$app_dir/Contents/MacOS/NotchImageWorker"
ditto "$bin_dir/KeyboardShortcuts_KeyboardShortcuts.bundle" "$app_dir/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle"
ditto "$bin_dir/NotchCompressor_NotchCompressorCore.bundle" "$app_dir/Contents/Resources/NotchCompressor_NotchCompressorCore.bundle"
ditto "$bin_dir/ZIPFoundation_ZIPFoundation.bundle" "$app_dir/Contents/Resources/ZIPFoundation_ZIPFoundation.bundle"
install -m 644 .build/checkouts/ZIPFoundation/LICENSE "$app_dir/Contents/Resources/Licenses/ZIPFoundation-LICENSE.txt"
install -m 644 .build/checkouts/KeyboardShortcuts/license "$app_dir/Contents/Resources/Licenses/KeyboardShortcuts-LICENSE.txt"
mkdir -p "$app_dir/Contents/Frameworks"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$app_dir/Contents/Frameworks/Sparkle.framework"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app_dir/Contents/Resources/Licenses/Sparkle-LICENSE.txt"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NotchCompressor</string>
<key>CFBundleIdentifier</key><string>io.github.mani1261790.NotchCompressor</string>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>io.github.mani1261790.NotchCompressor.queue-job</string>
<key>UTTypeDescription</key><string>NotchCompressor queue item</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict></array>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ja</string></array>
<key>CFBundleName</key><string>NotchCompressor</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSRemovableVolumesUsageDescription</key><string>Use the external disk you choose for temporary compression work and recovery.</string>
<key>NSAppleEventsUsageDescription</key><string>Show the current Apple Music track beside the notch when you enable music display.</string>
<key>SUFeedURL</key><string>https://raw.githubusercontent.com/mani1261790/NotchCompressor/main/updates/appcast.xml</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUAllowsAutomaticUpdates</key><false/>
<key>SUSendProfileInfo</key><false/>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SURequireSignedFeed</key><true/>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NOTCH_MARKETING_VERSION" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NOTCH_BUILD_NUMBER" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $(cat config/sparkle-public-key.txt)" "$app_dir/Contents/Info.plist"
mkdir -p "$app_dir/Contents/Resources/ja.lproj" "$app_dir/Contents/Resources/en.lproj"
cat > "$app_dir/Contents/Resources/ja.lproj/InfoPlist.strings" <<'STRINGS'
"NSRemovableVolumesUsageDescription" = "選択した外付けディスクを圧縮と復旧のための一時的な作業に使用します。";
"NSAppleEventsUsageDescription" = "音楽表示を有効にしたとき、Apple Musicで再生中の曲をノッチの横に表示します。";
STRINGS
cat > "$app_dir/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSRemovableVolumesUsageDescription" = "Use the external disk you choose for temporary compression work and recovery.";
"NSAppleEventsUsageDescription" = "Show the current Apple Music track beside the notch when you enable music display.";
STRINGS
bash scripts/sign-app.sh "$app_dir"
printf 'Built %s\n' "$app_dir"
