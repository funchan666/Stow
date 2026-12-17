import Flutter
import UIKit
import StoreKit

struct RatingHistory {
    private let defaults: UserDefaults
    private let firstUse = "Stow.rating.firstUse"
    private let lastRequest = "Stow.rating.lastRequest"
    private let lastVersion = "Stow.rating.lastVersion"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func openedWorkspace(at date: Date = Date()) {
        if defaults.object(forKey:firstUse) == nil { defaults.set(date, forKey:firstUse) }
    }

    func canRequest(version: String, now: Date = Date()) -> Bool {
        guard !version.isEmpty, defaults.string(forKey:lastVersion) != version,
              let first = defaults.object(forKey:firstUse) as? Date,
              now.timeIntervalSince(first) >= 86400 else { return false }
        guard let last = defaults.object(forKey:lastRequest) as? Date else { return true }
        return now.timeIntervalSince(last) >= 180 * 86400
    }

    func recordRequest(version: String, at date: Date = Date()) {
        defaults.set(version, forKey:lastVersion)
        defaults.set(date, forKey:lastRequest)
    }
}

@MainActor final class StowBridge {
    let account = SignIn()
    let files = DeviceFiles()
    weak var media: MediaView?
    private var channel: FlutterMethodChannel?
    private var geometry: Map = [:]
    private let ratings = RatingHistory()
    private var ratingURL: URL?

    private func hasRatingLink() async -> Bool {
        if ratingURL != nil { return true }
        guard let result = try? await AppTransaction.shared,
              case .verified(let app) = result, app.environment == .production,
              app.bundleID == Bundle.main.bundleIdentifier,
              let id = app.appID, id > 0 else { return false }
        ratingURL = URL(string:"https://apps.apple.com/app/id\(id)?action=write-review")
        return ratingURL != nil
    }

    private func requestRating(_ desk: Session) {
        guard account.launch.code == nil, ratings.canRequest(version:Setup.version),
              !account.busy, !account.deletingAccount, !desk.covered,
              !desk.billing.busy, !desk.ads.presenting, !desk.ads.loading,
              let window = account.window, window.isKeyWindow,
              let root = window.rootViewController, root.presentedViewController == nil,
              let scene = window.windowScene, scene.activationState == .foregroundActive else { return }
        ratings.recordRequest(version:Setup.version)
        AppStore.requestReview(in:scene)
    }

    func install(_ registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name:"stow/ios",binaryMessenger:registrar.messenger())
        self.channel = channel
        registrar.register(MediaFactory(bridge:self),withId:"stow/media")
        registrar.register(SignInButtonsFactory(messenger: registrar.messenger()), withId: "stow/sign-in")
        account.onChange = { [weak self] in
            guard let self else { return }
            self.emit("account", self.accountState())
        }
        account.onLink = { [weak self] in self?.deliverLink() }
        channel.setMethodCallHandler { [weak self] call, result in
            Task { @MainActor in
                guard let self else { result(FlutterMethodNotImplemented); return }
                do { result(try await self.perform(call.method,call.arguments as? Map ?? [:])) }
                catch let failure as CocoaError where failure.code == .fileWriteOutOfSpace {
                    result(FlutterError(code:"device-space",message:"Not enough device storage.",details:nil))
                }
                catch {
                    let message = (error as? Issue)?.description ?? "Could not complete this action. Please try again."
                    result(FlutterError(code:error is CancellationError ? "cancelled" : "stow",message:message,details:nil))
                }
            }
        }
    }
    func emit(_ name: String,_ value: Any) { channel?.invokeMethod(name,arguments:value) }

    private var pendingLink: Map? {
        guard let code = account.launch.code else { return nil }
        return ["id":account.launch.id, "code":code, "session":account.desk?.id ?? "",
                "openedAtSignIn":account.launch.openedAtSignIn]
    }

    func deliverLink() {
        if let link = pendingLink {
            account.desk?.ads.finishLaunch("share takes priority")
            emit("link",link)
        }
    }

    func layout(_ value: Map) {
        if NSDictionary(dictionary:geometry).isEqual(to:value) { return }
        geometry = value
        emit("layout",value)
    }

    private func accountState() -> Map {
        var data: Map = ["retry":account.canRestore,"version":Setup.version,"layout":geometry]
        data["link"] = pendingLink
        data["notice"] = account.notice
        for key in Setup.policyKeys {
            data[key] = secure(Setup.value(key))?.absoluteString
        }
        if let desk = account.desk {
            desk.ads.account = account
            desk.changed = { [weak self, weak desk] in
                guard let self, let desk, self.account.desk === desk else { return }
                self.emit("profile",desk.snapshot())
            }
            desk.message = { [weak self,weak desk] message in
                if let self, let desk, self.account.desk === desk { self.emit("message",message) }
            }
            desk.progress = { [weak self,weak desk] job,done,total in
                if let self, let desk, self.account.desk === desk {
                    self.emit("progress",["session":desk.id,"job":job.uuidString,"done":done,"total":total ?? -1] as Map)
                }
            }
            data["profile"] = desk.snapshot()
        }
        return data
    }

    private func perform(_ method: String,_ args: Map) async throws -> Any? {
        switch method {
        case "composeSupportEmail":
            guard let address = args["address"] as? String,
                  address.range(of:"^[a-zA-Z0-9._+-]+@[a-zA-Z0-9.-]+$",options:.regularExpression) != nil else { return false }
            var draft = URLComponents()
            draft.scheme = "mailto"
            draft.path = address
            let report = str(args["report"])
            var fields = [URLQueryItem(name:"subject",value:report == nil ? "Stow support" : "Stow share report")]
            if let report { fields.append(URLQueryItem(name:"body",value:report)) }
            draft.queryItems = fields
            draft.percentEncodedQuery = draft.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = draft.url else { return false }
            return await UIApplication.shared.open(url)
        case "restore":
            await account.restore()
            return accountState()
        case "signIn":
            guard account.desk == nil, !account.busy else { throw Issue.access }
            switch args["provider"] as? String {
            case "google": await account.google()
            case "apple": await account.apple()
            default: throw Issue.invalid
            }
            return accountState()
        default: break
        }
        guard let desk = account.desk, args["session"] as? String == desk.id else { throw CancellationError() }
        try desk.api.check()
        func present() throws -> UIViewController {
            guard let vc = account.presenter, vc.viewIfLoaded?.window != nil else { throw Issue("Open Stow again.") }
            return vc
        }
        switch method {
        case "dismissLink":
            if let id = args["id"] as? Int { account.launch.shown(id) }
            return nil
        case "linkShown":
            guard let id = args["id"] as? Int else { throw Issue.invalid }
            guard account.launch.id == id else { return true }
            guard let window = account.window,
                  window.windowScene?.activationState == .foregroundActive,
                  let root = window.rootViewController, root.presentedViewController == nil,
                  !desk.ads.presenting, !desk.billing.busy else { return false }
            account.launch.shown(id)
            return true
        case "deleteAccount":
            try await account.deleteAccount(desk)
            return accountState()
        case "leave":
            guard !account.deletingAccount else { throw Issue("Account deletion is in progress.") }
            if args["clearActivity"] as? Bool == true { desk.clearActivity() }
            account.signOut()
            return accountState()
        case "pause": return media?.pause(tag:str(args["tag"]))
        case "workspace":
            let workspace = try desk.readWorkspace()
            desk.ads.beginLaunch()
            deliverLink()
            ratings.openedWorkspace()
            return workspace
        case "canRateApp": return await hasRatingLink()
        case "requestRating": requestRating(desk); return nil
        case "writeReview":
            guard let ratingURL, await UIApplication.shared.open(ratingURL) else {
                throw Issue("Could not open the App Store. Please try again.")
            }
            ratings.recordRequest(version:Setup.version)
            return nil
        case "save": try desk.save(args); return nil
        case "state":
            desk.ads.preloadInterstitial()
            return desk.snapshot()
        case "visibility":
            desk.atRoot = args["root"] as? Bool == true
            desk.covered = args["covered"] as? Bool == true
            if !desk.atRoot { desk.ads.finishLaunch("left launch screen") }
            return nil
        case "local": return try await desk.listLocal()
        case "photos":
            try await desk.saveVideo(str(args["local"]) ?? "")
            return nil
        case "pick":
            let source = str(args["source"]) ?? "files"
            if source == "photos" {
                let videos = try await files.chooseVideos(from:present())
                return try await desk.importVideos(videos)
            }
            guard source == "files" || source == "videoFiles" else { throw Issue.invalid }
            let urls = try await files.choose(from:present(), videosOnly:source == "videoFiles")
            try desk.api.check()
            return try await desk.copyFiles(urls)
        case "remove":
            let path = str(args["local"]) ?? ""
            let file = try desk.localFile(path)
            try FileManager.default.removeItem(at:path.hasPrefix("Offline/") ? file.deletingLastPathComponent() : file)
            return nil
        case "export":
            let host = try present()
            let csv = try desk.exportProof(decision:str(args["decision"]),batch:args["batch"] as? Bool == true)
            files.share(csv,from:host) {
                try? FileManager.default.removeItem(at:csv.deletingLastPathComponent())
            }
            return nil
        case "share":
            if let local = args["local"] as? String { files.share(try desk.localFile(local),from:try present()) }
            else if let url = secure(args["url"]) { files.share(url,from:try present()) }
            else if let report = str(args["report"]) { files.share(report,from:try present()) }
            else { throw Issue.invalid }
            return nil
        default: break
        }
        guard desk.online else { throw Issue.access }
        switch method {
        case "request":
            guard let route = args["route"] as? String, let verb = args["method"] as? String,
                  ["GET","POST","DELETE"].contains(verb), !route.hasPrefix("/"), !route.contains(".."),
                  route != Gateway.logOffRoute
            else { throw Issue.invalid }
            let query = args["query"] as? [String:String] ?? [:]
            if route.hasPrefix("s3/multipart/") {
                let service = Gateway()
                defer { service.close() }
                let data = try await service.call(route,"GET",query)
                try desk.api.check()
                return data
            }
            return try await desk.api.call(route,verb,query,body:args["body"])
        case "download": return try await desk.fetchOffline(args)
        case "cancel":
            if desk.downloadID?.uuidString == str(args["job"]) { desk.download?.cancel() }
            return nil
        case "start":
            desk.billing.observe()
            desk.billing.preparePrices()
            await desk.updateProfile()
        case "refresh": await desk.updateProfile()
        case "consent":
            await desk.ads.prepare()
            desk.ads.openIfReady()
        case "privacy": await desk.ads.privacy()
        case "reportAd":
            guard let url = URL(string:"https://support.google.com/ads/troubleshooter/4578507"),
                  await UIApplication.shared.open(url) else {
                throw Issue("Could not open Google's ad report form.")
            }
        case "reward": await desk.ads.reward()
        case "interstitial":
            guard let raw = args["trigger"] as? String, let trigger = InterstitialTrigger(rawValue:raw) else {
                throw Issue.invalid
            }
            await desk.ads.interstitial(trigger)
            return nil
        case "prices": desk.billing.preparePrices()
        case "purchase":
            guard let plan = Plan.all.first(where:{ $0.id == str(args["id"]) }) else { throw Issue.invalid }
            guard let scene = account.window?.windowScene else { throw Issue("Return to Stow to confirm your purchase.") }
            desk.billing.buy(plan, price:str(args["price"]), period:str(args["period"]), in:scene)
        case "recover": desk.billing.restore()
        case "manage":
            guard let scene = account.window?.windowScene else { throw Issue.invalid }
            try await AppStore.showManageSubscriptions(in:scene)
            desk.billing.prices()
            _ = await desk.refreshMembership()
        default: return FlutterMethodNotImplemented
        }
        try desk.api.check()
        return desk.snapshot()
    }
}
