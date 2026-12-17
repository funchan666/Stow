import GoogleMobileAds
import OSLog
import UserMessagingPlatform
import UIKit

enum InterstitialTrigger: String {
    case saved, videoPlay, folderReturn
}

// A single last impression per account and format, independent of the trigger.
struct AdFrequency {
    let accountKey: String
    var defaults: UserDefaults = .standard

    private func key(_ type: Int) -> String { accountKey + ".lastAd.\(type)" }

    func allows(_ type: Int, minutes: Int64?, now: Date = Date()) -> Bool {
        guard type != 5, let last = defaults.object(forKey:key(type)) as? Double else { return true }
        let configured = minutes ?? 0
        let interval = type == 3 && configured <= 0 ? 2 : configured
        return now.timeIntervalSince1970 - last >= Double(interval) * 60
    }

    func record(_ type: Int, at date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey:key(type))
    }
}

@MainActor final class Offers: NSObject, FullScreenContentDelegate {
    private weak var desk: Session?
    private let frequency: AdFrequency
    weak var account: SignIn?
    private var ad: AnyObject?
    private var slot = 0
    private var responseID: String?
    private(set) var lastImpression: Map?
    private var consentChecked = false
    private var changingPrivacy = false
    private var completion: CheckedContinuation<Void,Never>?
    var presenting = false
    var privacyRequired = false
    private var ready = false
    var loading = false
    private let launchLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Stow", category: "AppOpen")
    private let interstitialLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Stow", category: "Interstitial")
    private(set) var launchPending = true
    private var launchTimer: Task<Void,Never>?
    private var launchRequest: Task<Void,Never>?
    private var consentUpdate: Task<Void,Error>?
    // Warming the cache must never mark the UI busy or queue a presentation.
    private var interstitialUnit: String?
    private var cached: (ad: InterstitialAd, expires: Date)?
    private var preload: Task<Void,Never>?
    private var retryAfter = Date.distantPast

    init(_ desk: Session) {
        self.desk = desk
        frequency = AdFrequency(accountKey:desk.key)
        super.init()
    }
    private func placement(_ type: Int) -> (id: String, minutes: Int64?)? {
        guard let desk, desk.online, desk.member == false,
              let app = Bundle.main.object(forInfoDictionaryKey:"GADApplicationIdentifier") as? String,
              let publisher = app.components(separatedBy:"~").first,
              let ads = desk.remote["adList"] as? [Map] else { return nil }
        for placement in ads {
            guard number(placement["adType"]) == Int64(type), str(placement["advertiser"])?.lowercased() == "google",
                  let unit = placement["config"] as? Map, str(unit["appId"]) == app,
                  let id = str(unit["adUnitId"]), id.hasPrefix(publisher+"/"),
                  id.range(of:"^ca-app-pub-[0-9]+/[0-9]+$",options:.regularExpression) != nil else { continue }
            return (id, number(placement["displayInterval"]))
        }
        return nil
    }
    private func eligible(_ type: Int) -> (id: String, minutes: Int64?)? {
        guard ready, !changingPrivacy, consentChecked, ConsentInformation.shared.canRequestAds else { return nil }
        return placement(type)
    }
    private func available(_ type: Int) -> String? {
        guard let slot = eligible(type), frequency.allows(type, minutes:slot.minutes) else { return nil }
        return slot.id
    }
    var canReward: Bool {
        guard let desk else { return false }
        return !presenting && !loading && available(5) != nil && desk.limits.reward > 0 && desk.record.rewards.count < desk.limits.count
    }
    private func updateConsentInfo() -> Task<Void,Error> {
        Task { @MainActor in
            try await ConsentInformation.shared.requestConsentInfoUpdate(with:RequestParameters())
        }
    }
    func prepare() async {
        guard let desk, desk.online, !changingPrivacy else { return }
        checkLaunchPlacement()
        discardInterstitial()
        changingPrivacy = true
        defer {
            consentUpdate = nil
            changingPrivacy = false
            preloadInterstitial()
        }
        ready = false
        consentChecked = false
        do {
            try await (consentUpdate ?? updateConsentInfo()).value
            try desk.api.check()
            guard let controller = account?.presenter else { return }
            try await ConsentForm.loadAndPresentIfRequired(from:controller)
            try desk.api.check()
            consentChecked = true
        } catch { consentChecked = false }
        await refreshEligibility()
    }
    func refreshEligibility() async {
        defer { if !changingPrivacy { preloadInterstitial() } }
        privacyRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
        // Keep privacy choices available even when there is no eligible placement.
        guard let desk, consentChecked, [1, 3, 5].contains(where: { placement($0) != nil }),
              ConsentInformation.shared.canRequestAds else {
            ready = false
            return
        }
        guard !ready else { return }
        let ads = MobileAds.shared
        ads.disableSDKCrashReporting()
        ads.disableMediationInitialization()
        let config = ads.requestConfiguration
        config.publisherPrivacyPersonalizationState = .disabled
        config.setPublisherFirstPartyIDEnabled(false)
        config.maxAdContentRating = .general
        _ = await ads.start()
        ready = desk.online && desk.member == false && consentChecked &&
            ConsentInformation.shared.canRequestAds
    }
    func privacy() async {
        guard !changingPrivacy, !presenting, !loading, let controller = account?.presenter else { return }
        discardInterstitial()
        changingPrivacy = true
        defer { changingPrivacy = false; preloadInterstitial() }
        do { try await ConsentForm.presentPrivacyOptionsForm(from:controller) }
        catch { desk?.report(error) }
        await refreshEligibility()
    }
    private func discardInterstitial() {
        preload?.cancel()
        preload = nil
        cached = nil
        interstitialUnit = nil
        retryAfter = .distantPast
    }
    func preloadInterstitial() {
        guard let id = eligible(3)?.id else {
            discardInterstitial()
            return
        }
        if interstitialUnit != id {
            discardInterstitial()
            interstitialUnit = id
        }
        if let cached, cached.expires > Date() { return }
        cached = nil
        guard preload == nil, Date() >= retryAfter, !(presenting && slot == 3),
              account?.window?.windowScene?.activationState == .foregroundActive else { return }
        // Cooldown applies to impressions, not to loading the next ad.
        preload = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            guard self?.eligible(3)?.id == id else {
                self?.preload = nil
                return
            }
            do {
                let item = try await InterstitialAd.load(with:id,request:Request())
                guard let self, !Task.isCancelled else { return }
                self.preload = nil
                guard self.eligible(3)?.id == id else { return }
                self.cached = (item, Date().addingTimeInterval(3600))
                self.interstitialLog.info("Ad cached")
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.preload = nil
                self.retryAfter = Date().addingTimeInterval(60)
                self.interstitialLog.notice("Preload failed, code \((error as NSError).code)")
            }
        }
    }
    func interstitial(_ trigger: InterstitialTrigger) async {
        func skip(_ reason: String) {
            interstitialLog.notice("\(trigger.rawValue, privacy: .public) skipped: \(reason, privacy: .public)")
        }
        guard !launchPending, !presenting, !loading else { skip("another ad is active"); return }
        defer { preloadInterstitial() }
        guard let desk, desk.online, desk.member == false else { skip("account ineligible"); return }
        guard let unit = placement(3) else { skip("missing or mismatched Google adType 3"); return }
        guard eligible(3) != nil else { skip("consent or SDK unavailable"); return }
        guard frequency.allows(3, minutes:unit.minutes) else { skip("display interval"); return }
        guard interstitialUnit == unit.id, let cached, cached.expires > Date() else {
            skip("no preloaded ad")
            return
        }
        guard let account, account.desk === desk, !account.deletingAccount,
              account.launch.code == nil, !desk.billing.busy else { skip("account, share or purchase busy"); return }
        guard let window = account.window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              let controller = window.rootViewController, controller.presentedViewController == nil,
              controller.viewIfLoaded?.window === window else { skip("no active presenter"); return }
        // The current operation consumes a ready ad or skips it permanently.
        self.cached = nil
        let item = cached.ad
        do { try item.canPresent(from:controller) }
        catch { skip("cannot present, code \((error as NSError).code)"); return }
        slot = 3
        responseID = item.responseInfo.responseIdentifier
        ad = item
        item.fullScreenContentDelegate = self
        await withCheckedContinuation { continuation in
            completion = continuation
            presenting = true
            desk.changed()
            interstitialLog.notice("\(trigger.rawValue, privacy: .public) presenting")
            item.present(from:controller)
        }
        desk.changed()
    }
    // The loading screen owns a single opportunity. An SDK response never
    // reopens it after a timeout, navigation or an incoming share.
    func beginLaunch() {
        guard launchPending, launchTimer == nil else { return }
        guard desk?.online == true else { finishLaunch("no signed-in session"); return }
        guard account?.launch.code == nil else { finishLaunch("share takes priority"); return }
        // Only fetch consent status in parallel with the account requests.
        // Forms, SDK initialization and ad requests still go through prepare().
        consentUpdate = updateConsentInfo()
        launchLog.info("Preparing account, configuration and consent")
        limitLaunch("preparation timed out")
    }

    func stop() {
        consentUpdate?.cancel()
        consentUpdate = nil
        discardInterstitial()
        finishLaunch("session ended")
    }

    private func limitLaunch(_ reason: String) {
        launchTimer?.cancel()
        launchTimer = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finishLaunch(reason)
        }
    }

    func finishLaunch(_ reason: String) {
        guard launchPending, !(presenting && slot == 1) else { return }
        launchPending = false
        launchTimer?.cancel()
        launchTimer = nil
        launchRequest?.cancel()
        launchRequest = nil
        launchLog.notice("Launch finished: \(reason, privacy: .public)")
        desk?.changed()
    }

    private func checkLaunchPlacement() {
        guard launchPending, let desk else { return }
        guard desk.member == false else {
            finishLaunch(desk.member == true ? "Plus account" : "unknown membership")
            return
        }
        guard let unit = placement(1) else {
            guard !desk.remote.isEmpty else { finishLaunch("release configuration unavailable"); return }
            let ads = desk.remote["adList"] as? [Map] ?? []
            let configured = ads.contains { number($0["adType"]) == 1 }
            finishLaunch(configured ? "invalid or mismatched Google app or unit" : "missing adType 1")
            return
        }
        guard frequency.allows(1, minutes:unit.minutes) else { finishLaunch("display interval"); return }
        launchLog.info("Free account and valid app open placement")
    }

    private var launchPresenter: UIViewController? {
        guard let desk, desk.online, desk.atRoot, !desk.covered, !desk.billing.busy,
              !presenting, !loading, let account, account.desk === desk,
              account.launch.code == nil, !account.deletingAccount,
              let window = account.window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              let root = window.rootViewController, root.presentedViewController == nil,
              root.viewIfLoaded?.window === window else { return nil }
        return root
    }

    func openIfReady() {
        guard launchPending, launchRequest == nil else { return }
        guard consentChecked, ConsentInformation.shared.canRequestAds else {
            finishLaunch("consent unavailable")
            return
        }
        guard let id = available(1) else { finishLaunch("SDK or placement unavailable"); return }
        // UMP may still be dismissing its view. The presenter is needed only
        // after the ad is loaded, when we can check the actual foreground scene.
        guard desk?.atRoot == true, account?.launch.code == nil else {
            finishLaunch("navigation took priority")
            return
        }
        // Start the load budget here, after profile, UMP and SDK initialization.
        limitLaunch("ad load timed out")
        launchLog.info("Loading app open ad")
        launchRequest = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let item = try await AppOpenAd.load(with:id,request:Request())
                guard let self, !Task.isCancelled, self.launchPending else { return }
                guard available(1) == id, let controller = launchPresenter else {
                    finishLaunch("eligibility or presentation context changed")
                    return
                }
                try item.canPresent(from:controller)
                launchTimer?.cancel()
                launchTimer = nil
                launchRequest = nil
                slot = 1
                responseID = item.responseInfo.responseIdentifier
                ad = item
                item.fullScreenContentDelegate = self
                presenting = true
                desk?.changed()
                launchLog.info("Presenting app open ad")
                item.present(from:controller)
            } catch {
                self?.finishLaunch("load or presentation failed, code \((error as NSError).code)")
            }
        }
    }

    func reward() async {
        guard let desk, canReward, let id = available(5) else { return }
        loading = true
        defer { loading = false }
        func presenter() throws -> UIViewController {
            guard let vc = account?.presenter, available(5) == id, !desk.covered,
                  !desk.billing.busy else { throw CancellationError() }
            return vc
        }
        do {
            _ = try presenter()
            slot = 5
            let item = try await RewardedAd.load(with:id,request:Request())
            responseID = item.responseInfo.responseIdentifier
            let controller = try presenter()
            try item.canPresent(from:controller)
            let uuid = UUID().uuidString, day = desk.rewardDay
            ad = item
            item.fullScreenContentDelegate = self
            await withCheckedContinuation { continuation in
                completion = continuation; presenting = true
                item.present(from:controller) { [weak desk] in
                    guard let desk, desk.online, desk.member == false, desk.rewardDay == day,
                          !desk.record.rewards.contains(uuid), desk.record.rewards.count < desk.limits.count else { return }
                    desk.tick()
                    desk.record.rewards.append(uuid)
                    desk.changed()
                    desk.message("Added \(bytes(desk.limits.reward)) until 04:00 UTC.")
                }
            }
        } catch { desk.message("No reward is available right now.") }
    }
    func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
        guard let desk, desk.online, (ad as AnyObject) === self.ad else { return }
        let now = Date()
        frequency.record(slot, at:now)
        if slot == 1 { launchLog.info("App open impression recorded") }
        if slot == 3 { interstitialLog.notice("Impression recorded") }
        var info: Map = ["format":slot == 1 ? "App open" : slot == 3 ? "Interstitial" : "Rewarded",
                         "date":ISO8601DateFormatter().string(from:now)]
        info["responseID"] = responseID
        lastImpression = info
        desk.changed()
    }
    private func release(_ finished: FullScreenPresentingAd, error: Error? = nil) {
        guard (finished as AnyObject) === ad else { return }
        ad = nil
        responseID = nil
        presenting = false
        if slot == 1 {
            finishLaunch(error.map { "presentation failed, code \(($0 as NSError).code)" } ?? "dismissed")
        } else if slot == 3, let error {
            interstitialLog.notice("Presentation failed, code \((error as NSError).code)")
        }
        completion?.resume()
        completion = nil
    }
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) { release(ad) }
    func ad(_ ad: FullScreenPresentingAd,didFailToPresentFullScreenContentWithError error: Error) {
        release(ad, error:error)
    }
}
