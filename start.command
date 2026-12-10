#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ ! -x "$PROJECT_DIR/WeChatCapture.app/Contents/MacOS/WeChatCapture" ]]; then
    /bin/bash "$PROJECT_DIR/build.command"
fi
open "$PROJECT_DIR/WeChatCapture.app"
