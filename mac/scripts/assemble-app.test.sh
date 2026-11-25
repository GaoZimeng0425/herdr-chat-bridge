#!/bin/zsh
# assemble-app.sh 的行为测试：zsh mac/scripts/assemble-app.test.sh（全过退出 0）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ASSEMBLE="$HERE/assemble-app.sh"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
fails=0
ok() {  # ok <说明> <命令…>：命令成功打 ✔，失败打 ✘ 并计数
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then echo "✔ $what"; else echo "✘ $what"; fails=$((fails + 1)); fi
}
expect() {  # expect <期望退出码> <说明> <命令…>
  local want=$1 what=$2; shift 2
  "$@" >/dev/null 2>&1
  local got=$?
  if [ "$got" -eq "$want" ]; then echo "✔ $what"; else echo "✘ $what（期望 $want，实际 $got）"; fails=$((fails + 1)); fi
}

printf '#!/bin/sh\necho hi\n' > "$TMP/HerdrChatBridge"; chmod +x "$TMP/HerdrChatBridge"
cat > "$TMP/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>HerdrChatBridge</string>
</dict>
</plist>
EOF

expect 0 "可执行文件 + 合法 plist 组包成功" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/Info.plist" "$TMP/Out.app"
ok "可执行文件按 CFBundleExecutable 放进 Contents/MacOS 且可执行" test -x "$TMP/Out.app/Contents/MacOS/HerdrChatBridge"
ok "Info.plist 原样进包" cmp -s "$TMP/Info.plist" "$TMP/Out.app/Contents/Info.plist"
ok "PkgInfo 为 APPL????" grep -qx 'APPL????' "$TMP/Out.app/Contents/PkgInfo"

# 重跑：整个重建，旧包里的残留不留下
printf stale > "$TMP/Out.app/Contents/stale"
expect 0 "重跑覆盖已有包" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/Info.plist" "$TMP/Out.app"
ok "旧包里的残留被清掉" test ! -e "$TMP/Out.app/Contents/stale"
ok "重跑后可执行文件仍在" test -x "$TMP/Out.app/Contents/MacOS/HerdrChatBridge"

# 坏输入：一律退出 1，已有的包原样保留，新包不产出
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string></dict></plist>\n' > "$TMP/placeholder.plist"
printf 'not a plist\n' > "$TMP/broken.plist"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleName</key><string>X</string></dict></plist>\n' > "$TMP/nokey.plist"
expect 1 "可执行文件缺失被拒" zsh "$ASSEMBLE" "$TMP/nope" "$TMP/Info.plist" "$TMP/Out.app"
expect 1 "plist 缺失被拒" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/nope.plist" "$TMP/Out.app"
expect 1 "plist 残留构建占位符被拒" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/placeholder.plist" "$TMP/Out.app"
expect 1 "plist 非法被拒" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/broken.plist" "$TMP/Out.app"
expect 1 "plist 缺 CFBundleExecutable 被拒" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/nokey.plist" "$TMP/Out.app"
ok "被拒后之前的包原样保留" test -x "$TMP/Out.app/Contents/MacOS/HerdrChatBridge"
expect 1 "输出路径尚无包时坏输入同样被拒" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/placeholder.plist" "$TMP/Fresh.app"
ok "被拒时不产出新包" test ! -e "$TMP/Fresh.app"
ok "被拒后不留临时目录" test -z "$(find "$TMP" -maxdepth 1 -name 'Fresh.app*')"
expect 2 "参数个数不对报用法" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge"

# 输出路径带尾斜杠：当成同一个包，照常重建，已有的包不能丢
expect 0 "输出路径带尾斜杠也能组包" zsh "$ASSEMBLE" "$TMP/HerdrChatBridge" "$TMP/Info.plist" "$TMP/Out.app/"
ok "带尾斜杠时包结构正确" test -x "$TMP/Out.app/Contents/MacOS/HerdrChatBridge"
ok "带尾斜杠时不留临时目录" test -z "$(find "$TMP" -maxdepth 2 -name '.tmp.*')"

# Swift 向后兼容库（Xcode 构建会自动嵌进 Frameworks/）：包离开构建目录也要能加载
probe_plist() {  # probe_plist <可执行名> <输出 plist>
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleExecutable</key><string>%s</string></dict></plist>\n' "$1" > "$2"
}
printf 'int probe_value(void) { return 42; }\n' > "$TMP/probe.c"
printf 'int probe_value(void); int main(void) { return probe_value() == 42 ? 0 : 1; }\n' > "$TMP/main.c"
xcrun clang -dynamiclib -install_name @rpath/libswiftCompatibilityProbe.dylib -o "$TMP/libswiftCompatibilityProbe.dylib" "$TMP/probe.c"
xcrun clang -dynamiclib -install_name @rpath/libswiftCompatibilityGhost.dylib -o "$TMP/libswiftCompatibilityGhost.dylib" "$TMP/probe.c"
xcrun clang -rpath @executable_path/../Frameworks -o "$TMP/WithProbe" "$TMP/main.c" "$TMP/libswiftCompatibilityProbe.dylib"
xcrun clang -o "$TMP/WithNoRpath" "$TMP/main.c" "$TMP/libswiftCompatibilityProbe.dylib"
xcrun clang -rpath @executable_path/../Frameworks -o "$TMP/WithGhost" "$TMP/main.c" "$TMP/libswiftCompatibilityGhost.dylib"
probe_plist WithProbe "$TMP/probe.plist"
probe_plist WithNoRpath "$TMP/no-rpath.plist"
probe_plist WithGhost "$TMP/ghost.plist"
rm "$TMP/libswiftCompatibilityGhost.dylib"
expect 0 "依赖 Swift 兼容库的可执行文件组包成功" zsh "$ASSEMBLE" "$TMP/WithProbe" "$TMP/probe.plist" "$TMP/Probe.app"
ok "兼容库嵌进 Contents/Frameworks" test -f "$TMP/Probe.app/Contents/Frameworks/libswiftCompatibilityProbe.dylib"
out=$(zsh "$ASSEMBLE" "$TMP/WithNoRpath" "$TMP/no-rpath.plist" "$TMP/NoRpath.app" 2>&1); rc=$?
case "$rc:$out" in
  1:*搜索路径*) echo "✔ 二进制缺 Frameworks 搜索路径时拒绝组包并说明原因" ;;
  *) echo "✘ 二进制缺 Frameworks 搜索路径时拒绝组包并说明原因（exit $rc：$out）"; fails=$((fails + 1)) ;;
esac
ok "拒绝时不产出包" test ! -e "$TMP/NoRpath.app"
rm "$TMP/libswiftCompatibilityProbe.dylib"
"$TMP/Probe.app/Contents/MacOS/WithProbe" >/dev/null 2>&1
ok "构建目录里的原件拿走后，包内程序仍能启动运行" test $? -eq 0
expect 1 "找不到兼容库时拒绝组包" zsh "$ASSEMBLE" "$TMP/WithGhost" "$TMP/ghost.plist" "$TMP/Ghost.app"
ok "拒绝时不产出缺库的包" test ! -e "$TMP/Ghost.app"

[ "$fails" -eq 0 ] && echo "全部通过" || { echo "$fails 条失败"; exit 1; }
