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

  /// 输入置灰防排队误解（04 票忙闸在服务端双保险）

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
      if model.store.prompt == nil, let error = model.store.promptError {
        // 卡已撤（多半别处先答了）：提示挂在卡外，后到的设备也看得见
        Text(error)
          .font(.caption)
          .foregroundStyle(Theme.stateWarn)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
      }
      // 有挂起确认（以服务端 prompt 为准，stateless-bridge 10）时确认卡盖住输入栏
      // （stateless-bridge 11 用户拍板）；草稿留在 @State，卡撤后原样回来
      if let prompt = model.store.prompt {
        PromptCard(
          prompt: prompt, error: model.store.promptError,
          onAnswer: { allow in model.answerPermission(requestId: prompt.requestId, allow: allow) },
          onAnswerQuestion: { responses in model.answerQuestion(requestId: prompt.requestId, responses) },
          onOption: { option in model.answerScreen(requestId: prompt.requestId, option: option) }
        )
      } else {
        composer
      }
    }
    .background(Theme.surfaceSheet)
  }

  private var composer: some View {
      HStack(spacing: 8) {
        TextField(placeholder, text: $draft, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(1...4)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(Theme.surfaceSheet, in: Capsule())
          .focused($inputFocused)
          .onSubmit(send)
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

  private var placeholder: String { "发一句话给 Claude…" }

  private var canSend: Bool {
    !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

/// 确认卡（stateless-bridge 10）：工具权限 = 工具名 + 说明 + 入参摘要 + 拒绝/批准，
/// 按 requestId 作答、撤卡等服务端 resolved；11：选择题见 ``QuestionCard``；
/// 本版答不了的类型只提示去 Mac。
struct PromptCard: View {
  let prompt: Prompt
  let error: String?
  let onAnswer: (Bool) -> Void
  let onAnswerQuestion: ([QuestionResponse]) -> Void
  let onOption: (Int) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      switch prompt.content {
      case .permission(let toolName, let summary, let description):
        header("Claude 想执行 \(toolName)")
        if !description.isEmpty {
          Text(description)
            .font(.subheadline)
            .foregroundStyle(Theme.textPrimary)
        }
        Text(summary)
          .font(.caption.monospaced())
          .foregroundStyle(Theme.textSecondary)
        if let error {
          Text(error)
            .font(.caption)
            .foregroundStyle(Theme.stateWarn)
        }
        HStack(spacing: 8) {
          choice("拒绝", color: Theme.textPrimary) { onAnswer(false) }
          choice("批准", color: Theme.tint) { onAnswer(true) }
        }
      case .question(let questions):
        QuestionCard(questions: questions, error: error, header: header("Claude 在问你"), onSubmit: onAnswerQuestion)
          .id(prompt.requestId)  // 草稿跟 requestId 走：换了一条确认就重来
      case .screen(let text, let options):
        ScreenChoiceBody(
          text: text, options: options, error: error, header: header("终端在等你选择"),
          choice: { label, index in choice(label, color: Theme.textPrimary) { onOption(index) } }
        )
      case .unsupported:
        header("Claude 在等你确认")
        Text("这类确认手机上还答不了 · 去 Mac 处理")
          .font(.caption)
          .foregroundStyle(Theme.textSecondary)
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

  private func header(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.bubble")
      .font(.subheadline)
      .fontWeight(.semibold)
      .foregroundStyle(Theme.stateWarn)
  }

  /// DESIGN confirm-panel：等宽两键，surfaceEmphasis 底圆角 14，批准字色 tint。
  private func choice(_ label: String, color: Color, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(label)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(color)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.surfaceEmphasis, in: RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
        .contentShape(RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
    }
    .buttonStyle(.plain)
  }
}

/// 读屏兜底卡正文（stateless-bridge 12）：屏幕原文（等宽、限高可滚、贴底）+ 竖排整宽选项；
/// 认不出选项只提示去 Mac。
private struct ScreenChoiceBody<Header: View, Choice: View>: View {
  let text: String
  let options: [String]
  let error: String?
  let header: Header
  let choice: (String, Int) -> Choice

  var body: some View {
    header
    ScrollView {
      Text(text)
        .font(.caption2.monospaced())
        .foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
    .frame(maxHeight: Theme.screenScrollMax)
    .defaultScrollAnchor(.bottom)
    if let error {
      Text(error)
        .font(.caption)
        .foregroundStyle(Theme.stateWarn)
    }
    if options.isEmpty {
      Text("认不出选项 · 去 Mac 处理")
        .font(.caption)
        .foregroundStyle(Theme.textSecondary)
    } else {
      ForEach(Array(options.enumerated()), id: \.offset) { index, label in
        choice(label, index)
      }
    }
  }
}
