import UIKit
import AppIntents

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        DashCastAppShortcuts.updateAppShortcutParameters()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Receiver", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = InstrumentDiagnosticWindow(windowScene: scene)
        window.rootViewController = CarPlayNavigationController(rootViewController: DashCastAutomationAccess.session.controllerForDisplay())
        window.makeKeyAndVisible(); self.window = window
        RuntimeDiagnostics.shared.record("系统物理按键诊断已启用：记录系统投递到应用窗口的按下/松开/取消与键码；文本编辑时跳过采集；不接管 Now Playing、蓝牙媒体键或电话。")
    }
    func sceneWillResignActive(_ scene: UIScene) {
        (window as? InstrumentDiagnosticWindow)?.resetPhysicalPressDiagnostics()
    }

}
