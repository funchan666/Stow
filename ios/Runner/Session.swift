import Foundation
import StoreKit

struct Record: Codable {
    var recents: [String] = []
    var lastOpened: String?
    var searches: [String] = []
    var rememberSearches: Bool?
    var progress: [String:Double] = [:]
    var proof: [String:Proof] = [:]
    var reviewBatch: [String]?
    var rewardDay = ""
    var rewards: [String] = []
    var welcome = false
    var firstAccess: Date?
    var remindDay = ""
    var tutorial = false
    var videoTutorial: Bool?
    var speed: Float = 1
    var loop = false
    var pendingSaves: [String:[String]] = [:]

    func reviewsForExport(batch: Bool) -> [Proof] {
        if batch { return (reviewBatch ?? []).compactMap { proof[$0] } }
        return proof.values.sorted { $0.title < $1.title }
    }
}
func registrationFlag(_ fields: Map, firstAccess: Date? = nil) -> Bool? {
    for key in ["isNewUser", "newUser", "isNew"] {
        if let value = flag(fields[key]) { return value }
    }
    guard let firstAccess, let created = dateValue(fields["createTime"]) else { return nil }
    return abs(firstAccess.timeIntervalSince(created)) < 60
}
struct Proof: Codable {
    var title: String
    var decision: String
    var comment: String
    var changes: [ReviewChange]?
}
struct ReviewChange: Codable {
    let note: String
    let seconds: Int?
    let done: Bool
}
struct Limits {
    static let gb: Int64 = 1_000_000_000
    var base: Int64?
    var reward: Int64
    var count: Int64
    var rate: Int64
    var file: Int64
    var links: Int64

    init(_ source: Map) {
        let q = source["quotaConfig"] as? Map ?? [:]
        func field(_ key: String, _ fallback: Int64?) -> Int64? {
            guard let raw = q[key], !(raw is NSNull) else { return fallback }
            return number(raw)
        }
        func toBytes(_ n: Int64?) -> Int64? {
            guard let n, n <= Int64.max / Self.gb else { return nil }
            return n * Self.gb
        }
        base = toBytes(field("favoriteBaseLimit",field("unlimitedAfterAdCount",5)))
        count = field("dailyWatchLimit",3) ?? 0
        reward = toBytes(field("firstAdRewardWatchCount",2)) ?? 0
        rate = field("uploadBytesPerSecond",Int64(Setup.value("UPLOAD_BYTES_PER_SECOND"))) ?? 0
        file = field("uploadMaxBytes",Int64(Setup.value("UPLOAD_MAX_BYTES"))) ?? 0
        links = field("activeLinkLimit",Int64(Setup.value("ACTIVE_LINKS"))) ?? 0
    }
}

@MainActor final class Session {
    let id = UUID().uuidString
    let clock = Date()
    let api: Gateway
    let key: String
    let root: URL
    var online: Bool { api.identity != nil && api.active }
    var newUser: Bool?
    private static let adAppID = Bundle.main.object(forInfoDictionaryKey:"GADApplicationIdentifier") as? String
    private(set) var placements = GooglePlacements(nil, appID:Session.adAppID)
    var remote: Map = [:] {
        didSet {
            placements = GooglePlacements(remote["adList"], appID:Self.adAppID)
        }
    }
    var limits = Limits([:])
    var membership: Date?
    var member: Bool? { membership.map { $0 > Date() } }
    var profileVersion = 0
    private var membershipVersion = 0
    var atRoot = true
    var covered = false
    var changed: () -> Void = {}
    var message: (String) -> Void = { _ in }
    var progress: (UUID,Int64,Int64?) -> Void = { _,_,_ in }
    var download: Task<Map,Error>?
    var downloadID: UUID?
    lazy var billing = Checkout(self)
    lazy var ads = Offers(self)
    var record: Record {
        didSet { if let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data,forKey:key) } }
    }
    init(credential: Credential, newUser: Bool?) {
        let scope = Setup.namespace + "." + digest("user:" + credential.user)
        key = scope
        let dir = URL.applicationSupportDirectory.appending(path:scope,directoryHint:.isDirectory)
        root = dir
        api = Gateway(credential)
        self.newUser = newUser
        record = UserDefaults.standard.data(forKey:scope).flatMap { try? JSONDecoder().decode(Record.self,from:$0) } ?? Record()
    }
    func report(_ error: Error) { message((error as? Issue)?.description ?? "Please try again.") }
    func clearActivity(deletingAccount: Bool = false) {
        var cleaned = record
        cleaned.searches.removeAll()
        cleaned.progress.removeAll()
        cleaned.recents.removeAll()
        cleaned.lastOpened = nil
        cleaned.reviewBatch = nil
        if deletingAccount {
            cleaned.pendingSaves.removeAll()
            cleaned.rewards.removeAll()
            UserDefaults.standard.removeObject(forKey:key+".shareUrls.v1")
        }
        record = cleaned
    }
    func stop() {
        profileVersion += 1
        membershipVersion += 1
        ads.stop()
        remote = [:]
        membership = nil
        newUser = nil
        download?.cancel()
        api.close()
        billing.stop()
    }
    func refreshMembership(notify: Bool = true) async -> Bool {
        membershipVersion += 1
        let generation = membershipVersion
        do {
            let profile = try await api.profile()
            guard generation == membershipVersion else { return online && member != nil }
            let value = profile["rightExpireTime"]
            if str(value) == nil { membership = .distantPast }
            else { membership = dateValue(value) }
            if newUser == nil { newUser = registrationFlag(profile, firstAccess: record.firstAccess) }
            if member == true { ads.finishLaunch("Plus account") }
        } catch {
            guard generation == membershipVersion, !Task.isCancelled else { return false }
            membership = nil
        }
        if notify { changed() }
        return member != nil
    }
    func updateProfile() async {
        profileVersion += 1
        let generation = profileVersion
        _ = await refreshMembership(notify: false)
        guard generation == profileVersion else { return }
        do {
            let data = try await api.release()
            guard generation == profileVersion else { return }
            remote = data
            limits = Limits(data)
        } catch {}
        if generation == profileVersion { await ads.refreshEligibility() }
        tick()
        changed()
    }
    var rewardDay: String { String(Int((Date().timeIntervalSince1970 - 14400) / 86400)) }
    func tick() {
        if record.rewardDay != rewardDay {
            record.rewardDay = rewardDay
            record.rewards = []
        }
    }
    var capacity: Int64? {
        guard let plus = member else { return nil }
        if plus { return 10_000 * Limits.gb }
        guard let base = limits.base else { return nil }
        let extra = record.rewardDay == rewardDay ? record.rewards.count : 0
        return try? sumBytes([base] + Array(repeating:limits.reward,count:extra))
    }
    func exportProof(decision: String?, batch: Bool = false) throws -> URL {
        if let decision, !["Keep","Revise","Hold"].contains(decision) { throw Issue.invalid }
        func csv(_ text: String) -> String {
            let safe = "=+-@\t\r".contains(text.first ?? " ") ? "'" + text : text
            return "\"" + safe.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }
        let rows = record.reviewsForExport(batch:batch)
            .filter { decision == nil || $0.decision == decision }
            .map { [$0.title,$0.decision,$0.comment].map(csv).joined(separator:",") }
        guard !rows.isEmpty else { throw Issue("No matching reviews to export.") }
        let directory = URL.temporaryDirectory.appending(path:UUID().uuidString,directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        let name = batch ? "batch" : decision ?? "review"
        let url = directory.appending(path:"Stow-\(name).csv")
        let data = Data(("File,Decision,Notes\r\n" + rows.joined(separator:"\r\n")).utf8)
        do {
            try data.write(to:url,options:[.atomic,.completeFileProtection])
        } catch {
            try? FileManager.default.removeItem(at:directory)
            throw error
        }
        return url
    }
}

extension Session {
    func snapshot() -> Map {
        tick()
        var state: Map = [
            "online":online, "session":id, "provider":api.identity?.provider ?? "",
            "user":api.account, "package":Setup.package, "root":root.path,
            "rate":limits.rate, "maxBytes":limits.file, "maxLinks":limits.links,
            "reward":limits.reward, "rewardAvailable":ads.canReward, "privacy":ads.privacyRequired,
            "rewardsExhausted":member == false && limits.count > 0 && record.rewards.count >= limits.count,
            "launchPending":ads.launchPending, "launchAdShown":ads.launchAdShownToday,
            "adBusy":ads.presenting || ads.loading,
            "welcome":record.welcome, "remindDay":record.remindDay,
            "today":String(Int(Calendar.current.startOfDay(for:Date()).timeIntervalSince1970)),
            "plusBusy":billing.busy, "pricingBusy":billing.loading, "restoringPurchases":billing.restoring,
            "plans":Plan.all.map { plan -> Map in
                var data: Map = ["id":plan.id, "name":plan.title, "held":billing.held.contains(plan.id),
                                 "next":billing.next.contains(plan.id)]
                if let product = billing.products[plan.id] {
                    data["name"] = Plan.name(product)
                    data["price"] = product.displayPrice
                    data["period"] = Plan.period(product)
                } else {
                    data["reference"] = plan.reference
                }
                return data
            }
        ]
        state["pricing"] = billing.pricing
        state["purchaseStage"] = billing.stage?.rawValue
        state["purchaseCompletion"] = billing.completion
        state["status"] = billing.status
        state["base"] = limits.base
        state["member"] = member
        state["capacity"] = capacity
        state["newUser"] = newUser
        state["collections"] = (remote["lcList"] as? Map)?["us"]
        state["shareUrl"] = str(remote["shareUrl"])
        state["lastAd"] = ads.lastImpression
        return state
    }

    func readWorkspace() throws -> Map {
        if online && record.firstAccess == nil { record.firstAccess = clock }
        let fm = FileManager.default
        var dir = root.appending(path:"Offline",directoryHint:.isDirectory)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? dir.setResourceValues(flags)
        let index = root.appending(path:"Transfers.json")
        let data = try JSONEncoder().encode(record)
        var result: Map = [
            "record":try JSONSerialization.jsonObject(with:data),
            "stars":UserDefaults.standard.stringArray(forKey:key+".starred.v1") ?? [],
            "links":UserDefaults.standard.dictionary(forKey:key+".shareUrls.v1") ?? [:]
        ]
        if fm.fileExists(atPath:index.path) {
            result["manifest"] = try String(contentsOf:index,encoding:.utf8)
        }
        let hidden = root.appending(path:"Private/HiddenShares.json")
        if online && fm.fileExists(atPath:hidden.path) {
            do {
                let data = try Data(contentsOf:hidden)
                guard let shares = try JSONSerialization.jsonObject(with:data) as? [Map] else { throw Issue.invalid }
                result["hiddenShares"] = shares
            } catch {
                result["hiddenShares"] = false
            }
        }
        return result
    }

    func save(_ args: Map) throws {
        let defaults = UserDefaults.standard
        if let stars = args["stars"] as? [String] { defaults.set(stars,forKey:key+".starred.v1") }
        if let links = args["links"] as? [String:String] { defaults.set(links,forKey:key+".shareUrls.v1") }
        if let hidden = args["hiddenShares"] as? [Map] {
            guard online else { throw Issue.access }
            var dir = root.appending(path:"Private",directoryHint:.isDirectory)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try dir.setResourceValues(flags)
            try JSONSerialization.data(withJSONObject:hidden).write(
                to:dir.appending(path:"HiddenShares.json"),options:[.atomic,.completeFileProtection])
        }
        if let json = args["manifest"] as? String {
            try Data(json.utf8).write(to:root.appending(path:"Transfers.json"),
                                      options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        }
        if let patch = args["record"] as? Map {
            var fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(record)) as? Map ?? [:]
            for name in ["recents","lastOpened","proof","reviewBatch","progress","searches","rememberSearches",
                         "tutorial","videoTutorial","loop","speed","pendingSaves","remindDay","welcome"] {
                if let value = patch[name] { fields[name] = value }
            }
            record = try JSONDecoder().decode(Record.self,from:JSONSerialization.data(withJSONObject:fields))
        }
    }
}
