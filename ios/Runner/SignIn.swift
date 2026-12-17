import UIKit
import AuthenticationServices
import GoogleSignIn

// One delivery per open, even if the same share is opened twice.
struct ShareLaunch {
    private(set) var id = 0
    private(set) var code: String?
    private var receivedScheme = false

    mutating func open(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "stow", url.host?.lowercased() == "open",
              url.user == nil, url.password == nil, url.port == nil,
              let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,
              let value = shortCode(items.first(where: { $0.name == "link" })?.value) else { return false }
        receivedScheme = true
        id += 1
        code = value
        return true
    }

    mutating func signedIn(_ response: Map) {
        guard !receivedScheme,
              let value = shortCode(response["shortLink"]) ?? shortCode(response["shortlink"]) else { return }
        id += 1
        code = value
    }

    mutating func shown(_ delivery: Int) {
        if id == delivery { code = nil }
    }

    mutating func endSession(reconnecting: Bool = false) {
        // Only an unshown external URL may continue through a forced sign-in.
        if reconnecting && receivedScheme && code != nil { return }
        code = nil
        receivedScheme = false
    }
}

@MainActor enum AppleAuthorization {
    // Only a missing relationship gets a second lookup. Never retry a revocation.
    static func verify(retryDelay: Duration = .milliseconds(750),
                       lookup: () async throws -> ASAuthorizationAppleIDProvider.CredentialState) async throws {
        var state = try await lookup()
        if state == .notFound {
            try await Task.sleep(for:retryDelay)
            state = try await lookup()
        }
        switch state {
        case .authorized:
            return
        case .revoked:
            throw Issue("Apple authorization was revoked. Sign in again.",denied:true)
        case .notFound:
            throw Issue("Apple couldn’t find this sign-in. Sign in again.",denied:true)
        default:
            throw Issue("Couldn’t verify your Apple account. Try again.")
        }
    }
}

struct GoogleAuthorization {
    let token: String
    let subjectHash: String

    init?(token: String?, subject: String?) {
        guard let token = str(token), let subject = str(subject) else { return nil }
        self.token = token
        subjectHash = digest(subject)
    }

    // Retry only SDK lookups. The Stow login request stays outside this loop.
    @MainActor static func restore(matching expected: String?, retryDelay: Duration = .milliseconds(750),
                                   lookup: () async throws -> GoogleAuthorization?) async throws -> GoogleAuthorization {
        let reauthorize = Issue("Sign in again with Google.",denied:true)
        var missing = false
        for pass in 0...1 {
            if pass == 1 { try await Task.sleep(for:retryDelay) }
            do {
                guard let authorization = try await lookup() else { continue }
                guard expected == nil || expected == authorization.subjectHash else { throw reauthorize }
                return authorization
            } catch let error as GIDSignInError {
                switch error.code {
                case .hasNoAuthInKeychain:
                    if missing { throw reauthorize }
                    missing = true
                case .keychain:
                    if pass == 1 { throw error }
                case .refreshTokenExpired, .mismatchWithCurrentUser:
                    throw reauthorize
                default:
                    throw error
                }
            } catch let error as NSError where error.domain == "org.openid.appauth.oauth_token" && error.code == -10 {
                // AppAuth's invalid_grant means that Google rejected the refresh credential.
                throw reauthorize
            }
        }
        throw Issue("Couldn’t verify your Google account. Try again.")
    }
}

@MainActor final class SignIn {
    var desk: Session?
    var busy = false
    var boot = true
    var notice: String?
    var canRestore = false
    private(set) var deletingAccount = false
    private var expiredDuringDeletion = false
    private let pendingClearKey = Setup.namespace + ".sessionClearPending"
    var launch = ShareLaunch()
    weak var window: UIWindow?
    private var attempt = UUID()
    var onChange: () -> Void = {}
    var onLink: () -> Void = {}
    private var appleFlow: AppleFlow?
    private weak var checkingSession: Session?

    var presenter: UIViewController? {
        var root = window?.rootViewController
        while let next = root?.presentedViewController { root = next }
        return root
    }
    func url(_ url: URL) {
        guard url.scheme?.lowercased() == "stow" else {
            _ = GIDSignIn.sharedInstance.handle(url)
            return
        }
        if launch.open(url) { onLink() }
    }
    private func clearCredential() {
        // If Keychain is unavailable, never use the old token for silent login.
        let defaults = UserDefaults.standard
        defaults.set(true,forKey:pendingClearKey)
        if Vault.clear("session") { defaults.removeObject(forKey:pendingClearKey) }
    }
    func signOut(reconnecting: Bool = false) {
        attempt = UUID()
        desk?.stop()
        desk = nil
        GIDSignIn.sharedInstance.signOut()
        clearCredential()
        launch.endSession(reconnecting:reconnecting)
        canRestore = false
        busy = false
        boot = false
        notice = nil
    }
    func deleteAccount(_ current: Session) async throws {
        guard desk === current, current.online else { throw Issue.access }
        guard !deletingAccount, !busy, !current.billing.busy, !current.ads.presenting else {
            throw Issue("Finish the current action before deleting your account.")
        }
        deletingAccount = true
        expiredDuringDeletion = false
        defer {
            deletingAccount = false
            if expiredDuringDeletion { expire(current) }
            expiredDuringDeletion = false
        }
        try await current.api.logOff()
        guard desk === current else { throw CancellationError() }
        current.clearActivity(deletingAccount:true)
        signOut()
    }
    private func expire(_ current: Session) {
        guard desk === current else { return }
        // Another in-flight request may get a 401 before the deletion response arrives.
        if deletingAccount { expiredDuringDeletion = true; return }
        current.stop()
        desk = nil
        launch.endSession(reconnecting:true)
        notice = "Session expired. Reconnect to continue."
        onChange()
    }
    private func waitForForeground(_ key: UUID) async throws {
        // Flutter can request restoration before the first scene is active.
        if UIApplication.shared.applicationState != .active {
            for await _ in NotificationCenter.default.notifications(named:UIApplication.didBecomeActiveNotification) {
                if UIApplication.shared.applicationState == .active { break }
            }
        }
        try Task.checkCancellation()
        guard key == attempt else { throw CancellationError() }
    }
    private func verifyApple(_ id: String) async throws {
        let key = attempt
        try await AppleAuthorization.verify {
            try await waitForForeground(key)
            return try await ASAuthorizationAppleIDProvider().credentialState(forUserID:id)
        }
        guard key == attempt else { throw CancellationError() }
    }
    private func verifyGoogle(_ saved: Credential) async throws -> GoogleAuthorization {
        let key = attempt
        let authorization = try await GoogleAuthorization.restore(matching:saved.googleSubjectHash) {
            try await waitForForeground(key)
            guard UIApplication.shared.isProtectedDataAvailable else {
                throw Issue("Unlock your device and try again.")
            }
            let sdk = GIDSignIn.sharedInstance
            let previous: GIDGoogleUser
            if let user = sdk.currentUser {
                previous = user
            } else {
                previous = try await sdk.restorePreviousSignIn()
            }
            guard key == attempt else { throw CancellationError() }
            let user = try await previous.refreshTokensIfNeeded()
            return GoogleAuthorization(token:user.idToken?.tokenString,subject:user.userID)
        }
        guard key == attempt else { throw CancellationError() }
        return authorization
    }
    func revokeIfNeeded() async {
        guard let current = desk, checkingSession !== current,
              let saved = current.api.identity else { return }
        checkingSession = current
        defer { if checkingSession === current { checkingSession = nil } }
        do {
            if saved.provider == "google" {
                _ = try await verifyGoogle(saved)
            } else if let id = saved.apple {
                try await verifyApple(id)
            }
        } catch let issue as Issue where issue.denied {
            guard desk === current, !deletingAccount else { return }
            signOut(reconnecting:true)
            notice = issue.description
            onChange()
        } catch {
            // Transient lookup failures do not invalidate an active session.
            return
        }
    }
    private func run(restoring: Bool = false, _ task: @MainActor () async throws -> (Credential,Map)?) async {
        guard !busy else { return }
        busy = true
        notice = nil
        let key = UUID()
        attempt = key
        defer { if key == attempt { busy = false; boot = false } }
        do {
            guard let (account, response) = try await task() else { return }
            guard key == attempt else { return }
            try Vault.save(account,as:"session")
            UserDefaults.standard.removeObject(forKey:pendingClearKey)
            canRestore = true
            let fresh = registrationFlag(response)
            let current = Session(credential:account,newUser:fresh)
            current.api.onExpired = { [weak self, weak current] in
                if let current { self?.expire(current) }
            }
            desk = current
            launch.signedIn(response)
        } catch {
            guard key == attempt else { return }
            if restoring && (error as? Issue)?.denied == true && canRestore {
                clearCredential()
                canRestore = false
            }
            if (error as? ASAuthorizationError)?.code != .canceled && (error as? GIDSignInError)?.code != .canceled {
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
    func apple() async {
        await run { [self] in
            let request = ASAuthorizationAppleIDProvider().createRequest()
            let nonce = digest(UUID().uuidString + UUID().uuidString)
            request.nonce = nonce
            guard let window else { throw Issue("Open Stow again.") }
            let flow = AppleFlow(window:window)
            appleFlow = flow
            defer { appleFlow = nil }
            let apple = try await flow.authorize(request)
            guard !apple.user.isEmpty, let data = apple.identityToken,
                  let token = String(data:data,encoding:.utf8), !token.isEmpty else { throw Issue.invalid }
            return try await exchange("apple",fields:["identityToken":token,"nonce":nonce],apple:apple.user)
        }
    }
    func google() async {
        await run { [self] in
            guard let presenter else { throw Issue("Open Stow again.") }
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting:presenter)
            guard let authorization = GoogleAuthorization(token:result.user.idToken?.tokenString,subject:result.user.userID)
            else { throw Issue.invalid }
            return try await exchangeGoogle(authorization)
        }
    }
    private func exchangeGoogle(_ authorization: GoogleAuthorization, expected: String? = nil) async throws -> (Credential,Map) {
        let (account, response) = try await exchange("google",fields:["idToken":authorization.token],expected:expected)
        var credential = account
        credential.googleSubjectHash = authorization.subjectHash
        return (credential,response)
    }
    private func savedCredential() async throws -> Credential? {
        let key = attempt
        try await waitForForeground(key)
        if UserDefaults.standard.bool(forKey:pendingClearKey) {
            clearCredential()
            return nil
        }
        do {
            return try Vault.read("session")
        } catch is Issue {
            // A locked Keychain is distinct from a missing entry or an unreadable record.
            try await Task.sleep(for:.milliseconds(750))
            try await waitForForeground(key)
            return try Vault.read("session")
        }
    }
    func restore() async {
        guard desk == nil, !busy else { return }
        boot = true
        canRestore = true
        await run(restoring:true) { [self] in
            guard let old = try await savedCredential() else {
                canRestore = false
                return nil
            }
            if old.provider == "google" {
                let authorization = try await verifyGoogle(old)
                return try await exchangeGoogle(authorization,expected:old.user)
            }
            guard old.provider == "apple", let apple = old.apple, !apple.isEmpty, let refresh = old.refresh, !refresh.isEmpty
            else { throw Issue("Sign in again.",denied:true) }
            try await verifyApple(apple)
            let gate = Gateway()
            defer { gate.close() }
            guard let response = try await gate.call("/app-api/member/auth/refresh-token","POST",["refreshToken":refresh]) as? Map
            else { throw Issue.invalid }
            return (try credential(response,provider:"apple",previous:old,apple:apple),[:])
        }
    }
}

@MainActor private final class AppleFlow: NSObject, ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {
    let window: UIWindow
    private var controller: ASAuthorizationController?
    private var reply: CheckedContinuation<ASAuthorizationAppleIDCredential,Error>?

    init(window: UIWindow) { self.window = window }

    func authorize(_ request: ASAuthorizationAppleIDRequest) async throws -> ASAuthorizationAppleIDCredential {
        try await withCheckedThrowingContinuation { result in
            reply = result
            let flow = ASAuthorizationController(authorizationRequests:[request])
            controller = flow
            flow.presentationContextProvider = self
            flow.delegate = self
            flow.performRequests()
        }
    }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization result: ASAuthorization) {
        if let credential = result.credential as? ASAuthorizationAppleIDCredential {
            reply?.resume(returning:credential)
        } else { reply?.resume(throwing:Issue.invalid) }
        reply = nil
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        reply?.resume(throwing:error)
        reply = nil
    }
}
