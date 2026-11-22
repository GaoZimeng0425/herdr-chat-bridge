import SwiftUI
import HerdrChatClient

/// 会话页（IA ⑥ 最小闭环）：快照+流式+发送+打断+确认卡。工具簇折叠成单行
/// （簇展开待后续票）；「加载更早」（History 分页）同样待后续票。
/// 视觉按 DESIGN.md token（07 票接入颜色/圆角层；排版刻度留 UI 完整票）。
struct ChatScreen: View {
  @Environment(AppModel.self) private var model
  let terminal: String
  @State private var draft = ""
  @FocusState private var inputFocused: Bool

  private var blocked: Bool { model.store.prompt != nil }
  private var isZcode: Bool { model.currentAgent?.source == .zcode }
  /// zcode 围观优先（07 票）：Desktop 驱动的活回合只看不发——首期拍板，
  /// 输入置灰防排队误解（04 票忙闸在服务端双保险）
  private var zcodeBusy: Bool { isZcode && model.currentAgent?.state == .working }

  var body: some View {
    VStack(spacing: 0) {
      messageList
      bottomBar
    }
    .background(Theme.bg.ignoresSafeArea())
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { stateChip }
      ToolbarItem(placement: .topBarTrailing) { trailingTools }
    }
    .onAppear { model.openChat(terminal: terminal) }
    .onDisappear { model.closeChat() }
  }

  private var title: String {
    model.currentAgent?.title ?? terminal
  }

  private var stateChip: some View {
    HStack(spacing: 6) {
      // 来源徽章挂头部（07 票，对齐 Android ChatScreen 头部挂点）
      if let agent = model.currentAgent {
        SourceBadge(source: agent.source)
      }
      Text(agentStateLabel)
        .font(.caption)
        .foregroundStyle(Theme.stateColor(model.currentAgent?.state))
    }
  }

  private var agentStateLabel: String {
    model.currentAgent?.state?.label ?? "—"
  }

  /// 打断 + 看板分类（IA ④：正在看会话时分类，上下文才对；与 Mac 侧 hc label
  /// 同一份——设置成功后 Watch 流推 updated，跨端可见）。
  @ViewBuilder
  private var trailingTools: some View {
    HStack(spacing: 14) {
      Button {
        model.interrupt()
      } label: {
        Image(systemName: "hand.raise")
      }
      .disabled(model.currentAgent?.state != .working)

      Menu {
        ForEach(["idea", "waiting", "done"], id: \.self) { index in
          Button(index) { model.setIndex(index) }
        }
        Button("清除分类", role: .destructive) { model.setIndex(nil) }
      } label: {
        Image(systemName: "ellipsis")
      }
    }
  }

  private var messageList: some View {
    ScrollView {
      LazyVStack(spacing: 8) {
        if model.store.loading {
          ProgressView("打开会话…")
            .tint(Theme.tint)
            .padding(.top, 40)
        }
        if model.store.openFailed {
          openFailedView
        }
        ForEach(model.store.messages) { message in
          MessageBubble(message: message) { text in
            model.retrySend(text)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
    .defaultScrollAnchor(.bottom)
    .scrollDismissesKeyboard(.interactively)
  }

  private var openFailedView: some View {
    VStack(spacing: 8) {
      ContentUnavailableView(
        "会话没打开", systemImage: "wifi.exclamationmark",
        description: Text("链路不通或会话已不存在（15s 无快照）")
      )
      Button("重试") { model.retryOpen() }
        .buttonStyle(.borderedProminent)
    }
    .padding(.top, 24)
  }

  private var bottomBar: some View {
    VStack(spacing: 8) {
      if let prompt = model.store.prompt {
        PromptCard(prompt: prompt, isZcode: isZcode) { option in
          model.answer(option)
        }
      }
      HStack(spacing: 8) {
        TextField(placeholder, text: $draft, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(1...4)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(Theme.surfaceSheet, in: Capsule())
          .focused($inputFocused)
          .onSubmit(send)
          .disabled(zcodeBusy)
        Button(action: send) {
          Image(systemName: "arrow.up.circle.fill")
            .font(.title2)
            .foregroundStyle(
              canSend ? Theme.onButtonPrimary : Theme.onButtonPrimary.opacity(0.3))
            .background(
              Circle().fill(canSend ? Theme.buttonPrimary : Theme.surfaceEmphasis)
            )
        }
        .disabled(!canSend)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
    .background(Theme.surfaceSheet)
  }

  private var placeholder: String {
    if zcodeBusy { return "ZCode 会话进行中…" }
    if blocked { return isZcode ? "等待确认中…" : "blocked，去 Mac 处理或先回答确认" }
    return isZcode ? "发一句话给 ZCode…" : "发一句话给 Claude…"
  }

  private var canSend: Bool {
    !blocked && !zcodeBusy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func send() {
    guard canSend, let text = draft.popFirstNonEmpty() else { return }
    model.send(text)
  }
}

private extension String {
  /// 取首段非空文本并清空原串（发送后清输入框）。
  mutating func popFirstNonEmpty() -> String? {
    let text = trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    self = ""
    return text
  }
}

/// 消息气泡：user 右侧 surface-emphasis、assistant 左侧裸排（Grok 风，AI 输出
/// 无容器）；文本全量渲染，工具块单行摘要；占位（sending/failed）带状态，
/// failed 点按重发。
struct MessageBubble: View {
  let message: UiMessage
  let onRetry: (String) -> Void

  var body: some View {
    VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
      ForEach(Array(message.parts.enumerated()), id: \.offset) { _, part in
        switch part {
        case .reasoning(let thinking):
          // 05 票：思考块最小渲染（弱化小字；折叠卡完整 UI 属 iOS 聊天页欠账）
          Text(thinking.text)
            .font(.caption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .text(let text):
          if message.role == .user {
            Text(text)
              .textSelection(.enabled)
              .foregroundStyle(Theme.textPrimary)
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
              .background(Theme.surfaceEmphasis)
              .clipShape(RoundedRectangle(cornerRadius: Theme.userBubbleRadius))
          } else {
            Text(text)
              .textSelection(.enabled)
              .foregroundStyle(Theme.textSecondary)
          }
        case .tool(let call):
          ToolLine(call: call)
        }
      }
      if message.sendState == .sending {
        Label("发送中", systemImage: "clock")
          .font(.caption2)
          .foregroundStyle(Theme.textTertiary)
      }
      if message.sendState == .failed, case .text(let text)? = message.parts.first {
        Button {
          onRetry(text)
        } label: {
          Label("发送失败，点此重试", systemImage: "exclamationmark.triangle")
            .font(.caption2)
            .foregroundStyle(Theme.stateErr)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
  }
}

/// 工具块单行：⚙ name · summary（结果 ok 勾、未回填转圈）。
struct ToolLine: View {
  let call: ToolCall

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: "gearshape")
        .font(.caption2)
      Text(call.name)
        .font(.caption)
        .fontWeight(.medium)
      if !call.summary.isEmpty {
        Text(call.summary)
          .font(.caption)
          .foregroundStyle(Theme.textSecondary)
          .lineLimit(1)
      }
      if let result = call.result {
        Image(systemName: result.ok ? "checkmark" : "xmark")
          .font(.caption2)
          .foregroundStyle(result.ok ? Theme.stateOk : Theme.stateErr)
      } else {
        ProgressView()
          .controlSize(.mini)
          .tint(Theme.tint)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .background(Theme.surfaceRow, in: RoundedRectangle(cornerRadius: Theme.toolClusterRadius))
  }
}

/// 确认卡（IA ⑦ 最小版 + 07 票来源分流）：屏幕原文 + 选项按钮（选项来自服务端
/// prompt 事件）。zcode 只通知变体（05 票）：options 恒空、标题/尾行按来源。
struct PromptCard: View {
  let prompt: Prompt
  let isZcode: Bool
  let onAnswer: (PromptOption) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(
        isZcode ? "ZCode 在等桌面确认" : "Claude 在等你确认",
        systemImage: "exclamationmark.bubble"
      )
      .font(.subheadline)
      .fontWeight(.semibold)
      .foregroundStyle(Theme.stateWarn)
      if !prompt.screen.isEmpty {
        Text(prompt.screen)
          .font(.caption)
          .foregroundStyle(Theme.textSecondary)
          .lineLimit(6)
      }
      if !prompt.options.isEmpty {
        FlowButtons(options: prompt.options, onAnswer: onAnswer)
      } else if isZcode {
        Text("手机不能代答 · 放行/拒绝请在 Mac 桌面完成")
          .font(.caption2)
          .foregroundStyle(Theme.textTertiary)
      }
    }
    .padding(12)
    .background(Theme.surfaceRow, in: RoundedRectangle(cornerRadius: Theme.toolClusterRadius))
    .overlay(
      RoundedRectangle(cornerRadius: Theme.toolClusterRadius)
        .strokeBorder(Theme.stateWarn.opacity(0.4))
    )
    .padding(.horizontal, 12)
  }
}

/// 选项按钮的简易换行布局（Layout 精确流式排布待后续票）。
struct FlowButtons: View {
  let options: [PromptOption]
  let onAnswer: (PromptOption) -> Void

  var body: some View {
    let columns = [GridItem(.adaptive(minimum: 140), spacing: 8)]
    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
      ForEach(Array(options.enumerated()), id: \.offset) { _, option in
        Button {
          onAnswer(option)
        } label: {
          Text(option.label)
            .font(.footnote)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(Theme.tint)
      }
    }
  }
}
