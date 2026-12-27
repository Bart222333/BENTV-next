#!/bin/zsh
# BENTV-next 构建：xcodegen 生成工程 + xcodebuild 编译
# 产物：build/Build/Products/Release/BENTV.app
set -e
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null 2>&1 || export PATH="/opt/homebrew/bin:$PATH"

xcodegen generate

# 首选 Peter 固定自签名证书；钥匙串身份异常时退回 ad-hoc，
# 由 Scripts/install.sh 的 sign-local.sh 统一重签兜底。
if xcodebuild \
    -project BENTV.xcodeproj \
    -scheme BENTV \
    -configuration Release \
    -derivedDataPath build \
    -quiet \
    CODE_SIGN_IDENTITY="Peter Local Code Signing" \
    CODE_SIGN_STYLE=Manual \
    build; then
    echo "✅ 构建成功（Peter Local Code Signing）"
else
    echo "⚠️ 证书签名失败，退回 ad-hoc（install.sh 会重签）"
    xcodebuild \
        -project BENTV.xcodeproj \
        -scheme BENTV \
        -configuration Release \
        -derivedDataPath build \
        -quiet \
        CODE_SIGN_IDENTITY="-" \
        CODE_SIGN_STYLE=Manual \
        build
    echo "✅ 构建成功（ad-hoc）"
fi

echo "产物：build/Build/Products/Release/BENTV.app"
