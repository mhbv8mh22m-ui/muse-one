import SwiftUI

/// 全屏滑动返回判定（纯逻辑，可单测）：任意位置向右滑
/// 都能返回，不必够左边缘；左边缘仍走系统跟手返回。
enum FullSwipeBackLogic {
    /// 左边缘宽度：这段归系统 interactivePop 跟手返回，
    /// 全屏手势不插手，避免一次滑动退两页。
    static let edgeWidth = 32.0

    static func isEdgeStart(x: Double) -> Bool {
        x <= edgeWidth
    }

    /// 起手判定：能返回、明显向右、横向压过竖向才开始，
    /// 上下滚动和左滑（助手/删除）都不触发。
    static func shouldBegin(velocityX: Double,
                            velocityY: Double,
                            canGoBack: Bool) -> Bool {
        canGoBack && velocityX > 60
            && velocityX > abs(velocityY) * 1.5
    }

    /// 松手判定：滑过 90pt，或短滑但甩得快，都返回；
    /// 滑太短/方向不对就当没滑，页面不动。
    static func shouldPop(translationX: Double,
                          translationY: Double,
                          velocityX: Double) -> Bool {
        let horizontal = translationX > abs(translationY) * 1.5
        return horizontal
            && (translationX > 90
                || (translationX > 44 && velocityX > 800))
    }
}

/// 边缘滑动返回：不用点返回键，从屏幕左边缘向右滑即可返回上一页。
///
/// SwiftUI 的 NavigationStack 底层是 UINavigationController，原生就带
/// interactivePopGestureRecognizer（左边缘滑动返回）。但只要导航栏被
/// 自定义/隐藏、或系统在某些状态下把手势关掉，这个手势就会失效。
/// 这里显式把每个导航栈的手势重新打开并接管 delegate：
/// 栈里有上一页（viewControllers > 1）时允许滑动返回，
/// 在根页面时不触发，避免和页面自身的横向滚动打架。
/// 自定义底栏只是 overlay，不影响左边缘手势。
#if os(iOS)
import UIKit

private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var navigationController: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        (navigationController?.viewControllers.count ?? 0) > 1
    }
}

private var swipeBackDelegateKey: UInt8 = 0

extension UINavigationController {
    fileprivate func enableEdgeSwipeBack() {
        guard let gesture = interactivePopGestureRecognizer else { return }
        gesture.isEnabled = true
        // delegate 是 weak 引用，用 associated object 把它留住。
        let delegate: SwipeBackDelegate
        if let existing = objc_getAssociatedObject(self, &swipeBackDelegateKey)
            as? SwipeBackDelegate {
            delegate = existing
        } else {
            delegate = SwipeBackDelegate()
            objc_setAssociatedObject(self, &swipeBackDelegateKey, delegate,
                                     .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        delegate.navigationController = self
        gesture.delegate = delegate
    }
}

/// 全屏滑动返回：屏幕任意位置（左边缘除外，那里是系统
/// 跟手返回）向右滑过门槛，松手返回上一页；弹窗/表单
/// 则关闭。返回键照常保留，两种方式都能退。
/// 不抢手势的地方：横滑海报行（还能往回滑时）、滑杆/
/// 开关/分段/输入框、网页、底部进度条与底栏一带。
private final class FullSwipeBackHandler: NSObject,
    UIGestureRecognizerDelegate {
    weak var viewController: UIViewController?

    private var canGoBack: Bool {
        guard let viewController else { return false }
        if let navigation = viewController
            as? UINavigationController,
           navigation.viewControllers.count > 1 {
            return true
        }
        return viewController.presentingViewController != nil
    }

    @objc func handle(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended, canGoBack,
              let view = pan.view else { return }
        let translation = pan.translation(in: view)
        let velocity = pan.velocity(in: view)
        guard FullSwipeBackLogic.shouldPop(
            translationX: Double(translation.x),
            translationY: Double(translation.y),
            velocityX: Double(velocity.x)) else { return }
        if let navigation = viewController
            as? UINavigationController,
           navigation.viewControllers.count > 1 {
            navigation.popViewController(animated: true)
        } else {
            viewController?.dismiss(animated: true)
        }
    }

    func gestureRecognizerShouldBegin(
        _ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer
            as? UIPanGestureRecognizer,
              let view = pan.view else { return false }
        let velocity = pan.velocity(in: view)
        return FullSwipeBackLogic.shouldBegin(
            velocityX: Double(velocity.x),
            velocityY: Double(velocity.y),
            canGoBack: canGoBack)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch) -> Bool {
        guard canGoBack, let view = gestureRecognizer.view
        else { return false }
        let point = touch.location(in: view)
        // 左边缘归系统跟手返回；底部一带是进度条/底栏。
        if FullSwipeBackLogic.isEdgeStart(x: Double(point.x)) {
            return false
        }
        if point.y > view.bounds.height - 96 { return false }
        var hit = touch.view
        while let current = hit {
            if current is UISlider || current is UISwitch
                || current is UISegmentedControl
                || current is UITextField
                || current is UITextView {
                return false
            }
            // 横滑行还能往回滑时，先让行自己滑；滑到头
            // 再右滑才返回上一页。
            if let scroll = current as? UIScrollView,
               scroll.contentSize.width
                   > scroll.bounds.width + 1,
               scroll.contentOffset.x > 1 {
                return false
            }
            if String(describing: type(of: current))
                .contains("WKWebView") {
                return false
            }
            hit = current.superview
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith
            otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // 与上下滚动并行识别：竖滑时本手势不起步，
        // 横滑返回时滚动不被卡死。
        true
    }
}

private var fullSwipeBackHandlerKey: UInt8 = 0

extension UIViewController {
    fileprivate func enableFullSwipeBack() {
        let name = "museFullSwipeBack"
        guard !(view.gestureRecognizers ?? [])
            .contains(where: { $0.name == name }) else { return }
        let handler: FullSwipeBackHandler
        if let existing = objc_getAssociatedObject(
            self, &fullSwipeBackHandlerKey)
            as? FullSwipeBackHandler {
            handler = existing
        } else {
            handler = FullSwipeBackHandler()
            objc_setAssociatedObject(
                self, &fullSwipeBackHandlerKey, handler,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        handler.viewController = self
        let pan = UIPanGestureRecognizer(
            target: handler,
            action: #selector(FullSwipeBackHandler.handle(_:)))
        pan.name = name
        pan.delegate = handler
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        view.addGestureRecognizer(pan)
    }

    fileprivate var containsNavigationController: Bool {
        if self is UINavigationController { return true }
        return children.contains {
            $0.containsNavigationController
        }
    }
}

/// 挂在根视图背景里：遍历窗口里所有 UINavigationController
/// （每个底栏标签一个栈、以及 sheet 里弹出的栈），逐个打开滑动返回。
/// 标签页是懒创建的、sheet 也是后来弹出的，所以出现后延迟重试几次，
/// 并每 4 秒巡检一次，新出现的栈很快也会被启用。遍历很轻量。
private final class SwipeBackInstallerViewController: UIViewController {
    private var timer: Timer?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        enableAll()
        for delay in [0.1, 0.4, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.enableAll()
            }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            self?.enableAll()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
    }

    func enableAll() {
        guard let root = view.window?.rootViewController else { return }
        Self.walk(root)
    }

    private static func walk(_ viewController: UIViewController) {
        if let navigation = viewController as? UINavigationController {
            navigation.enableEdgeSwipeBack()
            navigation.enableFullSwipeBack()
        } else if viewController.presentingViewController != nil,
                  !(viewController is UIAlertController),
                  !viewController.containsNavigationController {
            // 弹窗/表单里没有导航栈时，右滑直接关闭；
            // 有导航栈的交给栈自己处理，不重复装。
            viewController.enableFullSwipeBack()
        }
        for child in viewController.children {
            walk(child)
        }
        if let presented = viewController.presentedViewController {
            walk(presented)
        }
    }
}

struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        SwipeBackInstallerViewController()
    }

    func updateUIViewController(_ viewController: UIViewController, context: Context) {
        // 切标签等引起根视图刷新时，顺手再启用一次（新栈可能刚创建）。
        DispatchQueue.main.async {
            (viewController as? SwipeBackInstallerViewController)?.enableAll()
        }
    }
}
#else
/// macOS / tvOS 没有边缘滑动返回（tvOS 用遥控器 Menu 键），占位为空视图。
struct SwipeBackEnabler: View {
    var body: some View { EmptyView() }
}
#endif
