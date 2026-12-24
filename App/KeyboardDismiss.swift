import SwiftUI

/// 底栏与键盘的相处规则（纯逻辑，单测覆盖）。
///
/// 真机反馈（2026-12-24）：在「订阅源与网盘」点输入框后，
/// 键盘升起把浮动底栏顶到键盘上方悬着（底栏 overlay 按
/// 安全区定位，键盘占了底部安全区），且键盘没有收起入口，
/// 只能杀进程。修法：
/// 1. 键盘出现时底栏（和收起把手）直接收起，键盘落下再回来，
///    底栏永远只贴屏幕底部，不悬在键盘上方；
/// 2. 内容区为底栏留的底部留白同步去掉，输入框不被多顶一截；
/// 3. 全 App 输入框键盘上方加「完成」按钮，滚动视图可下滑
///    收键盘（见下方 UIKit 安装器），任何页面都能收。
enum KeyboardBarPolicy {
    /// 底栏是否应显示：播放全屏、iPad 侧栏外壳、键盘升起时都不显示。
    static func shouldShowBottomBar(keyboardVisible: Bool,
                                    playerActive: Bool,
                                    usePadShell: Bool) -> Bool {
        !keyboardVisible && !playerActive && !usePadShell
    }

    /// 内容区底部留白：键盘升起时底栏不在场，留白归零，
    /// 否则输入框会被留白 + 键盘双重顶高。
    static func bottomClearance(keyboardVisible: Bool,
                                playerActive: Bool,
                                usePadShell: Bool,
                                tabBarHidden: Bool) -> CGFloat {
        if playerActive || keyboardVisible { return 0 }
        if usePadShell { return 18 }
        return tabBarHidden ? 14 : 68
    }
}

extension View {
    /// 跟踪键盘升起/落下（iOS）；其他平台无软键盘，原样返回。
    func museTrackKeyboard(visible: Binding<Bool>) -> some View {
        #if os(iOS)
        return AnyView(
            self
                .onReceive(NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillShowNotification)) { _ in
                    withAnimation(.easeOut(duration: 0.25)) {
                        visible.wrappedValue = true
                    }
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillHideNotification)) { _ in
                    withAnimation(.easeOut(duration: 0.25)) {
                        visible.wrappedValue = false
                    }
                })
        #else
        return AnyView(self)
        #endif
    }

    /// 底栏钉在屏幕底部：不随键盘安全区上移。
    /// （键盘升起时底栏已收起，这是双保险，防状态切换
    /// 的一帧里底栏被键盘顶到半空。）
    func museAnchoredToScreenBottom() -> some View {
        #if os(iOS)
        return AnyView(self.ignoresSafeArea(.keyboard, edges: .bottom))
        #else
        return AnyView(self)
        #endif
    }
}

#if os(iOS)
import UIKit

/// 「完成」按钮的动作持有者（单例常驻，按钮 target 不悬空）。
private final class KeyboardDoneAction: NSObject {
    static let shared = KeyboardDoneAction()

    @objc func done() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
    }
}

/// 我们装的键盘工具栏标记类：已装过的不重复装，
/// 别人（系统/页面自己）装的 accessory 不覆盖。
private final class MuseKeyboardToolbar: UIToolbar {}

/// 挂在根视图背景里：巡检窗口视图树，给所有输入框装
/// 键盘上方「完成」按钮，给所有滚动视图开下滑收键盘。
/// 输入框有 41 处、还分布在各 sheet 里，逐个改 SwiftUI
/// 容易漏；UIKit 层统一装，一处覆盖全部（同 SwipeBack 做法）。
private final class KeyboardDismissInstallerViewController: UIViewController {
    private var timer: Timer?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        installAll()
        for delay in [0.1, 0.4, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.installAll()
            }
        }
        timer?.invalidate()
        // 新页面/sheet 里的输入框出现后很快被装上；
        // 遍历只是读视图树，2 秒一次开销可忽略。
        timer = Timer.scheduledTimer(withTimeInterval: 2.0,
                                     repeats: true) { [weak self] _ in
            self?.installAll()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
    }

    func installAll() {
        guard let window = view.window else { return }
        Self.walk(window)
    }

    private static func walk(_ view: UIView) {
        if let field = view as? UITextField {
            installAccessory(on: field)
        } else if let textView = view as? UITextView {
            installAccessory(on: textView)
        } else if let scroll = view as? UIScrollView,
                  scroll.keyboardDismissMode == .none {
            // 下滑滚动时键盘跟手收起（系统相册/信息同款）。
            scroll.keyboardDismissMode = .interactive
        }
        for subview in view.subviews {
            walk(subview)
        }
    }

    private static func installAccessory(on responder: UIResponder) {
        let current: UIView?
        if let field = responder as? UITextField {
            current = field.inputAccessoryView
        } else if let textView = responder as? UITextView {
            current = textView.inputAccessoryView
        } else {
            return
        }
        // 已装我们的、或页面自己有 accessory 的，都不动。
        guard current == nil else { return }

        let toolbar = MuseKeyboardToolbar(
            frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        toolbar.barStyle = .default
        let flexible = UIBarButtonItem(
            barButtonSystemItem: .flexibleSpace,
            target: nil, action: nil)
        let done = UIBarButtonItem(
            title: "完成", style: .done,
            target: KeyboardDoneAction.shared,
            action: #selector(KeyboardDoneAction.done))
        toolbar.items = [flexible, done]
        toolbar.sizeToFit()

        if let field = responder as? UITextField {
            field.inputAccessoryView = toolbar
            if field.isFirstResponder { field.reloadInputViews() }
        } else if let textView = responder as? UITextView {
            textView.inputAccessoryView = toolbar
            if textView.isFirstResponder { textView.reloadInputViews() }
        }
    }
}

struct KeyboardDismissEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        KeyboardDismissInstallerViewController()
    }

    func updateUIViewController(_ viewController: UIViewController,
                                context: Context) {
        DispatchQueue.main.async {
            (viewController as? KeyboardDismissInstallerViewController)?
                .installAll()
        }
    }
}
#else
/// macOS / tvOS 没有软键盘收起问题，占位为空视图。
struct KeyboardDismissEnabler: View {
    var body: some View { EmptyView() }
}
#endif
