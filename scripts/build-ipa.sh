#!/usr/bin/env bash
# 在 Mac 上编译并打出未签名的 ipa（用 Sideloadly / AltStore / Xcode 自己签名）。
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "需要 XcodeGen：brew install xcodegen" >&2
  exit 1
fi

xcodegen generate

xcodebuild \
  -project CCDesk.xcodeproj \
  -scheme CCDesk \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build

APP="build/Build/Products/Release-iphoneos/CCDesk.app"
rm -rf out && mkdir -p out/Payload
cp -R "$APP" out/Payload/
( cd out && zip -qry CCDesk-unsigned.ipa Payload )
echo "已生成 out/CCDesk-unsigned.ipa"
