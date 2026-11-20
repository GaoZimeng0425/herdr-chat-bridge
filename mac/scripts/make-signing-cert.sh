#!/bin/sh
# 生成本地部署签名用自签证书，导入登录钥匙串（mac/build.sh 的签名身份）。
# 为什么自签、为什么 ad-hoc 会丢 TCC/Keychain 授权：ad-hoc 每次重建换 cdhash，
# 授权锚点跟着变 = 每次重装都被当陌生 app；稳定证书让授权跨构建存活。
# 方案与坑照搬 pulse scripts/make-signing-cert.sh（更早源自 NemoNotch 2026-10-20 实战）：
# - find-identity 对未设信任的自签证书不显示 → 用 codesign 实签探针当存在性判据
# - 不打包 p12（Homebrew OpenSSL 4 的 p12 默认加密格式 macOS import 报 MAC 错）→ 私钥/证书分开导入
# 使用场景：首次启用；证书丢失/过期/换开发机后重建。
# 同名身份已存在时拒绝 — 先删旧的再重建（身份切换后授权会重新授予一次，预期内）。
#
# Usage: sh mac/scripts/make-signing-cert.sh
set -u

IDENTITY="HerdrChatBridge Local Code Signing"
DAYS=3650   # 10 年：过期 = 锚定其上的全部授权集体孤儿化，宁长勿短
KEYCHAIN=$(security login-keychain | tr -d '"' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

identity_usable() {
  p=$(mktemp) && printf 'probe' > "$p"
  codesign -f -s "$IDENTITY" "$p" >/dev/null 2>&1
  rc=$?
  rm -f "$p"
  return $rc
}

if identity_usable; then
  echo "✋ 身份 '$IDENTITY' 已可用 — 不重复生成。" >&2
  echo "   确要重建：先在钥匙串访问里删除该证书，再跑本脚本。" >&2
  exit 1
fi

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT INT TERM

# 自签 leaf：codeSigning EKU + digitalSignature。不需要系统信任设置：
# codesign 签名不要求证书被信任；Gatekeeper 对分发包的验证要求公证，自签
# 过不了（与 ad-hoc 等价）——本项目本地自用，不分发。
cat > "$workdir/codesign.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = v3_cs
prompt = no
[dn]
CN = $IDENTITY
O = HerdrChatBridge
[v3_cs]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> 生成密钥 + 自签证书(RSA 3072,${DAYS} 天)..."
openssl req -x509 -newkey rsa:3072 -nodes \
  -keyout "$workdir/key.pem" -out "$workdir/cert.pem" \
  -days "$DAYS" -config "$workdir/codesign.cnf"

echo "==> 导入私钥与证书到登录钥匙串(允许 /usr/bin/codesign 直接使用私钥)..."
security import "$workdir/key.pem" -k "$KEYCHAIN" -T /usr/bin/codesign
security import "$workdir/cert.pem" -k "$KEYCHAIN"

echo "==> 验证(codesign 实签一个探针目标)..."
if identity_usable; then
  echo "✅ 身份已就绪: $IDENTITY(有效期 ${DAYS} 天,活在登录钥匙串)"
  echo "   下一步: zsh mac/build.sh 用它签名并部署到 /Applications。"
  echo "   首次替换 ad-hoc 版本后,TCC/Keychain 按新身份重新授予一次(预期内)。"
else
  echo "❌ codesign 解析不到身份 — 检查上方 security import 的报错" >&2
  exit 1
fi
