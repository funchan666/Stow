import Flutter
import UIKit

@MainActor private var bridge: StowBridge? { (UIApplication.shared.delegate as? AppDelegate)?.bridge }

@MainActor class SceneDelegate: FlutterSceneDelegate {
    private weak var lastContext: UIOpenURLContext?

    private func receive(_ contexts: Set<UIOpenURLContext>) {
        guard let account = bridge?.account else { return }
        if let window { account.window = window }
        for context in contexts where context !== lastContext {
            lastContext = context
            account.url(context.url)
        }
    }

    override func scene(_ scene: UIScene,willConnectTo session: UISceneSession,options options: UIScene.ConnectionOptions) {
        super.scene(scene,willConnectTo:session,options:options)
        receive(options.urlContexts)
    }

    override func scene(_ scene: UIScene,openURLContexts contexts: Set<UIOpenURLContext>) {
        receive(contexts)
    }

    override func sceneDidBecomeActive(_ scene: UIScene) {
        super.sceneDidBecomeActive(scene)
        if let window { bridge?.account.window = window }
        bridge?.deliverLink()
        bridge?.account.desk?.ads.preloadInterstitial()
        Task { @MainActor in
            await bridge?.account.revokeIfNeeded()
            if let session = bridge?.account.desk, session.online {
                await session.billing.recover()
                session.changed()
            }
        }
    }

    override func sceneDidEnterBackground(_ scene: UIScene) {
        super.sceneDidEnterBackground(scene)
        if bridge?.account.window?.windowScene === scene {
            bridge?.account.desk?.ads.finishLaunch("backgrounded")
        }
    }
}

final class StowController: FlutterViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        bridge?.account.window = view.window
        bridge?.deliverLink()
        updateLayout()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayout()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateLayout()
    }
    private func updateLayout() {
        guard let window = viewIfLoaded?.window else { return }
        bridge?.account.window = window
        var regions = [[Double]]()
        var preference = "none"
        #if STOW_SDK_27_1
        if #available(iOS 27.1, *) {
            for zone in view.reservedRegions(kind:.division) + view.reservedRegions(kind:.occlusion) where zone.isActive {
                let rect = zone.frame.intersection(view.bounds)
                if !rect.isNull {
                    regions.append([Double(rect.minX),Double(rect.minY),Double(rect.maxX),Double(rect.maxY)])
                }
            }
            switch traitCollection.verticalBarEdge {
            case .leading: preference = "leading"
            case .trailing: preference = "trailing"
            default: break
            }
        }
        #endif
        bridge?.layout(["regions":regions,"edge":preference,"width":Double(view.bounds.width),"height":Double(view.bounds.height),
                        "left":Double(view.layoutMargins.left),"right":Double(view.layoutMargins.right)])
    }
}
