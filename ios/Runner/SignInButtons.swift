import AuthenticationServices
import Flutter
import GoogleSignIn
import UIKit

final class SignInButtonsFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
    }

    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        MainActor.assumeIsolated {
            SignInButtons(frame: frame, id: viewId, messenger: messenger)
        }
    }
}

// Keep the SDKs in charge of their artwork, labels, accessibility and press states.
@MainActor private final class SignInButtons: UIView, @preconcurrency FlutterPlatformView {
    private let apple = ASAuthorizationAppleIDButton(
        authorizationButtonType: .signIn,
        authorizationButtonStyle: .whiteOutline
    )
    private let google = GIDSignInButton(frame: .zero)
    private let channel: FlutterMethodChannel
    private var wideMinimum: CGFloat = 0

    init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "stow/sign-in/\(id)", binaryMessenger: messenger)
        super.init(frame: frame)
        apple.cornerRadius = 5
        google.colorScheme = .light
        google.style = .wide
        wideMinimum = google.sizeThatFits(.zero).width
        for button in [apple as UIControl, google] {
            button.isEnabled = false
            button.addTarget(self, action: #selector(selected(_:)), for: .touchUpInside)
            addSubview(button)
        }
        channel.setMethodCallHandler { [weak self] call, result in
            guard call.method == "setEnabled", let enabled = call.arguments as? Bool else {
                result(FlutterMethodNotImplemented)
                return
            }
            MainActor.assumeIsolated {
                self?.apple.isEnabled = enabled
                self?.google.isEnabled = enabled
            }
            result(nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { channel.setMethodCallHandler(nil) }

    func view() -> UIView { self }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty else { return }
        // GoogleSignIn 9.2 draws its face 4 pt inside its 48 pt control.
        // Align the visible edges while keeping both native touch targets intact.
        google.style = bounds.width >= wideMinimum ? .wide : .standard
        let height = google.sizeThatFits(bounds.size).height
        apple.frame = CGRect(x: 4, y: 0, width: max(0, bounds.width - 8), height: height)
        google.frame = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
    }

    @objc private func selected(_ sender: UIControl) {
        guard sender.isEnabled, window != nil else { return }
        channel.invokeMethod("select", arguments: sender === apple ? "apple" : "google")
    }
}
