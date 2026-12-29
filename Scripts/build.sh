#!/bin/zsh
# BENTV-next 构建与打包：xcodegen 生成工程 + xcodebuild 编译 + 固定证书签名 + 归档打包
# 产物：dist/BENTV-next.app 及 dist/BENTV-next-arm64.app.zip
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null 2>&1 || export PATH="/opt/homebrew/bin:$PATH"

xcodegen generate

xcodebuild \
    -project BENTV.xcodeproj \
    -scheme BENTV \
    -configuration Release \
    -derivedDataPath build \
    -quiet \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGN_STYLE=Manual \
    build

BUILT_APP="build/Build/Products/Release/BENTV-next.app"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "❌ 未找到构建产物：$BUILT_APP" >&2
    exit 1
fi

mkdir -p dist
rm -rf dist/BENTV-next.app dist/BENTV-next-arm64.app.zip dist/BENTV-next-Universal.app.zip
ditto "$BUILT_APP" dist/BENTV-next.app

# 强制使用固定本地证书签名，失败即报错退出，严禁静默退回 ad-hoc
"$HOME/.config/codesigning/sign-local.sh" dist/BENTV-next.app
SIGN_INFO="$(codesign -dvv dist/BENTV-next.app 2>&1)"
if ! grep -q "Authority=Peter Local Code Signing" <<<"$SIGN_INFO"; then
    echo "❌ 签名校验未命中 Peter Local Code Signing" >&2
    exit 1
fi

ditto -c -k --sequesterRsrc --keepParent dist/BENTV-next.app dist/BENTV-next-arm64.app.zip
echo "✅ 构建与签名打包完成：dist/BENTV-next.app + dist/BENTV-next-arm64.app.zip"
