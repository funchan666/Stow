import GoogleMobileAds
import UserMessagingPlatform
import SwiftUI

@MainActor @Observable final class Offers: NSObject, FullScreenContentDelegate {
    @ObservationIgnored private weak var desk: Desk?
    @ObservationIgnored weak var account: SignIn?
    @ObservationIgnored private var ad: AnyObject?
    @ObservationIgnored private var slot = 0
    @ObservationIgnored private var completion: CheckedContinuation<Void,Never>?
    var presenting = false
    var privacyRequired = false
    var ready = false
    var loading = false

    init(_ desk: Desk) { self.desk = desk; super.init() }
    private func available(_ type: Int) -> String? {
        guard let desk, desk.online, desk.member == false, ready, ConsentInformation.shared.canRequestAds,
              let app = Bundle.main.object(forInfoDictionaryKey:"GADApplicationIdentifier") as? String,
              let publisher = app.components(separatedBy:"~").first,
              let ads = desk.remote["adList"] as? [Map] else { return nil }
        for placement in ads {
            guard number(placement["adType"]) == Int64(type), str(placement["advertiser"])?.lowercased() == "google",
                  let unit = placement["config"] as? Map, str(unit["appId"]) == app,
                  let id = str(unit["adUnitId"]), id.hasPrefix(publisher+"/"),
                  id.range(of:"^ca-app-pub-[0-9]+/[0-9]+$",options:.regularExpression) != nil else { continue }
            let interval = Double(number(placement["displayInterval"]) ?? 0) * 60
            let previous = UserDefaults.standard.double(forKey:desk.key+".lastAd.\(type)")
            if type != 5 && Date().timeIntervalSince1970-previous < interval { return nil }
            return id
        }
        return nil
    }
    var canReward: Bool {
        guard let desk else { return false }
        return !presenting && !loading && available(5) != nil && desk.limits.reward > 0 && desk.record.rewards.count < desk.limits.count
    }
    var canOfferInterstitial: Bool {
        desk?.record.pendingAd == true && !presenting && !loading && available(3) != nil
    }
    func prepare() async {
        guard let desk, let controller = account?.presenter else { return }
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with:RequestParameters())
            try desk.api.check()
            try await ConsentForm.loadAndPresentIfRequired(from:controller)
        } catch { ready = false }
        privacyRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
        if ConsentInformation.shared.canRequestAds && desk.online {
            _ = await MobileAds.shared.start()
            ready = true
        }
    }
    func privacy() async {
        guard let controller = account?.presenter else { return }
        do { try await ConsentForm.presentPrivacyOptionsForm(from:controller) }
        catch { desk?.report(error) }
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
            guard let vc = account?.presenter, available(kind) == id, desk.preview == nil, desk.guide == nil,
                  !desk.billing.busy, kind == 5 || desk.path.isEmpty,
                  kind != 1 || Date().timeIntervalSince(desk.clock) < 4 else { throw CancellationError() }
            return vc
        }
        do {
            _ = try presenter()
            slot = kind
            if kind == 1 {
                let item = try await AppOpenAd.load(with:id,request:Request())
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
                        desk.message("Added \(bytes(desk.limits.reward)) until 04:00 UTC.")
                    }
                }
            }
        } catch { if kind == 5 { desk.message("No reward is available right now.") } }
    }
    func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
        guard let desk, desk.online else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970,forKey:desk.key+".lastAd.\(slot)")
        if slot == 3 { desk.record.pendingAd = false }
    }
    private func release() {
        ad = nil
        presenting = false
        completion?.resume()
        completion = nil
    }
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) { release() }
    func ad(_ ad: FullScreenPresentingAd,didFailToPresentFullScreenContentWithError error: Error) { release() }
}
