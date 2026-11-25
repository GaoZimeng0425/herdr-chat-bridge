#if os(macOS)
import Foundation
import ServiceManagement

/// 开机自启（SMAppService 登录项，macOS 13+）——替代原方案④的手写 launchd plist。
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[HerdrChatBridge] 登录项设置失败: \(error)")
        }
    }
}
#endif
