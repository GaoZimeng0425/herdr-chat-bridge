// herdr-chat-bridge 的 opencode 插件：服务端那一半，什么都不做。
//
// opencode 的服务端（本机后台服务）与界面扫的是同一个目录（配置目录下的 plugins/）。目录里有服务端入口（index.* / server.*）
// 它才把这个目录当插件正常加载；只有界面入口（tui.js）的目录，它会记一条「找不到入口」的加载失败。所以带上这个空壳。
// 真正干活的是同目录的 tui.js：向 HerdrChatBridge 报这个终端里现在是哪条 opencode 会话。
//
// 这里不订阅任何事件、不登记任何钩子、不往任何地方写：装上前后 opencode 的服务端行为完全一样。
export default { id: "herdr-chat-bridge", setup() {} };
