#!/bin/zsh
# 部署租约：/Applications 里只有一份 HerdrChatBridge，并行 tab 各自的分支轮流部署 + 真机验收。
# build.sh 部署前 acquire（被别的分支持有则拒绝），验收完由持有者 release。
#   zsh mac/scripts/deploy-lease.sh check|acquire|release <分支>   status
# 租约文件：$HERDR_DEPLOY_LEASE（默认 ~/.config/herdr-chat-bridge/deploy.lease），内容一行「分支 时间」。
# 持有者已失联、确认没人在验收时：HERDR_DEPLOY_FORCE=1 越过检查（acquire 会改记到自己名下）。
set -u
LEASE="${HERDR_DEPLOY_LEASE:-$HOME/.config/herdr-chat-bridge/deploy.lease}"
cmd="${1:-}"
branch="${2:-}"

holder() { [ -f "$LEASE" ] && cut -d' ' -f1 "$LEASE" || true; }

free_for() {  # 无租约、自己持有、或强制 → 0
  local h; h="$(holder)"
  [ -z "$h" ] || [ "$h" = "$1" ] || [ "${HERDR_DEPLOY_FORCE:-}" = "1" ]
}

refuse() {
  echo "✋ 部署租约被 $(cat "$LEASE") 持有（另一个 tab 可能在真机验收）。"
  echo "   等持有者验收完，由它在自己的分支执行：zsh mac/build.sh --release"
  echo "   确认对方已结束仍未释放：HERDR_DEPLOY_FORCE=1 zsh mac/build.sh"
  exit 1
}

case "$cmd" in
  status)
    [ -f "$LEASE" ] && cat "$LEASE" || echo "（空闲）"
    ;;
  check)
    free_for "$branch" || refuse
    ;;
  acquire)
    free_for "$branch" || refuse
    mkdir -p "$(dirname "$LEASE")"
    echo "$branch $(date '+%Y-%m-%dT%H:%M:%S')" > "$LEASE"
    ;;
  release)
    h="$(holder)"
    if [ -z "$h" ]; then
      echo "部署租约本来就空闲。"
    elif [ "$h" = "$branch" ] || [ "${HERDR_DEPLOY_FORCE:-}" = "1" ]; then
      rm -f "$LEASE"
      echo "已释放部署租约（$h）。"
    else
      echo "✋ 租约由 $h 持有，$branch 不能释放（确认对方已结束：HERDR_DEPLOY_FORCE=1）。"
      exit 1
    fi
    ;;
  *)
    echo "用法: deploy-lease.sh check|acquire|release <分支> | status" >&2
    exit 2
    ;;
esac
