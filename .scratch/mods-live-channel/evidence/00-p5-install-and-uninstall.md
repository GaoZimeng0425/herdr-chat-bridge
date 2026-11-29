# 实验证据：herdr-mods-spike-p5b

时间线 554 条（Mods 上报 150、会话文件行 210）；会话号：['3f9ca9cc-2c4f-4346-9aaf-98454da39de4', '62b2bf26-a10e-4c47-aa32-5f728b0000f5', '9f13badc-0ed8-4c72-a138-d16ed2d3b06a', 'dd1b0003-6639-424d-b1ec-b6c182a04e71']

## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个

这一轮实验里 `session.append` 共报来 **51** 条（带 uuid 的 51 条）；会话文件里带 uuid 的行 **97** 行。

- **按 uuid 在文件里找到的：35/51**，没有一条 uuid 相同而内容对不上的。其中 30 条文字逐块相同；5 条 uuid 相同、只是文件换了种记法（见下）；真对不上的 0 条。
- uuid 相同、只是两边记法不同的：
  - 5 条 attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）

报了、但文件里没有这个 uuid 的（不是聊天内容）：
- 10 条 `message.type=user`、`door=queue`：引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话
- 6 条 `message.type=user`、`door=command`：斜杠命令的回显（/exit），不进文件

文件里带 uuid、却没有任何 `session.append` 的行：
- 6 行 `attachment` / `prompt_snapshot`
- 4 行 `attachment` / `hook_success`
- 4 行 `attachment` / `hook_additional_context`
- 3 行 `attachment` / `environment`
- 3 行 `attachment` / `model`
- 3 行 `attachment` / `language`
- 3 行 `attachment` / `repl_mcp_needs_auth`
- 3 行 `attachment` / `agent_listing_delta`
- 3 行 `attachment` / `mcp_instructions_delta`
- 3 行 `attachment` / `skill_listing`
- 3 行 `attachment` / `async_hook_response`
- 3 行 `attachment` / `instructions`
- 3 行 `attachment` / `session_context`
- 3 行 `attachment` / `date`
- 3 行 `attachment` / `credential_org`
- 3 行 `attachment` / `repl_mcp_servers`
- 2 行 `system` / `informational`
- 2 行 `attachment` / `queued_command`
- 2 行 `assistant` / `None`
- 1 行 `user` / `None`
- 1 行 `system` / `stop_hook_summary`
- 1 行 `system` / `turn_duration`

文件里的 user / assistant 行共 19 行，其中没被报上来的 **3** 行：['423ce37e', '40f34ea4', 'e2786178']

并排样本（同一个 uuid 两边的样子，各取第一条）：

| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |
|---|---|---|---|---|
| 用户输入 | `2a24dd56-7e0f-4168-afc1-76954be285dc` | `2a24dd56-7e0f-4168-afc1-76954be285dc` | `user` [{"type": "text", "text": "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。只回复一个词：好"}] | `user` [["text", "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。只回复一个词：好"]] |
| 助手·思考 | `4d09cf78-3277-48a8-9356-e3ac105b83e3` | `4d09cf78-3277-48a8-9356-e3ac105b83e3` | `assistant` [{"type": "thinking", "thinking": "", "signature": "CAQSywUKEAgUGAI4AUIIdGhpbmtpbmcSDOAEkm… | `assistant` [["thinking", ""]] |
| 助手·正文 | `57d60370-80d9-4d2a-9b26-7def5bcb17af` | `57d60370-80d9-4d2a-9b26-7def5bcb17af` | `assistant` [{"type": "text", "text": "好"}] | `assistant` [["text", "好"]] |
| 系统提示 | `927a2e9a-e1a6-49dd-9f5c-813a24f96401` | `927a2e9a-e1a6-49dd-9f5c-813a24f96401` | `system` [{"type": "text", "text": "<local-command-stdout>Reloaded: 7 plugins · 75 skills · 20 agen… | `system` [["text", "<local-command-stdout>Reloaded: 7 plugins · 75 skills · 20 agents · 13 hooks · … |

同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：
- `msg_011ChXC6dkCTPZAkVB9ARb8X` → `40f34ea4`(thinking)、`e2786178`(text)
- `msg_011ChXC7BHkfH6cVqXKmXhQF` → `4d09cf78`(thinking)、`57d60370`(text)
- `msg_011ChXC7jBQFA5n3H4fCXhJL` → `d34e1e1c`(thinking)、`26616738`(text)

所以「消息编号 = 这条消息第一行记录的 uuid」在事件流里同样成立：第一行那条 `session.append` 的 uuid 就是它。

## 前提 2：`session.append` 相对 `turn.step` 的触发时机

每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。

| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |
|---|---|---|---|---|---|---|---|
| thinking | -12 | 0 | +2 | +33 | +154（按接收时刻）| +144 | -4 |
| text | -4 | 0 | +1 | +13 | +135（按接收时刻）| +124 | -2 |
| thinking | -6 | 0 | +2 | +47 | +182（按接收时刻）| +164 | -3 |
| text | -9 | 0 | +4 | +22 | +157（按接收时刻）| +139 | -7 |

- 最后一个片段到 `session.append`：最小 4 / 中位 8 / p90 12 / 最大 12 毫秒
- `session.append` 到文件里出现这一行（接收端 20ms 一看）：最小 134 / 中位 154 / p90 181 / 最大 181 毫秒
- `session.append` 到整轮 `turn.complete`：最小 124 / 中位 142 / p90 164 / 最大 164 毫秒——**每个块一写完就报，不是等一轮结束**
- `next(e)` 落定的那一刻直接去读会话文件：32 次里只有 4 次文件里已经有了这一行——文件是真晚写，不是监视慢

（这次运行里没有被打断的回合。）

## `turn.step` 片段的频率与数量级

| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |
|---|---|---|---|---|---|---|---|---|
| S2-装好后第一轮 | 0 | 12（其中 engine 9、stop 1）| 1 / 1 | 1 / 0 | 0 / 0 | 2996 | — | 0 |
| S3-改过源文件后第一轮 | 0 | 12（其中 engine 9、stop 1）| 1 / 1 | 1 / 0 | 0 / 0 | 1445 | — | 0 |

- 思考片段 2 段，字符数：最小 0 / 中位 0 / p90 0 / 最大 0（这个模型/设置下思考正文是空的，只有签名）
- 最长的一轮「S2-装好后第一轮」用时 4.3 秒，期间共上报 39 条

## 前提 3：会话号 → 进程 → 终端的反查

（这次运行里没有反查记录。）

## 前提 4：接收端重启后 Mods 多久重新报到


报到（hello）共 5 次：{'start': 5}

## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`

- `state`：{"label": "实验前", "keys": {"enabledPlugins": {"atlassian@claude-plugins-official": true, "claude-hud@claude-hud": true, "rust-analyzer-lsp@claude-plugins-official": true, "slack@claude-plugins-official": true, "warp@claude-code-warp": false, "expo@claude-plugins-official": true, "claude-mem@thedotmack": true}, "extraKnownMarketplaces": {"claude-code-warp": {"source": {"source": "github", "repo": "warpdotdev/claude-code-warp"}}}, "env.CLAUDE_CODE_PLUGIN_DIRS": null}, "dirs": {"marketplaces": 296, "cache": 53, "repos": 1, "store": 1, "data": 6, "synced": 3}}
- `claude-plugin`：{"args": ["validate", "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace"], "exit": 0, "out": "{\n  \"success\": true,\n  \"strict\": false,\n  \"target\": \"/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/.claude-plugin/marketplace.json\",\n  \"manifest\": {\n    \"file\": \"/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/.claude-plugin/marketplace.json\",\n    \"type\": \"marketplace\",\n    \"errors\": [],\n    \"warnings\": [\n      {\n        \"path\": \"description\",\n        \"message\": \"No marketplace description provided. Adding a description helps users understand what this marketplace offers\",\n        \"code\": null\n      }\n    ],\n    \"notes\": [],\n    \"gatingHooks\": [],\n    \"wasm\": [],\n    \"modules\": []\n  },\n  \"contents\": [\n    {\n      \"file\": \"/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe/hooks/hooks.json\",\n      \"type\": \"hooks\",\n      \"errors\": [],\n      \"warnings\": [],\n      \"notes\": [\n        \"./register.js hooks: session.start, session.end, session.compact, session.stop, session.measure, session.append, prompt.submit, agent.spawn, turn.start, turn.step, turn.complete, tool.check, tool.run, tool.call\",\n        \"./register.js gating hook without .catch: session.compact\",\n        \"./register.js gating hook without .catch: 
- `claude-plugin`：{"args": ["marketplace", "add", "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace"], "exit": 0, "out": {"command": "marketplace-add", "outcome": "ok", "marketplace": "herdr-spike-mkt", "message": "Successfully added marketplace: herdr-spike-mkt (declared in user settings)"}, "err": ""}
- `claude-plugin`：{"args": ["install", "herdr-spike-probe@herdr-spike-mkt"], "exit": 0, "out": {"command": "install", "outcome": "ok", "plugin": "herdr-spike-probe@herdr-spike-mkt", "pluginId": "herdr-spike-probe@herdr-spike-mkt", "scope": "user", "message": "Successfully installed plugin: herdr-spike-probe@herdr-spike-mkt (scope: user)"}, "err": ""}
- `claude-plugin`：{"args": ["list"], "exit": 0, "out": "[\n  {\n    \"id\": \"atlassian@claude-plugins-official\",\n    \"version\": \"eb9a5956a7ac\",\n    \"scope\": \"user\",\n    \"enabled\": true,\n    \"installPath\": \"/Users/aa00930/.claude/plugins/cache/claude-plugins-official/atlassian/eb9a5956a7ac\",\n    \"installedAt\": \"2026-07-20T07:12:25.156Z\",\n    \"lastUpdated\": \"2026-09-21T10:37:00.016Z\",\n    \"mcpServers\": {\n      \"atlassian\": {\n        \"type\": \"http\",\n        \"url\": \"https://mcp.atlassian.com/v2/mcp\"\n      }\n    },\n    \"projectEnabled\": false\n  },\n  {\n    \"id\": \"claude-hud@claude-hud\",\n    \"version\": \"0.11.2\",\n    \"scope\": \"user\",\n    \"enabled\": true,\n    \"installPath\": \"/Users/aa00930/.claude/plugins/cache/claude-hud/claude-hud/0.11.2\",\n    \"installedAt\": \"2026-06-29T15:01:40.783Z\",\n    \"lastUpdated\": \"2026-10-13T06:05:17.871Z\",\n    \"projectEnabled\": false\n  },\n  {\n    \"id\": \"claude-mem@thedotmack\",\n    \"version\": \"17.0.2\",\n    \"scope\": \"user\",\n    \"enabled\": true,\n    \"installPath\": \"/Users/aa00930/.claude/plugins/cache/thedotmack/claude-mem/17.0.2\",\n    \"installedAt\": \"2026-11-27T14:36:57.441Z\",\n    \"lastUpdated\": \"2026-11-27T14:36:57.441Z\",\n    \"mcpServers\": {\n      \"mcp-search\": {\n        \"type\": \"stdio\",\n        \"command\": \"node\",\n        \"args\": [\n          \"-e\",\n          \"const f=require('fs'),p=require('path'),o=require('os');const h=o.homedir
- `state`：{"label": "安装之后", "diff": {"settings.json": "内容变了", "plugins/known_marketplaces.json": "内容变了", "plugins/installed_plugins.json": "内容变了"}, "keys": {"enabledPlugins": {"atlassian@claude-plugins-official": true, "claude-hud@claude-hud": true, "rust-analyzer-lsp@claude-plugins-official": true, "slack@claude-plugins-official": true, "warp@claude-code-warp": false, "expo@claude-plugins-official": true, "claude-mem@thedotmack": true, "herdr-spike-probe@herdr-spike-mkt": true}, "extraKnownMarketplaces": {"claude-code-warp": {"source": {"source": "github", "repo": "warpdotdev/claude-code-warp"}}, "herdr-spike-mkt": {"source": {"source": "directory", "path": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace"}}}, "env.CLAUDE_CODE_PLUGIN_DIRS": null}, "installed": [{"scope": "user", "installPath": "/Users/aa00930/.claude/plugins/cache/herdr-spike-mkt/herdr-spike-probe/0.0.0", "version": "0.0.0", "installedAt": "2026-11-29T12:07:39.385Z", "lastUpdated": "2026-11-29T12:07:39.385Z"}], "marketplace": {"source": {"source": "directory", "path": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace"}, "installLocation": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace", "lastUpdated": "2026-11-29T12:07:38.639Z"}}
- `reload-check`：{"step": "装好了、还没 reload", "session": "s1", "reports": 0}
- `reload-check`：{"step": "敲了 /reload-plugins", "session": "s1", "hello_after_ms": 1398, "reason": "start", "ver": "0.0.0", "pluginRoot": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe"}
- 屏幕（s1，/reload-plugins 之后）：`{"complete": true, "how": "screen", "text": "\n ▐▛███▛█   Claude Code v2.1.332\n▝▜██████▀  Opus 5.5 with medium effort · Claude Team\n ▝▝   ▝▝   /private/tmp/slash-spike-proj\n\n⚠ Code Mode (experimental) is on · this session can be resumed only with Code Mode on\n\n⏺ claude-mem: its classic.SessionStart hook was skipped. \"cc-plugin-sec-default\" runs first and sent the event on past it.\n\n⏺ claude-mem: its session.append hook was skipped. \"cc-plugin-sec-default\" runs first and sent the event on past it.\n\n❯ 只回复一个词：好\n\n⏺ 好\n\n✻ Brewed for 2s · done 20:07\n\n❯ /reload-plugins\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\`
- `install-check`：{"step": "装好之后新开的会话", "ver": "0.0.0", "pluginRoot": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe", "pluginName": "herdr-spike-probe", "reason": "start"}
- `skipped-notice`：{"step": "订阅全部 session.append（0.0.0）", "session": "s2", "notices": 4}
- `claude-plugin`：{"args": ["validate", "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe"], "exit": 0, "out": "{\n  \"success\": true,\n  \"strict\": false,\n  \"target\": \"/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe/.claude-plugin/plugin.json\",\n  \"manifest\": {\n    \"file\": \"/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe/.claude-plugin/plugin.json\",\n    \"type\": \"plugin\",\n    \"errors\": [],\n    \"warnings\": [],\n    \"notes\": [],\n    \"gatingHooks\": [],\n    \"wasm\": [],\n    \"modules\": []\n  },\n  \"contents\": [\n    {\n      \"file\": \"/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe/hooks/hooks.json\",\n      \"type\": \"hooks\",\n      \"errors\": [],\n      \"warnings\": [],\n      \"notes\": [\n        \"./register.js hooks: session.start, session.end, session.compact, session.stop, session.measure, session.append{door=prompt}, session.append{door=response}, session.append{door=tool-result}, session.append{door=queue}, session.append{door=delivery}, session.append{door=command}, session.append{door=notice}, prompt.submit, agent.spawn, turn.start, turn.step, turn.complete, tool.check, tool.run, tool.call\",\n        \"./register.js gating hook without .catch: session.compact\",\n        \"./re
- `edit-source`：{"note": "marketplace/plugins/herdr-spike-probe/hooks/register.js：版本改成 0.0.1，session.append 改成按 door 匹配的七个钩子"}
- `install-check`：{"step": "改了源文件后新开的会话", "ver": "0.0.1", "pluginRoot": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/marketplace/plugins/herdr-spike-probe", "installed": [{"scope": "user", "installPath": "/Users/aa00930/.claude/plugins/cache/herdr-spike-mkt/herdr-spike-probe/0.0.0", "version": "0.0.0", "installedAt": "2026-11-29T12:07:39.385Z", "lastUpdated": "2026-11-29T12:07:39.385Z"}]}
- `skipped-notice`：{"step": "按门匹配（0.0.1）", "session": "s3", "notices": 0}
- `reload-check`：{"step": "改了源文件、S2 敲 /reload-plugins", "session": "s2", "ver": "0.0.1"}
- `claude-plugin`：{"args": ["uninstall", "herdr-spike-probe@herdr-spike-mkt"], "exit": 0, "out": {"command": "uninstall", "outcome": "ok", "plugin": "herdr-spike-probe@herdr-spike-mkt", "pluginId": "herdr-spike-probe@herdr-spike-mkt", "scope": "user", "keptData": false, "message": "Successfully uninstalled plugin: herdr-spike-probe (scope: user)"}, "err": ""}
- `claude-plugin`：{"args": ["marketplace", "remove", "herdr-spike-mkt"], "exit": 0, "out": {"command": "marketplace-remove", "outcome": "ok", "marketplace": "herdr-spike-mkt", "message": "Successfully removed marketplace: herdr-spike-mkt"}, "err": ""}
- `state`：{"label": "卸载之后", "diff": {}, "keys": {"enabledPlugins": {"atlassian@claude-plugins-official": true, "claude-hud@claude-hud": true, "rust-analyzer-lsp@claude-plugins-official": true, "slack@claude-plugins-official": true, "warp@claude-code-warp": false, "expo@claude-plugins-official": true, "claude-mem@thedotmack": true}, "extraKnownMarketplaces": {"claude-code-warp": {"source": {"source": "github", "repo": "warpdotdev/claude-code-warp"}}}, "env.CLAUDE_CODE_PLUGIN_DIRS": null}, "settings_bytes_equal": true, "installed": null, "marketplace": null}
- `uninstall-check`：{"step": "卸载之后新开的会话", "reports": 0}
- `state`：{"label": "写入 env.CLAUDE_CODE_PLUGIN_DIRS 之后", "keys": {"enabledPlugins": {"atlassian@claude-plugins-official": true, "claude-hud@claude-hud": true, "rust-analyzer-lsp@claude-plugins-official": true, "slack@claude-plugins-official": true, "warp@claude-code-warp": false, "expo@claude-plugins-official": true, "claude-mem@thedotmack": true}, "extraKnownMarketplaces": {"claude-code-warp": {"source": {"source": "github", "repo": "warpdotdev/claude-code-warp"}}}, "env.CLAUDE_CODE_PLUGIN_DIRS": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/mod"}}
- `install-check`：{"step": "只写 env.CLAUDE_CODE_PLUGIN_DIRS", "loaded": true, "ver": "0.0.0", "pluginRoot": "/private/var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-spike-p5b/mod", "pluginName": "herdr-spike-probe", "reason": "start", "sessionInfo": {"transcriptPath": "/Users/aa00930/.claude/projects/-private-tmp-slash-spike-proj/9f13badc-0ed8-4c72-a138-d16ed2d3b06a.jsonl", "scratchpadDir": "/private/tmp/claude-501/-private-tmp-slash-spike-proj/9f13badc-0ed8-4c72-a138-d16ed2d3b06a/scratchpad", "platform": "macos", "isHosted": false, "isScreenReader": false, "isWorkspaceRemote": false, "dataRules": []}}
- `state`：{"label": "全部结束、复原之后", "diff": {}, "settings_bytes_equal": true}
