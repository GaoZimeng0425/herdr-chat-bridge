#!/bin/zsh
# 一键构建 HerdrChatBridge.app：bun compile → 塞 Resources → xcodegen → xcodebuild
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"

echo "① 编译 bridge 单文件二进制…"
(cd "$REPO/bridge" && bun build --compile src/main.ts --outfile "$REPO/mac/Resources/bridge-bin")

echo "② xcodegen…"
(cd "$REPO/mac" && xcodegen generate)

echo "③ xcodebuild…"
(cd "$REPO/mac" && xcodebuild -project HerdrChatBridge.xcodeproj -scheme HerdrChatBridge \
  -configuration Debug -derivedDataPath build/DerivedData build -quiet)

APP="$REPO/mac/build/DerivedData/Build/Products/Debug/HerdrChatBridge.app"
echo "✅ $APP"
