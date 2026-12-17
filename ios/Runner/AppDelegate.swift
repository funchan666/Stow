import Flutter
import UIKit

@main
@MainActor @objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    let bridge = StowBridge()

    override func application(_ application: UIApplication,
                              didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Checkout.startAtLaunch()
        return super.application(application, didFinishLaunchingWithOptions: options)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with:engineBridge.pluginRegistry)
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin:"Stow") {
            bridge.install(registrar)
        }
    }
}
