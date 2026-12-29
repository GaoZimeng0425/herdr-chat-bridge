#!/bin/zsh
# 一键构建 + 真实签名 + 部署：swift build Release → 组 .app → 稳定身份重签 →
# 优雅退出旧实例 → 换 /Applications 副本 → 拉起。
# 05 票起单进程纯 Swift：bun compile / bridge-bin 嵌入与单独签名全部下线。
# Mac app 是 HerdrBridgeKit 包里的 HerdrChatBridge target，与 swift test 共用同一份 .build
# （空 worktree 首次构建要全量编译 grpc-swift-2 等依赖，约 15 分钟）。
# 签名和装机走 .kit/（各 Mac 项目共用，统一的苹果开发证书）：重装后系统授权不丢；没有有效证书就停。
# 临时改用 ad-hoc：KIT_SIGN_IDENTITY=- zsh mac/build.sh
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
KIT="$REPO/HerdrBridgeKit"
STAGE="$REPO/mac/build/$APP_NAME.app"

sh "$REPO/.kit/sign.sh" check "$APP_NAME"

echo "① swift build Release…"
# @executable_path 搜索路径：让嵌入包内的 Swift 兼容库在 /Applications 里也加载得到（assemble-app.sh 会校验）
swift build --package-path "$KIT" -c release --product "$APP_NAME" \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks
BIN="$(swift build --package-path "$KIT" -c release --show-bin-path)/$APP_NAME"
[ -x "$BIN" ] || { echo "❌ 未找到产物 $BIN" >&2; exit 1; }

echo "② 组 .app 并签名…"
zsh "$REPO/mac/scripts/assemble-app.sh" "$BIN" "$REPO/mac/HerdrChatBridge/Info.plist" "$STAGE"
# Mods（mods-live-channel 04）打进 app 的 Resources：启动时安装器从这里把它们装进 Claude Code。只带 git 管着的
# 文件——Claude Code 加载时会往 Mods 目录里写类型声明，那些不带。必须在签名之前放进去
rsync -a --files-from=<(git -C "$REPO" ls-files mods/herdr-chat-bridge) "$REPO/" "$STAGE/Contents/Resources/"
[ -f "$STAGE/Contents/Resources/mods/herdr-chat-bridge/.claude-plugin/plugin.json" ] \
  || { echo "❌ Mods 没打进 app（$STAGE/Contents/Resources/mods 下找不到 plugin.json）" >&2; exit 1; }
# 探头源码（agent-adapters 05 omp、10 opencode）同样打进 Resources/probes/<agent>/：启动时安装器从这里把它们装进
# 各 agent 的扩展发现目录。只带 git 管着的文件，同样在签名之前放进去
rsync -a --files-from=<(git -C "$REPO" ls-files probes) "$REPO/" "$STAGE/Contents/Resources/"
for probe in omp/index.js opencode/tui.js opencode/index.js; do
  [ -f "$STAGE/Contents/Resources/probes/$probe" ] \
    || { echo "❌ 探头没打进 app（$STAGE/Contents/Resources/probes 下找不到 $probe）" >&2; exit 1; }
done
dsymutil "$STAGE/Contents/MacOS/$APP_NAME" -o "$STAGE.dSYM" || echo "⚠️ 调试符号（dSYM）没生成，不影响运行"
sh "$REPO/.kit/sign.sh" sign "$STAGE"

zsh "$LEASE_SH" acquire "$BRANCH"
echo "③ 换进 /Applications 并拉起…"
sh "$REPO/.kit/install-app.sh" "$STAGE"
echo "✅ 完成，$APP_NAME 已从 /Applications 运行。"
echo "🔒 部署租约归 $BRANCH；真机验收完执行：zsh mac/build.sh --release"
