#!/bin/zsh
# 构建 + 安装到 /Applications/BENTV-next.app + 启动
# 过渡期与旧版 BENTV.app（dylib 版）并存；定稿后改路径替换。
set -e
cd "$(dirname "$0")/.."

./Scripts/build.sh

APP="/Applications/BENTV-next.app"
# 只杀重写版进程（可执行文件同名 BENTV，用路径区分），不影响旧版 BENTV
pkill -f "BENTV-next.app" 2>/dev/null || true

rm -rf "$APP"
ditto build/Build/Products/Release/BENTV.app "$APP"

# 固定自签名重签（工作区硬规则：禁 ad-hoc，DR 绑证书指纹保 TCC 授权）
if ~/.config/codesigning/sign-local.sh "$APP" 2>/dev/null; then
    echo "✅ 已用 Peter Local Code Signing 重签"
else
    echo "⚠️ sign-local.sh 重签失败，沿用构建期签名"
fi

codesign -dv "$APP" 2>&1 | grep -E "Authority|Identifier" || true

open "$APP"
echo "✅ 已安装并启动：$APP"
