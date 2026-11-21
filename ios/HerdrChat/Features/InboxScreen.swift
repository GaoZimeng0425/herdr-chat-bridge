import SwiftUI
import HerdrChatClient

/// Inbox（IA ②）：状态分组列表（需要你→置顶→回复中→空闲→完成折叠），
/// 完成组默认折叠。点行进会话页。
struct InboxScreen: View {
  @Environment(AppModel.self) private var model
  @State private var doneExpanded = false

  var body: some View {
    NavigationStack {
      List {
        let groups = InboxGrouping.groups(agents: model.store.agents)
        if groups.isEmpty {
          statePlaceholder
        }
        ForEach(groups, id: \.group) { section in
          let collapsed = section.group.collapsedByDefault && !doneExpanded
          Section {
            if !collapsed {
              ForEach(section.agents) { agent in
                NavigationLink(value: agent.terminal) {
                  AgentRow(agent: agent)
                }
              }
            }
          } header: {
            Button {
              if section.group == .done { doneExpanded.toggle() }
            } label: {
              HStack {
                Text(section.group.rawValue)
                if section.group == .done {
                  Image(systemName: doneExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption2)
                }
              }
            }
            .buttonStyle(.plain)
          }
        }
      }
      .navigationTitle("Inbox")
      .navigationDestination(for: String.self) { terminal in
        ChatScreen(terminal: terminal)
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { connexionBadge }
      }
    }
  }

  private var statePlaceholder: some View {
    ContentUnavailableView {
      Label(model.state == .ready ? "还没有 agent" : "连接中…", systemImage: "antenna.radiowaves.left.and.right")
    } description: {
      Text("Mac 侧 Herdr 里跑起 Claude Code 后会出现在这里")
    }
  }

  private var connexionBadge: some View {
    HStack(spacing: 4) {
      Circle()
        .fill(model.state == .ready ? Color.green : Color.orange)
        .frame(width: 8, height: 8)
      Text(model.state == .ready ? "已连接" : "连接中")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }
}

/// 列表行：状态点 + 标题 + where/turn 副行 + 徽章（helpers/index）。
struct AgentRow: View {
  let agent: Agent

  var body: some View {
    HStack(spacing: 10) {
      Circle()
        .fill(Self.dotColor(agent.state))
        .frame(width: 9, height: 9)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          if agent.state == .blocked {
            Image(systemName: "exclamationmark.circle.fill")
              .foregroundStyle(.orange)
              .font(.footnote)
          }
          Text(agent.title.isEmpty ? agent.terminal : agent.title)
            .lineLimit(1)
          if agent.index != nil {
            Text(agent.index!)
              .font(.caption2)
              .padding(.horizontal, 5)
              .padding(.vertical, 1)
              .background(.fill.tertiary, in: Capsule())
          }
          if agent.helpers > 0 {
            Text("\(agent.helpers) helpers")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        }
        if !agent.where_.isEmpty || agent.turn > 0 {
          Text([agent.where_.isEmpty ? nil : agent.where_, agent.turn > 0 ? "turn \(agent.turn)" : nil]
            .compactMap { $0 }.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  static func dotColor(_ state: AgentState?) -> Color {
    switch state {
    case .blocked: .orange
    case .working: .blue
    case .done: .green
    case .error: .red
    case .idle, nil: .gray
    }
  }
}

#Preview {
  InboxScreen().environment(AppModel(defaults: .standard))
}
