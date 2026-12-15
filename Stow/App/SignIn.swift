import SwiftUI
import AuthenticationServices
import GoogleSignIn

@Observable @MainActor final class SignIn {
    var desk: Desk?
    var busy = false
    var boot = true
    var notice: String?
    var canRestore = false
    var pending: String?
    @ObservationIgnored weak var window: UIWindow?
    private var attempt = UUID()
    private var lastLink: String?
    private var explicit = false

    var presenter: UIViewController? {
        var root = window?.rootViewController
        while let next = root?.presentedViewController { root = next }
        return root
    }
    func url(_ url: URL) {
        if GIDSignIn.sharedInstance.handle(url) { return }
        guard url.scheme == "stow", url.host == "open",
              let code = shortCode(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where: { $0.name == "link" })?.value) else { return }
        explicit = true
        pending = code
        dispatchLink()
    }
    func dispatchLink() {
        guard let desk, desk.online, let pending else { return }
        self.pending = nil
        guard pending != lastLink || desk.path.last != .incoming(pending) else { return }
        desk.guide = nil
        desk.preview = nil
        desk.path = [.incoming(pending)]
        lastLink = pending
    }
    func signOut() {
        attempt = UUID()
        desk?.stop()
        desk = nil
        GIDSignIn.sharedInstance.signOut()
        Vault.clear("session")
        pending = nil
        explicit = false
        lastLink = nil
        canRestore = false
        busy = false
        boot = false
        notice = nil
    }
    func offline() {
        let previous: Credential? = canRestore ? Vault.get("session") : nil
        desk = Desk(credential:nil, owner:previous?.user, newUser:nil)
    }
    func leaveDevice() {
        desk?.stop()
        desk = nil
    }
    func revokeIfNeeded() async {
        guard let current = desk, let id = current.api.identity?.apple else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID:id)
        if desk === current && (state == .revoked || state == .notFound) { signOut() }
    }
    private func run(_ task: @escaping @MainActor () async throws -> (Credential,Map)) async {
        guard !busy else { return }
        busy = true
        notice = nil
        let key = UUID()
        attempt = key
        defer { if key == attempt { busy = false; boot = false } }
        do {
            let (account, response) = try await task()
            guard key == attempt else { return }
            try Vault.save(account,as:"session")
            canRestore = true
            let fresh = flag(response["isNewUser"] ?? response["newUser"] ?? response["isNew"])
            let current = Desk(credential:account,owner:account.user,newUser:fresh)
            current.api.onExpired = { [weak self, weak current] in
                guard let self, let current, self.desk === current else { return }
                current.stop()
                self.desk = nil
                self.notice = "Session expired. Reconnect to continue."
            }
            desk = current
            if !explicit { pending = shortCode(response["shortLink"] ?? response["shortlink"]) }
            dispatchLink()
        } catch {
            guard key == attempt else { return }
            if (error as? Issue)?.denied == true && boot {
                Vault.clear("session")
                canRestore = false
            }
            if (error as NSError).code != ASAuthorizationError.canceled.rawValue {
                notice = (error as? Issue)?.description ?? "Sign-in could not finish. Try again."
            }
        }
    }
    private func credential(_ row: Map, provider: String, previous: Credential? = nil, apple: String? = nil) throws -> Credential {
        guard let token = str(row["accessToken"]), let user = str(row["userId"]) ?? previous?.user,
              previous == nil || previous?.user == user else { throw Issue.invalid }
        let refresh = str(row["refreshToken"]) ?? previous?.refresh
        guard provider != "apple" || refresh != nil else { throw Issue.invalid }
        let date = dateValue(row["expiresTime"])
        if str(row["expiresTime"]) != nil, date == nil || date! <= Date() { throw Issue.invalid }
        return Credential(user:user,token:token,provider:provider,apple:apple,refresh:refresh,expiry:date)
    }
    private func exchange(_ provider: String, fields: [String:String], apple: String? = nil, expected: String? = nil) async throws -> (Credential,Map) {
        var params = fields
        params["packageName"] = Setup.package
        params["source"] = "ios"
        let gate = Gateway()
        defer { gate.close() }
        guard let row = try await gate.call("auth/" + provider + "-login","POST",body:params) as? Map else { throw Issue.invalid }
        let cred = try credential(row,provider:provider,apple:apple)
        guard expected == nil || cred.user == expected else { throw Issue("Sign in again to confirm the account.", denied:true) }
        return (cred,row)
    }
    func apple(_ auth: AuthorizationController) async {
        await run { [self] in
            let request = ASAuthorizationAppleIDProvider().createRequest()
            let nonce = digest(UUID().uuidString + UUID().uuidString)
            request.nonce = nonce
            let result = try await auth.performRequest(request)
            guard case .appleID(let apple) = result, !apple.user.isEmpty, let data = apple.identityToken,
                  let token = String(data:data,encoding:.utf8), !token.isEmpty else { throw Issue.invalid }
            return try await exchange("apple",fields:["identityToken":token,"nonce":nonce],apple:apple.user)
        }
    }
    func google() async {
        await run { [self] in
            guard let presenter else { throw Issue("Open Stow again.") }
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting:presenter)
            guard let token = result.user.idToken?.tokenString else { throw Issue.invalid }
            return try await exchange("google",fields:["idToken":token])
        }
    }
    func restore() async {
        guard desk == nil, !busy else { return }
        guard let old: Credential = Vault.get("session") else { boot = false; return }
        boot = true
        canRestore = true
        await run { [self] in
            if old.provider == "google" {
                let previous = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
                let user = try await previous.refreshTokensIfNeeded()
                guard let token = user.idToken?.tokenString else { throw Issue.invalid }
                return try await exchange("google",fields:["idToken":token],expected:old.user)
            }
            guard old.provider == "apple", let apple = old.apple, !apple.isEmpty, let refresh = old.refresh, !refresh.isEmpty
            else { throw Issue("Sign in again.",denied:true) }
            let state = try await ASAuthorizationAppleIDProvider().credentialState(forUserID:apple)
            if state == .revoked || state == .notFound { throw Issue("Sign in again with Apple.",denied:true) }
            guard state == .authorized else { throw Issue("Unable to verify your account.") }
            let gate = Gateway()
            defer { gate.close() }
            guard let response = try await gate.call("/app-api/member/auth/refresh-token","POST",["refreshToken":refresh]) as? Map
            else { throw Issue.invalid }
            return (try credential(response,provider:"apple",previous:old,apple:apple),[:])
        }
    }
}

struct WindowReader: UIViewRepresentable {
    let signIn: SignIn
    final class Probe: UIView {
        weak var owner: SignIn?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { owner?.window = window }
        }
    }
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.owner = signIn
        return view
    }
    func updateUIView(_ view: Probe,context: Context) {}
}
