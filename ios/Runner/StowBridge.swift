import Flutter
import UIKit
import StoreKit

@MainActor final class StowBridge {
    let account = SignIn()
    let files = DeviceFiles()
    weak var media: MediaView?
    private var channel: FlutterMethodChannel?
    private var geometry: Map = [:]

    func install(_ registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name:"stow/ios",binaryMessenger:registrar.messenger())
        self.channel = channel
        registrar.register(MediaFactory(bridge:self),withId:"stow/media")
        registrar.register(SignInButtonsFactory(messenger: registrar.messenger()), withId: "stow/sign-in")
        account.onChange = { [weak self] in
            guard let self else { return }
            self.emit("account", self.accountState())
        }
        account.onLink = { [weak self] code in self?.emit("link",code) }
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
    func layout(_ value: Map) {
        if NSDictionary(dictionary:geometry).isEqual(to:value) { return }
        geometry = value
        emit("layout",value)
    }

    private func accountState() -> Map {
        var data: Map = ["retry":account.canRestore,"version":Setup.version,"layout":geometry]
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
        case "restore":
            await account.restore()
            return accountState()
        case "signIn":
            guard account.desk == nil, !account.busy else { throw Issue.access }
            switch args["provider"] as? String {
            case "google": await account.google()
            case "apple": await account.apple()
            case "local": account.offline()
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
        case "deleteAccount":
            try await account.deleteAccount(desk)
            return accountState()
        case "leave":
            guard !account.deletingAccount else { throw Issue("Account deletion is in progress.") }
            if args["clearActivity"] as? Bool == true { desk.clearActivity() }
            if desk.online { account.signOut() } else { account.leaveDevice() }
            return accountState()
        case "pause": media?.pause(tag:str(args["tag"])); return nil
        case "workspace": return try desk.readWorkspace()
        case "save": try desk.save(args); return nil
        case "state": return desk.snapshot()
        case "visibility":
            desk.atRoot = args["root"] as? Bool == true
            desk.covered = args["covered"] as? Bool == true
            return nil
        case "local": return try await desk.listLocal()
        case "photos":
            try await desk.saveVideo(str(args["local"]) ?? "")
            return nil
        case "pick":
            let urls = try await files.choose(from:present())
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
                // Presigning is public. The actual signed S3 URL is used by Dart, never by Gateway.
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
            await desk.billing.recover()
            await desk.updateProfile()
        case "refresh": await desk.updateProfile()
        case "consent":
            await desk.ads.prepare()
            if desk.atRoot { await desk.ads.openIfReady() }
        case "privacy": await desk.ads.privacy()
        case "reportAd":
            guard let url = URL(string:"https://support.google.com/ads/troubleshooter/4578507"),
                  await UIApplication.shared.open(url) else {
                throw Issue("Could not open Google's ad report form.")
            }
        case "reward": await desk.ads.reward()
        case "queueAd": desk.ads.queueInterstitial()
        case "ad": await desk.ads.interstitial()
        case "prices": await desk.billing.prices()
        case "purchase":
            guard let plan = Plan.all.first(where:{ $0.id == str(args["id"]) }) else { throw Issue.invalid }
            await desk.billing.buy(plan)
        case "recover": await desk.billing.restore()
        case "manage":
            guard let scene = account.window?.windowScene else { throw Issue.invalid }
            try await AppStore.showManageSubscriptions(in:scene)
            await desk.billing.prices()
            await desk.updateProfile()
        default: return FlutterMethodNotImplemented
        }
        try desk.api.check()
        return desk.snapshot()
    }
}
