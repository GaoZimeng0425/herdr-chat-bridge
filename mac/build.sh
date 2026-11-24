#!/bin/zsh
# 一键构建 + 真实签名 + 部署：xcodegen → xcodebuild(Release,关签名) →
# 稳定身份重签 → 优雅退出旧实例 → 换 /Applications 副本 → 拉起。
# 05 票起单进程纯 Swift：bun compile / bridge-bin 嵌入与单独签名全部下线，
# 构建链只剩 xcodebuild 一条（首次解析 grpc-swift-2 依赖约 15 分钟）。
# 部署链照搬 pulse scripts/build.sh（更早源自 NemoNotch）：ad-hoc 每次重建换
# cdhash、授权全丢；稳定自签让 TCC/Keychain 授权跨构建存活。
# 证书不存在时拒绝静默回退 ad-hoc —— 先跑 scripts/make-signing-cert.sh；
# 临时显式回退：HERDR_SIGNING_IDENTITY=- zsh mac/build.sh
# 部署租约（并行 tab 轮流部署 + 真机验收）：被别的分支持有时拒绝部署；验收完由持有者释放。
# 用法: zsh mac/build.sh            构建并部署当前分支（取得/续租部署租约）
#       zsh mac/build.sh --release  真机验收完，释放当前分支持有的部署租约
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
LEASE_SH="$REPO/mac/scripts/deploy-lease.sh"
BRANCH="$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
case "${1:-}" in
  "") ;;
  --release) exec zsh "$LEASE_SH" release "$BRANCH" ;;
  *) echo "用法: zsh mac/build.sh [--release]" >&2; exit 2 ;;
esac
if [ "$BRANCH" = "HEAD" ]; then
  echo "✋ 游离 HEAD 认不出持有者，部署租约无法互斥——先切到分支再部署。" >&2
  exit 1
fi
zsh "$LEASE_SH" check "$BRANCH"  # 先查再编译：租约被占就别白跑十几分钟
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

echo "① xcodegen…"
(cd "$REPO/mac" && xcodegen generate)

echo "② xcodebuild Release（侧关签名，产物统一由下方重签）…"
(cd "$REPO/mac" && xcodebuild build \
  -project HerdrChatBridge.xcodeproj -scheme HerdrChatBridge \
  -configuration Release -derivedDataPath "$BUILD_DIR" -quiet \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO)

APP_BUNDLE="$BUILD_DIR/Build/Products/Release/$APP_NAME.app"
[ -d "$APP_BUNDLE" ] || { echo "❌ 未找到产物 $APP_BUNDLE" >&2; exit 1; }

if [ "$SIGNING_IDENTITY" != "-" ]; then
  echo "③ 重签（$SIGNING_IDENTITY）…"
  codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
fi

zsh "$LEASE_SH" acquire "$BRANCH"
echo "④ 优雅退出正在运行的 $APP_NAME…"
osascript -e "tell application id \"$BUNDLE_ID\" to quit" 2>/dev/null || true
sleep 1
pkill -x "$APP_NAME" 2>/dev/null || true

echo "⑤ 安装到 $INSTALL_PATH…"
rm -rf "$INSTALL_PATH"
cp -R "$APP_BUNDLE" "$INSTALL_PATH"

echo "⑥ 拉起 $APP_NAME…"
open "$INSTALL_PATH"
echo "✅ 完成，$APP_NAME 已从 /Applications 运行（签名: ${SIGNING_IDENTITY}）。"
echo "🔒 部署租约归 $BRANCH；真机验收完执行：zsh mac/build.sh --release"
