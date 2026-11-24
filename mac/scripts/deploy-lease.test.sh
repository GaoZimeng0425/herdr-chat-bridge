#!/bin/zsh
# deploy-lease.sh 的行为测试：zsh mac/scripts/deploy-lease.test.sh（全过退出 0）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
LEASE_SH="$HERE/deploy-lease.sh"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
export HERDR_DEPLOY_LEASE="$TMP/deploy.lease"
unset HERDR_DEPLOY_FORCE
fails=0
expect() {  # expect <期望退出码> <说明> <命令…>
  local want=$1 what=$2; shift 2
  "$@" >/dev/null 2>&1
  local got=$?
  if [ "$got" -ne "$want" ]; then echo "✘ $what（期望 $want，实际 $got）"; fails=$((fails + 1)); else echo "✔ $what"; fi
}

expect 0 "无租约时可检查" zsh "$LEASE_SH" check feature/a
expect 0 "无租约时 a 取得租约" zsh "$LEASE_SH" acquire feature/a
expect 0 "持有者 a 重复部署可续" zsh "$LEASE_SH" acquire feature/a
expect 1 "b 检查被拒（a 持有）" zsh "$LEASE_SH" check feature/b
expect 1 "b 取租约被拒" zsh "$LEASE_SH" acquire feature/b
expect 1 "b 不能释放 a 的租约" zsh "$LEASE_SH" release feature/b
HERDR_DEPLOY_FORCE=1 expect 0 "强制时 b 检查放行" zsh "$LEASE_SH" check feature/b
holder=$(zsh "$LEASE_SH" status)
case "$holder" in *feature/a*) echo "✔ status 报出持有者" ;; *) echo "✘ status 未报出持有者：$holder"; fails=$((fails + 1)) ;; esac
HERDR_DEPLOY_FORCE=1 expect 0 "强制时 c 取得租约" zsh "$LEASE_SH" acquire feature/c
case "$(zsh "$LEASE_SH" status)" in feature/c*) echo "✔ 强制取得后改记到 c 名下" ;; *) echo "✘ 强制取得后未改记"; fails=$((fails + 1)) ;; esac
expect 1 "a 不能释放 c 的租约" zsh "$LEASE_SH" release feature/a
HERDR_DEPLOY_FORCE=1 expect 0 "强制释放" zsh "$LEASE_SH" release feature/a
expect 0 "a 重新取得" zsh "$LEASE_SH" acquire feature/a
expect 0 "a 释放租约" zsh "$LEASE_SH" release feature/a
expect 0 "释放后 b 可取得" zsh "$LEASE_SH" acquire feature/b
expect 0 "无租约时释放幂等" zsh "$LEASE_SH" release feature/b
expect 0 "再次释放仍幂等" zsh "$LEASE_SH" release feature/b
expect 2 "未知子命令报用法" zsh "$LEASE_SH" bogus feature/a
: > "$HERDR_DEPLOY_LEASE"
expect 1 "空租约文件按被占拒绝" zsh "$LEASE_SH" check feature/a
echo "  x 1" > "$HERDR_DEPLOY_LEASE"
expect 1 "格式坏的租约按被占拒绝" zsh "$LEASE_SH" acquire feature/a
[ "$fails" -eq 0 ] && echo "全部通过" || { echo "$fails 条失败"; exit 1; }
