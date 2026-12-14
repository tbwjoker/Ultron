#if os(iOS)
import UIKit

/// 重签安装后，个别设备会持续给本应用 20/20 的窗口安全区（应为 62/34），顶栏压进状态栏。
/// 空白页面同样如此，换 Bundle ID 则正常，因此只能在应用侧补足。
/// 只在窗口顶部安全区小于状态栏高度时生效；系统给值正常时什么也不做。
enum SafeAreaRepair {
    /// 根控制器和被弹出的面板各自需要追加的上下安全区。
    static func additionalInsets(
        window: (top: CGFloat, bottom: CGFloat),
        statusBarHeight: CGFloat,
        topInWindow: CGFloat,
        bottomGap: CGFloat
    ) -> (top: CGFloat, bottom: CGFloat) {
        // 44 以上是刘海或灵动岛机型；横屏隐藏状态栏时高度为 0，同样跳过。
        guard statusBarHeight >= 44, window.top < statusBarHeight - 0.5 else { return (0, 0) }

        // 灵动岛机型的安全区比状态栏高 8pt。面板顶边低于屏幕顶时只需让开状态栏。
        let requiredTop = topInWindow < 1
            ? statusBarHeight + (statusBarHeight >= 50 ? 8 : 0)
            : max(0, statusBarHeight - topInWindow)
        let requiredBottom: CGFloat = bottomGap < 1 ? 34 : 0

        // 系统已经给到的部分按窗口值推算，不读 view.safeAreaInsets，避免自己追加的值回灌成循环布局。
        return (
            max(0, requiredTop - max(0, window.top - topInWindow)),
            max(0, requiredBottom - max(0, window.bottom - bottomGap))
        )
    }

    @MainActor static func install() {
        _ = swizzleOnce
    }

    @MainActor private static let swizzleOnce: Void = {
        guard
            let original = class_getInstanceMethod(UIViewController.self, #selector(UIViewController.viewDidLayoutSubviews)),
            let replacement = class_getInstanceMethod(UIViewController.self, #selector(UIViewController.ultron_viewDidLayoutSubviews))
        else { return }
        method_exchangeImplementations(original, replacement)
    }()
}

private extension UIViewController {
    @objc func ultron_viewDidLayoutSubviews() {
        ultron_viewDidLayoutSubviews() // 交换后调用的是系统原实现

        // 只处理根控制器和弹出的面板，子控制器会从它们继承安全区。
        guard parent == nil, UIDevice.current.userInterfaceIdiom == .phone,
              let window = viewIfLoaded?.window, window.windowLevel == .normal,
              let statusBar = window.windowScene?.statusBarManager
        else { return }

        let frame = view.convert(view.bounds, to: window)
        let extra = SafeAreaRepair.additionalInsets(
            window: (window.safeAreaInsets.top, window.safeAreaInsets.bottom),
            statusBarHeight: statusBar.statusBarFrame.height,
            topInWindow: frame.minY,
            bottomGap: window.bounds.maxY - frame.maxY
        )
        let wanted = UIEdgeInsets(top: extra.top, left: 0, bottom: extra.bottom, right: 0)

        // 只改自己设过的值，系统正常时不碰 additionalSafeAreaInsets。
        let applied = (objc_getAssociatedObject(self, &appliedInsetsKey) as? NSValue)?.uiEdgeInsetsValue ?? .zero
        guard applied != wanted else { return }
        objc_setAssociatedObject(self, &appliedInsetsKey, NSValue(uiEdgeInsets: wanted), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        additionalSafeAreaInsets = wanted
    }
}

@MainActor private var appliedInsetsKey: UInt8 = 0
#endif
