import Flutter
import UIKit

@main
@MainActor @objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    let bridge = StowBridge()

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with:engineBridge.pluginRegistry)
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin:"Stow") {
            bridge.install(registrar)
        }
    }
}
