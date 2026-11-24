#!/bin/zsh
# deploy-lease.sh 的行为测试：zsh mac/scripts/deploy-lease.test.sh（全过退出 0）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
LEASE_SH="$HERE/deploy-lease.sh"
export HERDR_DEPLOY_LEASE="$(mktemp -d)/deploy.lease"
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
expect 0 "a 释放租约" zsh "$LEASE_SH" release feature/a
expect 0 "释放后 b 可取得" zsh "$LEASE_SH" acquire feature/b
expect 0 "无租约时释放幂等" zsh "$LEASE_SH" release feature/b
expect 0 "再次释放仍幂等" zsh "$LEASE_SH" release feature/b
expect 2 "未知子命令报用法" zsh "$LEASE_SH" bogus feature/a

rm -rf "$(dirname "$HERDR_DEPLOY_LEASE")"
[ "$fails" -eq 0 ] && echo "全部通过" || { echo "$fails 条失败"; exit 1; }
