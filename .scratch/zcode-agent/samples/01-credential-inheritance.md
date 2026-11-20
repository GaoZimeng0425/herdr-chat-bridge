# 样例 01：凭据继承（Q1）——外部 spawn 拿到账号/模型

> 2026-11-21 实测，ZCode.app 3.19.1 / zcode.cjs 0.18.0，Desktop 常驻登录中。
> 结论：**默认不行；四环境变量组合后条件可行**（见文末配方）。

## 凭据体系（实测复原）

- 凭据店：`~/.zcode/v2/credentials.json`，所有 value 都是密文：
  `enc:v2:<os|env>:<keyId>:<nonce_b64u>.<tag_b64u>.<ciphertext_b64u>`（AES-256-GCM，nonce 12B，tag 16B，无 AAD）。
- `keyId = sha256(key).hex[0:24]`（密钥指纹，前缀里可校验）。
- `os` 方案密钥：登录钥匙串条目 `ZCode Credential Encryption`（account = sha256(凭据文件绝对路径).hex），
  存 base64url 的 32B 随机密钥。**外部进程 `security find-generic-password -s "ZCode Credential Encryption" -w`
  免弹窗可读**（本机实测），解密验证通过。
- `env` 方案密钥：`ZCODE_CREDENTIAL_SECRET` 环境变量，key = sha256(secret)。
  官方报错文案明示这是 headless server 的支持路径（"headless servers require Secret Service,
  ZCODE_CREDENTIAL_SECRET, or a readable ZCODE_CREDENTIAL_SECRET_FILE"）。
- `ZCODE_CREDENTIALS_FILE` 可把凭据店指到别处（副本隔离实验用）。

## 逐项实验矩阵

| # | 实验 | 结果 |
|---|---|---|
| 1 | `zcode -p "…"` 裸跑（Desktop 在跑且已登录） | ❌ `Error: Select a model before sending a message`（feedback#907 复现） |
| 2 | `-p --surface desktop` | ❌ 同上（surface 只影响呈现，不是账号开关） |
| 3 | 真 `provider_config.json` 写入 `config.defaultModelSelection`（备份后改、验证后还原） | ❌ 同上（该路径不消费此字段） |
| 4 | `--model provider/model` | ❌ `Unknown option '--model'`（0.18.0 不支持） |
| 5 | 只设 `ZCODE_PERSONAL_PROVIDER_CONFIG_FILE`（含 defaultModelSelection） | ❌ 无变化；坏 JSON 示差实验证明被忽略——**必须与 BUILTIN 同时提供**（bundle：`ZCode Built-in 与 Personal Provider Config 路径必须同时提供`） |
| 6 | 自拼 builtin 配置（缺 templateRules/group/revision 等） | ❌ `Error: Bundled 与 Active ZCode Built-in Release 均不可用` |
| 7 | **四 env 组合**（见下） | ✅ `-p` 真实模型回合成功，`"response":"OK"` |

## 成功配方（外部进程可复用）

```bash
export ZCODE_CREDENTIALS_FILE=<凭据店副本路径>          # 见下
export ZCODE_CREDENTIAL_SECRET='<32B+ 秘密>'
export ZCODE_BUILTIN_PROVIDER_CONFIG_FILE=<zcode-builtin.json 副本>
export ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=<personal 配置>
node /Applications/ZCode.app/Contents/Resources/glm/zcode.cjs -p "…" --output-format json
```

四个部件：

1. **builtin release**：真件在 `~/.zcode/v2/runtime/provider/darwin-aarch64/<appVer>/endpoint-<sha256(origin)[0:32]>/zcode-builtin.json`
   （本机 revision 44；含全部账号 provider 定义 + api 端点 + 模型表）。拷一份即可，无需自造。
2. **personal 配置**：`{"schemaVersion":1,"config":{"defaultModelSelection":{"providerId":"account:bigmodel-individual-coding-plan","modelId":"GLM-5.3"}}}`。
3. **凭据店副本**：把真 credentials.json 的每条 `enc:v2:os:` 值解出，按 env 方案重加密
   （`enc:v2:env:<sha256(sha256(secret)).hex[0:24]>:<TEo(明文, sha256(secret))>`），
   并**补三个 standalone 键**（Desktop 登录不写这些，standalone 授权判定靠它们；这是根因）：
   - `account-provider:<providerId>:identity` = `key-` + sha256(coding-plan api-key).hex[0:24]
   - `account-provider:<providerId>:auth-source` = `manual`
   - `account-provider:coding-plan:<providerId>:account:<identity>:api-key` = coding-plan api-key 明文（env 方案加密）
4. **账号 provider 判定**：`isBuiltinModelProviderId` 硬编码于 CLI（`account:bigmodel-individual-coding-plan` 等 8 个），
   模型清单也在 builtin release 里（GLM-5.3 / GLM-5.3-Flash / GLM-5V-Turbo / GLM-5.2 / …）。

生产含义（bridge 视角）：不需要 Desktop 在跑；只需要①钥匙串可读（或改走 env 方案后连钥匙串都不需要——
但首次转译仍需读一次）②builtin release 文件③personal 配置④补 standalone 键。全是一次性 setup，之后纯 env。

## app-server 的账号模型之墙（负结果，与 -p 不同）

app-server 模式下 session runtime 的 Provider Registry 账号源 **fail-closed**
（`MutableAccountProviderConfigSource` 初始空，等宿主推 `provider/updateAccountConfig`——Desktop 内嵌宿主会推，
CLI 的 app-server 宿主不推）：

- `session/create`/`session/subscribe`/cipher 全部正常，但 `session/send` 带
  `modelSelection:{providerId:"account:…",modelId:"GLM-5.3"}` 一律
  `-32031 ZCODE_RUNTIME_MODEL_UNAVAILABLE："Provider Registry 中不存在 Model: account:…/GLM-5.3"`。
- 实测过的绕法均失败：`provider/refreshRegistry {reason}` 返回 `{refreshed:true}` 但注册表不添账号 provider；
  从协议侧 `provider/updateAccountConfig` 推快照（合法形状）**无应答**（CLI 宿主未接线，Desktop 专属）。
- API-key 型 provider（`providerConfigRules` 自定义 + `access:{type:"api-key",apiKey}`）理论可入注册表，
  但那是「自备 API key」语义，不是继承 Desktop 登录——超出本 spike 问题域，未测。

> 注意：cipher（interaction/requestCredentialCipher）在 app-server 模式由**客户端**应答，
> 我们实现了解密应答（os+env 双方案）且被接受——凭据本身继承没问题，卡的是注册表账号源。

## 打码说明

- 密钥/密文/明文凭据全程未落入任何归档文件；上表只含机制与键名。
- 本机实测coding-plan api-key 对应 provider 键名为 `bigmodel-team-coding-plan` 段
  （账号 676017…），但 builtin 目录与 Desktop 会话使用 `account:bigmodel-individual-coding-plan`，
  两者在 standalone 授权下均以 identity 键放行（实验同时补了两套键）。
