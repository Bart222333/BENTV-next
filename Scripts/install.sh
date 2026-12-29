#!/bin/zsh
# 构建 + 安装到 /Applications/BENTV-next.app（与旧版 BENTV.app 独立 Bundle ID 隔离，绝不误杀旧版）
set -euo pipefail
cd "$(dirname "$0")/.."

./Scripts/build.sh

APP="/Applications/BENTV-next.app"
pkill -f "/Applications/BENTV-next.app/" 2>/dev/null || true
sleep 0.5

rm -rf "$APP"
ditto dist/BENTV-next.app "$APP"

codesign -dvv "$APP" 2>&1 | grep -E "Authority|Identifier"
echo "✅ 已安装：$APP"
