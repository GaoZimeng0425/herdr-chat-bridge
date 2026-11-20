import SwiftUI

/// 骨架占位：接上 BridgeClient 后这里显示 agent 列表（title / where / 状态点）。
struct AgentListScreen: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "未连接 bridge",
                systemImage: "antenna.radiowaves.left.and.right.slash",
                description: Text("配置 ws 地址与 token 后显示 Herdr 里的 agent")
            )
            .navigationTitle("Herdr Chat")
        }
    }
}

#Preview {
    AgentListScreen()
}
