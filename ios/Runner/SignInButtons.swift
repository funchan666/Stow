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
    private var appleRow = CGRect.zero

    init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "stow/sign-in/\(id)", binaryMessenger: messenger)
        super.init(frame: frame)
        apple.cornerRadius = 4
        google.colorScheme = .light
        google.style = .wide
        wideMinimum = google.sizeThatFits(.zero).width
        for button in [apple as UIControl, google] {
            button.addTarget(self, action: #selector(selected(_:)), for: .touchUpInside)
            addSubview(button)
        }
        setEnabled(false)
        channel.setMethodCallHandler { [weak self] call, result in
            guard call.method == "setEnabled", let enabled = call.arguments as? Bool else {
                result(FlutterMethodNotImplemented)
                return
            }
            MainActor.assumeIsolated {
                self?.setEnabled(enabled)
            }
            result(nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { channel.setMethodCallHandler(nil) }

    func view() -> UIView { self }

    private func setEnabled(_ enabled: Bool) {
        apple.isEnabled = enabled
        apple.alpha = enabled ? 1 : 0.4
        google.isEnabled = enabled
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty else { return }
        // Google anchors its logo and label to the leading edge. Center the
        // control at its natural width instead of stretching the empty end.
        google.style = bounds.width >= wideMinimum ? .wide : .standard
        let size = google.sizeThatFits(.zero)
        // GoogleSignIn 9.2 draws its face 4 pt inside its 48 pt control.
        let inset: CGFloat = 4
        let width = max(140 + 2 * inset, size.width)
        appleRow = CGRect(x: bounds.midX - width / 2, y: bounds.minY, width: width, height: size.height)
        apple.frame = appleRow.insetBy(dx: inset, dy: inset)
        google.frame = appleRow.offsetBy(dx: 0, dy: bounds.height - size.height)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Keep Apple's full 48 pt target even though its visible face is 40 pt.
        let hit = super.hitTest(point, with: event)
        if hit === self && apple.isEnabled && appleRow.contains(point) { return apple }
        return hit
    }

    @objc private func selected(_ sender: UIControl) {
        guard sender.isEnabled, window != nil else { return }
        channel.invokeMethod("select", arguments: sender === apple ? "apple" : "google")
    }
}
