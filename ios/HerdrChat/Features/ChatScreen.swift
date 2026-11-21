import SwiftUI
import HerdrChatClient

/// 会话页（IA ⑥ 最小闭环）：快照+流式+发送+打断+确认卡。工具簇折叠成单行
/// （簇展开待后续票）；「加载更早」（History 分页）同样待后续票。
struct ChatScreen: View {
  @Environment(AppModel.self) private var model
  let terminal: String
  @State private var draft = ""
  @FocusState private var inputFocused: Bool

  var body: some View {
    VStack(spacing: 0) {
      messageList
      bottomBar
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { stateChip }
      ToolbarItem(placement: .topBarTrailing) { interruptButton }
    }
    .onAppear { model.openChat(terminal: terminal) }
    .onDisappear { model.closeChat() }
  }

  private var title: String {
    model.currentAgent?.title ?? terminal
  }

  private var stateChip: some View {
    Text(agentStateLabel)
      .font(.caption)
      .foregroundStyle(AgentRow.dotColor(model.currentAgent?.state))
  }

  private var agentStateLabel: String {
    model.currentAgent?.state?.label ?? "—"
  }

  private var interruptButton: some View {
    Button {
      model.interrupt()
    } label: {
      Image(systemName: "hand.raise")
    }
    .disabled(model.currentAgent?.state != .working)
  }

  private var messageList: some View {
    ScrollView {
      LazyVStack(spacing: 8) {
        if model.store.loading {
          ProgressView("打开会话…")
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
        PromptCard(prompt: prompt) { option in
          model.answer(option)
        }
      }
      HStack(spacing: 8) {
        TextField("发一句话给 Claude…", text: $draft, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(1...4)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(.fill.tertiary, in: Capsule())
          .focused($inputFocused)
          .onSubmit(send)
        Button(action: send) {
          Image(systemName: "arrow.up.circle.fill")
            .font(.title2)
        }
        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
    .background(.bar)
  }

  private func send() {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    draft = ""
    model.send(text)
  }
}

/// 消息气泡：user 右侧着色、assistant 左侧；文本全量渲染，工具块单行摘要；
/// 占位（sending/failed）带状态，failed 点按重发。
struct MessageBubble: View {
  let message: UiMessage
  let onRetry: (String) -> Void

  var body: some View {
    VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
      ForEach(Array(message.parts.enumerated()), id: \.offset) { _, part in
        switch part {
        case .text(let text):
          Text(text)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
              message.role == .user ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
        case .tool(let call):
          ToolLine(call: call)
        }
      }
      if message.sendState == .sending {
        Label("发送中", systemImage: "clock")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
      if message.sendState == .failed, case .text(let text)? = message.parts.first {
        Button {
          onRetry(text)
        } label: {
          Label("发送失败，点此重试", systemImage: "exclamationmark.triangle")
            .font(.caption2)
            .foregroundStyle(.red)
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
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      if let result = call.result {
        Image(systemName: result.ok ? "checkmark" : "xmark")
          .font(.caption2)
          .foregroundStyle(result.ok ? .green : .red)
      } else {
        ProgressView()
          .controlSize(.mini)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8))
  }
}

/// 确认卡（IA ⑦ 最小版）：屏幕原文 + 选项按钮（选项来自服务端 prompt 事件）。
struct PromptCard: View {
  let prompt: Prompt
  let onAnswer: (PromptOption) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("Claude 在等你确认", systemImage: "exclamationmark.bubble")
        .font(.subheadline)
        .fontWeight(.semibold)
        .foregroundStyle(.orange)
      if !prompt.screen.isEmpty {
        Text(prompt.screen)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(6)
      }
      FlowButtons(options: prompt.options, onAnswer: onAnswer)
    }
    .padding(12)
    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.4))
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
      }
    }
  }
}
