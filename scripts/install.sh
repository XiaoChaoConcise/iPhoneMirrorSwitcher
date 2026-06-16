#!/bin/bash
set -e

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="iPhoneMirrorSwitcher"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_BUNDLE="/Applications/$APP_NAME.app"

echo "🔨 Building $APP_NAME..."
cd "$PROJECT_DIR"
swift build -c release

echo "📦 Packaging .app bundle..."
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/"
echo "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

# Copy app icon if it exists
if [ -d "$PROJECT_DIR/Resources/Assets.xcassets/AppIcon.appiconset" ]; then
    cp -r "$PROJECT_DIR/Resources/Assets.xcassets" "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
fi

# Ad-hoc sign (required on Apple Silicon / modern macOS)
codesign --force --deep --sign - "$APP_BUNDLE" 2>/dev/null || true
# Remove quarantine if present
xattr -dr com.apple.quarantine "$APP_BUNDLE" 2>/dev/null || true
# Refresh Finder
touch "$APP_BUNDLE"

echo "✅ Installed to $APP_BUNDLE"
echo ""
echo "⚠️  First launch: go to System Settings → Privacy & Security → Accessibility"
echo "   and enable $APP_NAME if you haven't already."
echo "   The app lives in the menu bar (📱), not the Dock."
