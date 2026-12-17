import GoogleMobileAds
import UserMessagingPlatform
import UIKit

@MainActor final class Offers: NSObject, FullScreenContentDelegate {
    private weak var desk: Session?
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

    init(_ desk: Session) { self.desk = desk; super.init() }
    private func placement(_ type: Int) -> (id: String, interval: Double)? {
        guard let desk, desk.online, desk.member == false,
              let app = Bundle.main.object(forInfoDictionaryKey:"GADApplicationIdentifier") as? String,
              let publisher = app.components(separatedBy:"~").first,
              let ads = desk.remote["adList"] as? [Map] else { return nil }
        for placement in ads {
            guard number(placement["adType"]) == Int64(type), str(placement["advertiser"])?.lowercased() == "google",
                  let unit = placement["config"] as? Map, str(unit["appId"]) == app,
                  let id = str(unit["adUnitId"]), id.hasPrefix(publisher+"/"),
                  id.range(of:"^ca-app-pub-[0-9]+/[0-9]+$",options:.regularExpression) != nil else { continue }
            return (id, Double(number(placement["displayInterval"]) ?? 0) * 60)
        }
        return nil
    }
    private func available(_ type: Int) -> String? {
        guard let desk, ready, !changingPrivacy, consentChecked,
              ConsentInformation.shared.canRequestAds, let slot = placement(type) else { return nil }
        let previous = UserDefaults.standard.double(forKey:desk.key+".lastAd.\(type)")
        if type != 5 && Date().timeIntervalSince1970-previous < slot.interval { return nil }
        return slot.id
    }
    var canReward: Bool {
        guard let desk else { return false }
        return !presenting && !loading && available(5) != nil && desk.limits.reward > 0 && desk.record.rewards.count < desk.limits.count
    }
    var canOfferInterstitial: Bool {
        desk?.record.pendingAd == true && !presenting && !loading && available(3) != nil
    }
    func prepare() async {
        guard let desk, desk.online, !changingPrivacy else { return }
        changingPrivacy = true
        defer { changingPrivacy = false }
        ready = false
        consentChecked = false
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with:RequestParameters())
            try desk.api.check()
            guard let controller = account?.presenter else { return }
            try await ConsentForm.loadAndPresentIfRequired(from:controller)
            try desk.api.check()
            consentChecked = true
        } catch { consentChecked = false }
        await refreshEligibility()
    }
    func refreshEligibility() async {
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
        changingPrivacy = true
        defer { changingPrivacy = false }
        do { try await ConsentForm.presentPrivacyOptionsForm(from:controller) }
        catch { desk?.report(error) }
        await refreshEligibility()
    }
    func queueInterstitial() {
        guard let desk, desk.member == false, available(3) != nil else { return }
        desk.record.pendingAd = true
    }
    func openIfReady() async { await display(1) }
    func interstitial() async { if canOfferInterstitial { await display(3) } }
    func reward() async { if canReward { await display(5) } }
    private func display(_ kind: Int) async {
        guard let desk, let id = available(kind), !presenting, !loading else { return }
        loading = true
        defer { loading = false }
        func presenter() throws -> UIViewController {
            guard let vc = account?.presenter, available(kind) == id, !desk.covered,
                  !desk.billing.busy, kind == 5 || (desk.atRoot && account?.launch.code == nil),
                  kind != 1 || Date().timeIntervalSince(desk.clock) < 4 else { throw CancellationError() }
            return vc
        }
        do {
            _ = try presenter()
            slot = kind
            if kind == 1 {
                let item = try await AppOpenAd.load(with:id,request:Request())
                responseID = item.responseInfo.responseIdentifier
                let controller = try presenter()
                try item.canPresent(from:controller)
                ad = item
                item.fullScreenContentDelegate = self
                await withCheckedContinuation { continuation in
                    completion = continuation; presenting = true
                    item.present(from:controller)
                }
            } else if kind == 3 {
                let item = try await InterstitialAd.load(with:id,request:Request())
                responseID = item.responseInfo.responseIdentifier
                let controller = try presenter()
                try item.canPresent(from:controller)
                ad = item
                item.fullScreenContentDelegate = self
                await withCheckedContinuation { continuation in
                    completion = continuation; presenting = true
                    item.present(from:controller)
                }
            } else {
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
            }
        } catch { if kind == 5 { desk.message("No reward is available right now.") } }
    }
    func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
        guard let desk, desk.online, (ad as AnyObject) === self.ad else { return }
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970,forKey:desk.key+".lastAd.\(slot)")
        var info: Map = ["format":slot == 1 ? "App open" : slot == 3 ? "Interstitial" : "Rewarded",
                         "date":ISO8601DateFormatter().string(from:now)]
        info["responseID"] = responseID
        lastImpression = info
        if slot == 3 { desk.record.pendingAd = false }
        desk.changed()
    }
    private func release() {
        ad = nil
        responseID = nil
        presenting = false
        completion?.resume()
        completion = nil
    }
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) { release() }
    func ad(_ ad: FullScreenPresentingAd,didFailToPresentFullScreenContentWithError error: Error) { release() }
}
