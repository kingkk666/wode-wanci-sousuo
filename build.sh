#!/bin/bash
# 我的万磁搜索 — macOS 通用版打包脚本
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="我的万磁搜索"
DMG_NAME="我的万磁搜索"
BUNDLE_ID="com.wanci.search"
VERSION="1.1.0"
SDK="$(xcrun --show-sdk-path)"
BUILD="build"
DIST="dist"
APP="$DIST/$APP_NAME.app"

echo "==> 清理"
rm -rf "$BUILD" "$DIST"
mkdir -p "$BUILD" "$DIST"

echo "==> 编译 Intel (x86_64)"
swiftc -O -target x86_64-apple-macos11 -sdk "$SDK" src/*.swift -o "$BUILD/$APP_NAME-x86_64"

echo "==> 编译 Apple Silicon (arm64)"
swiftc -O -target arm64-apple-macos11 -sdk "$SDK" src/*.swift -o "$BUILD/$APP_NAME-arm64"

echo "==> 合并为 universal2"
lipo -create -output "$BUILD/$APP_NAME-universal" \
     "$BUILD/$APP_NAME-x86_64" "$BUILD/$APP_NAME-arm64"
lipo -info "$BUILD/$APP_NAME-universal"

echo "==> 组装 .app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$APP_NAME-universal" "$APP/Contents/MacOS/$APP_NAME"
chmod +x "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>          <string>zh_CN</string>
    <key>CFBundleExecutable</key>                 <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>                 <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>      <string>6.0</string>
    <key>CFBundleName</key>                       <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>                <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>                <string>APPL</string>
    <key>CFBundleShortVersionString</key>         <string>$VERSION</string>
    <key>CFBundleVersion</key>                    <string>$VERSION</string>
    <key>CFBundleIconFile</key>                   <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>             <string>11.0</string>
    <key>LSApplicationCategoryType</key>          <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>            <true/>
    <key>NSHumanReadableCopyright</key>           <string>我的万磁搜索 $VERSION</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key><true/>
        <key>NSAllowsArbitraryLoadsInWebContent</key><true/>
    </dict>
</dict>
</plist>
PLIST

# 图标（存在则打入）
if [ -f "icon/AppIcon.icns" ]; then
    cp "icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    echo "==> 已打入图标"
else
    echo "==> 未找到 icon/AppIcon.icns，使用默认图标"
fi

echo "==> 资源与权限"
printf '%s\n' '中文界面已内嵌，无需额外本地化文件' > /dev/null

# 临时签名（未公证，ad-hoc）
echo "==> Ad-hoc 签名"
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "（签名跳过）"

echo "==> 生成 DMG"
STAGE="$BUILD/dmgstage"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/应用程序"
hdiutil create -volname "$DMG_NAME" -srcfolder "$STAGE" -ov -format UDZO \
        "$DIST/wode-wanci-sousuo-${VERSION}.dmg" >/dev/null

echo
echo "==============================="
echo " 打包完成"
echo " App : $(pwd)/$APP"
echo " DMG : $(pwd)/$DIST/wode-wanci-sousuo-${VERSION}.dmg"
echo "==============================="
du -sh "$APP" "$DIST/wode-wanci-sousuo-${VERSION}.dmg"
