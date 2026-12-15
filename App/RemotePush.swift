#if os(iOS)
import SwiftUI
import UIKit

/// 向苹果申请远程推送令牌。这里只负责拿到令牌并存下来，发送在服务器侧。
enum RemotePush {
    static let tokenKey = "app.zhaoxi.ultron.remotePush.token"
    static let errorKey = "app.zhaoxi.ultron.remotePush.error"
    static let changed = Notification.Name("app.zhaoxi.ultron.remotePush.changed")

    static var token: String? { UserDefaults.standard.string(forKey: tokenKey) }
    static var lastError: String? { UserDefaults.standard.string(forKey: errorKey) }

    static func record(token data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: tokenKey)
        UserDefaults.standard.removeObject(forKey: errorKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static func record(error: Error) {
        UserDefaults.standard.set(error.localizedDescription, forKey: errorKey)
        UserDefaults.standard.removeObject(forKey: tokenKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

final class PushAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 每次启动都申请一次：令牌可能变，苹果也建议这样做。
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        RemotePush.record(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        RemotePush.record(error: error)
    }
}

/// 设置里的一行：显示有没有拿到令牌，点一下复制。
struct RemotePushRow: View {
    let palette: UltronPalette
    @State private var token = RemotePush.token
    @State private var error = RemotePush.lastError
    @State private var copied = false

    private var subtitle: String {
        if copied { return "已复制设备令牌" }
        if let token { return "已向苹果注册，令牌 …\(token.suffix(6))，点一下复制" }
        if let error { return "未取得令牌：\(error)" }
        return "正在向苹果申请…"
    }

    var body: some View {
        Button {
            guard let token else { return }
            UIPasteboard.general.string = token
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(palette.ink)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text("远程推送")
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onReceive(NotificationCenter.default.publisher(for: RemotePush.changed)) { _ in
            token = RemotePush.token
            error = RemotePush.lastError
        }
    }
}
#endif
