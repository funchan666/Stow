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
        authorizationButtonStyle: .black
    )
    private let googleRow = UIView()
    private let google = GIDSignInButton(frame: .zero)
    private let channel: FlutterMethodChannel
    private let radius: CGFloat = 16
    private var wideSize = CGSize.zero

    init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "stow/sign-in/\(id)", binaryMessenger: messenger)
        super.init(frame: frame)
        apple.cornerRadius = radius
        addSubview(apple)
        googleRow.clipsToBounds = true
        googleRow.backgroundColor = .white
        googleRow.layer.borderColor = UIColor(red: 0.70, green: 0.77, blue: 0.85, alpha: 1).cgColor
        addSubview(googleRow)
        google.colorScheme = .light
        google.style = .wide
        wideSize = google.sizeThatFits(.zero)
        googleRow.addSubview(google)
        for button in [apple as UIControl, google] {
            button.addTarget(self, action: #selector(selected(_:)), for: .touchUpInside)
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
        google.isEnabled = enabled
        apple.alpha = enabled ? 1 : 0.55
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = (bounds.height - 12) / 2
        guard height > 0, bounds.width > 0 else { return }
        apple.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)

        // GoogleSignIn 9.2 fixes the control at 48 pt with a 4 pt shadow
        // margin. Scale the entire row uniformly, keeping the SDK's own
        // frame untransformed when it updates its press and disabled states.
        let inset: CGFloat = 4
        let faceHeight = wideSize.height - 2 * inset
        let scale = height / faceHeight
        googleRow.bounds = CGRect(x: 0, y: 0, width: bounds.width / scale, height: faceHeight)
        googleRow.center = CGPoint(x: bounds.midX, y: bounds.maxY - height / 2)
        googleRow.transform = CGAffineTransform(scaleX: scale, y: scale)
        googleRow.layer.cornerRadius = radius / scale
        googleRow.layer.borderWidth = 1 / scale

        // Both the SDK icon and title use fixed leading coordinates. Center
        // their coordinate space while leaving the full control tappable.
        let frame = googleRow.bounds.insetBy(dx: -inset, dy: -inset)
        google.style = frame.width >= wideSize.width ? .wide : .standard
        let naturalWidth = google.sizeThatFits(.zero).width
        google.frame = frame
        // The visible mark starts about 8 pt closer to the leading edge
        // than the label ends to the trailing edge in the SDK's natural size.
        google.bounds.origin.x = (naturalWidth - frame.width) / 2 - 4
        google.contentScaleFactor = max(1, traitCollection.displayScale) * scale
        google.setNeedsDisplay()
    }

    @objc private func selected(_ sender: UIControl) {
        guard sender.isEnabled, window != nil else { return }
        channel.invokeMethod("select", arguments: sender === apple ? "apple" : "google")
    }
}
