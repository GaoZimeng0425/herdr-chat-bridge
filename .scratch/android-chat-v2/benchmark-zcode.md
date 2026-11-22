# ZCode 对标调研蒸馏（2026-11-22，供 android-chat-v2 各票实施时查）

> 源仓 `/Users/aa00930/Documents/Learn/macos/ZCode`。下文 `ui/`=`packages/ui/src`，
> `v4proto/`=`packages/shared/src/zcode-protocol-v4`。只留行为结论 + 定位，细节看原码。

## Composer（ConversationComposer.tsx = 业务收口；LexicalChatInput.tsx = 编辑器芯）

- **busy 永不禁用**：五档路由 `inputRouting.mode: startNow|enqueue|guide|reject|choice`
  （v4proto/snapshot.ts:171-179）；只有 reject 禁用；guide 仍可提交（曾当不可提交改出过
  按钮+Enter 双失效 bug，ConversationComposer.tsx:1427-1430 注释）。
- **发送键状态机**：`showStopControl = canStop && !hasDraftToSubmit`（:1453-1460）——流式
  中空草稿→原位变 Stop；有草稿→保持发送（语义=入队，tooltip「加入队列」:2144-2146）。
- **乐观清空+拒绝恢复**：startNow 先清空编辑器，命令被拒用冻结 editor state 原样恢复
  （:1818-1826）。
- **choice 档**：heldQueueConfirmation 弹窗「清空队列并发送（destructive）vs 保留队列立即
  发送」+ expectedHeldQueueItemIds 拦跨端竞态（:3093-3161）。
- **草稿**：per-session localStorage，存 text+editorStateJson+mention+mode（附件不入草稿）；
  恢复三级降级（composerDraftStore.ts:1-33 + :292-320）。
- **输入历史**：per-workspace 30 条连续去重，只在空输入时 ↑/↓ 接管（promptHistory.ts +
  LexicalChatInput.tsx:1421-1425）；发送前同步写盘失败回滚。
- **IME**：提交时读编辑器快照而非 textRef（:1509-1510 注释——IME 候选期间 textRef 未收到
  最终 onChange）；isComposing 的 Enter 放行换行。
- **手机端**（ui/lib/mobileTextInput.ts）：Enter=换行只能按钮发送；16px 字号防 iOS 聚焦
  放大；占位符限两行；⌘Enter 反转投递手机禁用。
- **submit 返回 false 协议**：业务层拒绝时编辑器不 reset 草稿保留（ChatPromptEditor.tsx:156-157）。
- **附件**（useComposerAttachments.ts）：上限 8；先传后发事务（queued→uploading→ready，
  发送门禁只收 ready，任一未就绪整体中止 :1101-1107；成功 adopt 移交 :1109-1133；队列撤回
  恢复成 ready chip 不重传 :1087-1099）；粘贴长文本转临时 .txt 附件；文件树拖入转 @ mention。
- **mention 面板**（ui/mentions/）：@=files/plugins/sessions/whiteboards 四分组、#=会话、
  $=skills（¥/￥ 归一）；虚拟列表 34px 行高；过滤=前缀>子串>子序列打分，**中文只走前缀/子串**
  （mentionSearch.ts:56-58）；↑↓ 循环跳过禁选项；Esc 记 trigger+query 签名防立刻重弹；
  插入原子 chip 节点，发送时序列化 canonical markdown（promptSerialization.ts:12-23）。
- **斜杠面板**（ui/SlashCommandPlugin.tsx）：CLI 命令/skill 选中=插入 chip **不提交**
  （Tab 和 Enter 都是补全名字）；App 本地命令选中即执行；默认选中按全局模糊评分；
  无匹配 `/xxx` 原文上送后端；顿号「、」行首归一为 `/`。

## Markdown（message.tsx = Streamdown + 自定义 renderer）

- **流式**：DOM 文本从第一帧就是完整的，只有透明度在变（docs/streaming-markdown-reveal.md，
  历史上三代 visibleText 变长实现全部撤回——撞虚拟滚动测高）；按消息实例化的 rehype 插件
  给每个词包 span 淡入；自适应节奏滞后 80-250ms；单帧增量 >600 字符判定回填不动画。
- **流式期间关重渲染**：`enableSyntaxHighlighting={!renderStreaming}`、mermaid 同理
  （message.tsx:2202,2205）；未闭合围栏交 Streamdown remend 补全，完成态固定 static 模式
  防止对历史正文误补 `**`（:2263-2270）。
- **代码块**（code-block.tsx）：无行号；header=语言→假想文件名图标+语言标签+换行开关+
  复制按钮（2s 勾选反馈）；`content-visibility:auto` 性能护栏（:149-168）。
- **链接白名单**：自定义插件把 file://、`C:\`、裸文件名改写为本地路径（否则被 rehype-harden
  打成 [blocked]）；`a` renderer 里 http(s)→按钮分流内置/系统浏览器，**其余协议渲染为不可点
  span**（message.tsx:2127-2134）。
- **图片**：按 artifact ref 取字节流不信任裸 src；连续纯图片行并成画廊；点击大图预览。
- **表格**：自定义组件+虚拟横向滚动；长表（>视口 80%）滚动条吸底避让输入 dock。
- **thinking**（reasoning.tsx）：收起态=静态脑图标+「思考中/已思考 Ns」+**最后一行非空文本
  滚动摘要**；展开内容不走 Markdown 纯文本 pre-wrap max-h 限内滚（长思考重跑解析会卡，
  :463-474 注释）；完成边沿自动收起，用户点过则永久尊重。
- **错误边界**：MessageResponseMarkdownBoundary 捕获异常整条降级纯文本（:723-763）。
- `$...$` 误判保护（$5-$10 价格区间，:602-643）。

## 工具卡片

- **聚合**：连续段（非跨消息）`groupConsecutiveAssistantSummaries`
  （conversationAssistantWorkItems.ts:157-178），正文/Subagent/Workflow 是组边界。
- **组头双态**：运行中=翻滚的末条摘要（QueuedSummaryContent）；闭合=统计文案
  「浏览了 X · 执行了 Y · 修改了 N 个文件」（ToolSummaryRow.tsx:261-387）；组内容
  max-h-[16lh] 内滚+左导线。
- **单卡**：单行 flex=图标+动词标签（时态：「正在编辑/已编辑」）+文件 chips+`+N/-N`+状态词；
  <360px 容器查询隐藏次要字段。运行态用**文案扫光（animated-gradient）不用旋转图标**
  （ToolLayout.tsx:138-148 注释：旋转 loader 长期占渲染资源）；error=状态词虚线下划线+
  hover 错误详情+复制按钮，不强制展开（:241-294）。
- **展示策略**（toolDisplay.ts:257-335）：按 family 决定 showInput/showOutput；read 类给
  文本预览且摘要不重复文件名；write 成功抑制无意义确认 Result；**失败态收敛纯错误视图**
  （:322-331）。
- **截断**：客户端不截字符只用 CSS 限高；**移动端真截断在服务端快照预算**
  （docs/web-remote-control/snapshot-byte-budget.md：整包 200KB，tool output >4KB→512B，
  返回 bodyRefs，UI「查看完整」按需补拉）。
- **流式工具入参**：pending 卡立即建；Write/Edit 预览一秒采样；半截 JSON 只提取已知字段
  （docs/streaming-tool-input-preview.md）。
- **diff**：patch→行级 diff 视图；多文件=总览+每文件独立子块；+N/-N 翻页动画。

## 策略（用户可见面）

- **权限卡**：不是模态框，**停靠在 composer 上方的内联卡**（SessionPane.tsx:6534-6551 注释：
  必须与输入框共享 bottom dock，渲染在外层会挤占下半屏）；预览区复用工具卡 renderer
  （PermissionDialog.tsx:862-875——权限卡=工具卡+选项）；选项=1./2./3. 序号纵列按钮+
  数字键快捷；allowAlways 附 scope chips；拒绝可带理由输入；「允许并切 yolo」要二次确认。
- **模式**：值域 default/build/edit/plan/guarded/yolo（zh-CN.ts:7526-7544）；高权限值用
  ShieldAlert 警示图标（display.tsx:73-80）；yolo 任何入口切换都要确认弹窗
  （useYoloConfirmDialog，防重入）。
- **队列面板**（ConversationQueuePanel.tsx）：timeline 与 composer 之间；每项编辑锁
  （跨设备 editorId）/删除/「立即发送」（stop 当前+消费该项）/拖拽重排；autoDrain=false
  暂停横幅带原因+Resume。
- **状态指示**：阻塞判定=pendingPermissions 非空或有 pending/running 工具
  （zcode-session-task-status.ts:20-32）；底部「处理中」+计时器（chat-loading.tsx:167-231，
  可续算）；composer 占位符运行中切「已工作 X」（ConversationComposer.tsx:2125-2143）；
  任务列表 attention 角标胶囊 {kind: permission|userInput, count}。
- **多端流所有权**（docs/web-remote-control/single-owner-stream-rendering.md）：每轮由
  发送端持有 ownerClientId，非 owner 端过滤正文/工具 chunk 只显示「另一台设备正在发送…」，
  任务结束以 snapshot 对齐；权限/问答事件不可被过滤吞掉。
