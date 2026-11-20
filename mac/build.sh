#!/bin/zsh
# 一键构建 + 真实签名 + 部署：bun compile → 塞 Resources → xcodegen →
# xcodebuild(Release,关签名) → 稳定身份重签(--deep 盖住内嵌 bridge-bin) →
# 优雅退出旧实例 → 换 /Applications 副本 → 拉起。
# 部署链照搬 pulse scripts/build.sh（更早源自 NemoNotch）：ad-hoc 每次重建换
# cdhash、授权全丢；稳定自签让 TCC/Keychain 授权跨构建存活。
# 证书不存在时拒绝静默回退 ad-hoc —— 先跑 scripts/make-signing-cert.sh；
# 临时显式回退：HERDR_SIGNING_IDENTITY=- zsh mac/build.sh
# 用法: zsh mac/build.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="HerdrChatBridge"
BUILD_DIR="$REPO/mac/build/DerivedData"
INSTALL_PATH="/Applications/$APP_NAME.app"
BUNDLE_ID="dev.local.herdr-chat-bridge"

SIGNING_IDENTITY="${HERDR_SIGNING_IDENTITY:-HerdrChatBridge Local Code Signing}"
if [ "$SIGNING_IDENTITY" != "-" ]; then
  probe=$(mktemp) && printf 'probe' > "$probe"
  if ! codesign -f -s "$SIGNING_IDENTITY" "$probe" >/dev/null 2>&1; then
    echo "✋ 签名身份 '$SIGNING_IDENTITY' 解析不到 — 拒绝静默回退 ad-hoc。"
    echo "   首次: sh $REPO/mac/scripts/make-signing-cert.sh"
    echo "   临时回退: HERDR_SIGNING_IDENTITY=- zsh mac/build.sh"
    rm -f "$probe"
    exit 1
  fi
  rm -f "$probe"
  echo "==> 签名身份: $SIGNING_IDENTITY"
fi

echo "① 编译 bridge 单文件二进制…"
(cd "$REPO/bridge" && bun build --compile src/main.ts --outfile "$REPO/mac/Resources/bridge-bin")

echo "② xcodegen…"
(cd "$REPO/mac" && xcodegen generate)

echo "③ xcodebuild Release（侧关签名，产物统一由下方重签）…"
(cd "$REPO/mac" && xcodebuild build \
  -project HerdrChatBridge.xcodeproj -scheme HerdrChatBridge \
  -configuration Release -derivedDataPath "$BUILD_DIR" -quiet \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO)

APP_BUNDLE="$BUILD_DIR/Build/Products/Release/$APP_NAME.app"
[ -d "$APP_BUNDLE" ] || { echo "❌ 未找到产物 $APP_BUNDLE" >&2; exit 1; }

if [ "$SIGNING_IDENTITY" != "-" ]; then
  echo "④ 重签（$SIGNING_IDENTITY）…"
  # Resources/ 里的裸 Mach-O 不属于 --deep 的遍历范围（它只盖 bundle/嵌套
  # code），bridge-bin 要先单独签，再签 app 本体让 seal 覆盖它。
  codesign --force --sign "$SIGNING_IDENTITY" "$APP_BUNDLE/Contents/Resources/bridge-bin"
  codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
fi

echo "⑤ 优雅退出正在运行的 $APP_NAME…"
osascript -e "tell application id \"$BUNDLE_ID\" to quit" 2>/dev/null || true
sleep 1
pkill -x "$APP_NAME" 2>/dev/null || true

echo "⑥ 安装到 $INSTALL_PATH…"
rm -rf "$INSTALL_PATH"
cp -R "$APP_BUNDLE" "$INSTALL_PATH"

echo "⑦ 拉起 $APP_NAME…"
open "$INSTALL_PATH"
echo "✅ 完成，$APP_NAME 已从 /Applications 运行（签名: ${SIGNING_IDENTITY}）。"
