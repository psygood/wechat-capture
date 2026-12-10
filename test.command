#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$PROJECT_DIR/.build/module-cache" "$PROJECT_DIR/.build/test-artifacts"
ARCH="$(uname -m)"
xcrun swiftc -swift-version 5 -target "$ARCH-apple-macosx14.0" \
    -module-cache-path "$PROJECT_DIR/.build/module-cache" \
    -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit -framework Vision \
    "$PROJECT_DIR/Sources/Core.swift" \
    "$PROJECT_DIR/Sources/ScreenServices.swift" \
    "$PROJECT_DIR/Sources/VisualMessages.swift" \
    "$PROJECT_DIR/Sources/SessionWriter.swift" \
    "$PROJECT_DIR/Tests/main.swift" -o "$PROJECT_DIR/.build/CaptureTests"
"$PROJECT_DIR/.build/CaptureTests" "$PROJECT_DIR/.build/test-artifacts" "$@"
