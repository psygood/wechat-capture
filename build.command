#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$PROJECT_DIR/WeChatCapture.app"
SIGNING_IDENTITY="WeChatCapture Local Code Signing"
mkdir -p "$APP_DIR/Contents/MacOS" "$PROJECT_DIR/.build/module-cache"
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "需要 Apple Command Line Tools。请在终端运行 xcode-select --install 后重试。"
    exit 1
fi
ARCH="$(uname -m)"
xcrun swiftc -swift-version 5 -O -target "$ARCH-apple-macosx14.0" \
    -module-cache-path "$PROJECT_DIR/.build/module-cache" \
    -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit -framework Vision \
    "$PROJECT_DIR/Sources/Core.swift" \
    "$PROJECT_DIR/Sources/ScreenServices.swift" \
    "$PROJECT_DIR/Sources/VisualMessages.swift" \
    "$PROJECT_DIR/Sources/SessionWriter.swift" \
    "$PROJECT_DIR/Sources/CaptureRunner.swift" \
    "$PROJECT_DIR/Sources/RegionSelector.swift" \
    "$PROJECT_DIR/Sources/main.swift" \
    -o "$PROJECT_DIR/.build/WeChatCapture"
cp "$PROJECT_DIR/.build/WeChatCapture" "$APP_DIR/Contents/MacOS/WeChatCapture"
cp "$PROJECT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
if ! security find-identity -v -p codesigning | grep -Fq "\"$SIGNING_IDENTITY\""; then
    echo "未找到稳定签名身份：$SIGNING_IDENTITY"
    echo "请先运行：$PROJECT_DIR/setup-signing.command"
    echo "为避免再次丢失系统权限，本次构建已停止，不会回退到临时签名。"
    exit 1
fi
codesign --force --sign "$SIGNING_IDENTITY" --identifier com.psygood.WeChatCapture "$APP_DIR"
echo "已生成：$APP_DIR"
