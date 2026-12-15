import SwiftUI
import UniformTypeIdentifiers

enum Tab: String, CaseIterable { case home = "Home", files = "Files", links = "Links", starred = "Starred", profile = "Profile" }
enum Page: Hashable {
    case drive(Int64,String), device, search, incoming(String), transfers, plus, outgoing(Int64,String), proof, web(String,String)
}
enum Guide { case welcome, daily }

struct Record: Codable {
    var recents: [String] = []
    var searches: [String] = []
    var progress: [String:Double] = [:]
    var proof: [String:Proof] = [:]
    var rewardDay = ""
    var rewards: [String] = []
    var welcome = false
    var remindDay = ""
    var pendingAd = false
    var tutorial = false
    var speed: Float = 1
    var loop = false
    var pendingSaves: [String:[String]] = [:]
}
struct Proof: Codable {
    var title: String
    var decision: String
    var comment: String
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

@MainActor @Observable final class Desk {
    let api: Gateway
    let key: String
    let root: URL
    var online: Bool { api.identity != nil && api.active }
    var tab = Tab.home
    var stacks: [Tab:[Page]] = [:]
    var path: [Page] {
        get { stacks[tab] ?? [] }
        set { stacks[tab] = newValue }
    }
    var guide: Guide?
    var preview: PreviewQueue?
    var toast: String?
    var paste = ""
    var busyWrite = false
    var newUser: Bool?
    var remote: Map = [:]
    var limits = Limits([:])
    var membership: Date?
    var member: Bool? { membership.map { $0 > max(now, Date()) } }
    var lastIssue: String?
    var inventory: [Entry] = []
    var verified = false
    var devices: [Entry] = []
    var collections: [Entry] = []
    var collectionIssue = false
    var revision = 0
    var record: Record {
        didSet { if let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data,forKey:key) } }
    }
    @ObservationIgnored var revisionOfLoad = 0
    @ObservationIgnored var inventoryTask: Task<[Entry],Error>?
    @ObservationIgnored var profileVersion = 0
    @ObservationIgnored var messageID = UUID()
    @ObservationIgnored lazy var billing = Checkout(self)
    @ObservationIgnored lazy var ads = Offers(self)
    let transfers: TransferQueue
    let sharing: LinkShelf
    let clock = Date()
    var now = Date()

    init(credential: Credential?, owner: String?, newUser: Bool?) {
        let scope = Setup.namespace + "." + digest(owner.map { "user:" + $0 } ?? "device")
        key = scope
        let dir = URL.applicationSupportDirectory.appending(path:scope,directoryHint:.isDirectory)
        root = dir
        api = Gateway(credential)
        self.newUser = newUser
        record = UserDefaults.standard.data(forKey:scope).flatMap { try? JSONDecoder().decode(Record.self,from:$0) } ?? Record()
        transfers = TransferQueue(root:dir)
        sharing = LinkShelf()
        reloadDevice()
    }
    func push(_ page: Page) { path.append(page) }
    func pop() { if !path.isEmpty { path.removeLast() } }
    func message(_ string: String) {
        let id = UUID()
        messageID = id
        toast = string
        Task { [weak self] in
            try? await Task.sleep(for:.seconds(3))
            if self?.messageID == id { self?.toast = nil }
        }
    }
    func report(_ error: Error) {
        guard !(error is CancellationError), api.active else { return }
        message((error as? Issue)?.description ?? "Could not complete this action. Please try again.")
    }
    func stop() {
        inventoryTask?.cancel()
        api.close()
        transfers.stop()
        billing.stop()
        preview = nil
    }
    func start(_ account: SignIn) async {
        guard online else { return }
        ads.account = account
        billing.observe()
        await updateProfile()
        guard online else { return }
        let firstLoad = Task { await self.refreshHome() }
        await ads.prepare()
        if path.isEmpty { await ads.openIfReady() }
        promptIfReady()
        await firstLoad.value
    }
    func promptIfReady() {
        guard online, path.isEmpty, tab == .home, guide == nil, !ads.presenting, preview == nil, member == false else { return }
        let day = String(Int(Calendar.current.startOfDay(for:Date()).timeIntervalSince1970))
        guard day != record.remindDay else { return }
        if !record.welcome && newUser == true { guide = .welcome }
        else { record.remindDay = day; guide = .daily }
    }
    func endGuide(_ plus: Bool) {
        record.welcome = true
        record.remindDay = String(Int(Calendar.current.startOfDay(for:Date()).timeIntervalSince1970))
        guide = nil
        if plus { push(.plus) }
    }
    func refreshHome() async {
        reloadDevice()
        guard online else { return }
        do { try await reloadInventory(); lastIssue = nil }
        catch { if !(error is CancellationError) { lastIssue = "Could not refresh My drive." } }
        await loadCollections()
    }
    func loadCollections() async {
        let links = (remote["lcList"] as? Map)?["us"]
        var codes: [String] = []
        if let raw = links as? [Map] { codes = raw.compactMap { shortCode($0["shortLink"] ?? $0["externalLinks"]) } }
        else if let list = links as? [String] { codes = list.compactMap(shortCode) }
        else if let string = str(links) { codes = string.components(separatedBy:",").compactMap(shortCode) }
        do {
            let records = try await api.metadata(codes)
            collections = codes.compactMap { records[$0] }
            collectionIssue = false
        } catch { collectionIssue = true }
    }
    func updateProfile(requireRelease: Bool = false) async {
        profileVersion += 1
        let generation = profileVersion
        do {
            let profile = try await api.profile()
            guard generation == profileVersion else { return }
            let value = profile["rightExpireTime"]
            if str(value) == nil { membership = .distantPast }
            else { membership = dateValue(value) }
            if newUser == nil { newUser = flag(profile["isNewUser"] ?? profile["newUser"] ?? profile["isNew"]) }
            if member == true { record.pendingAd = false }
        } catch {
            if generation == profileVersion { membership = nil }
        }
        do {
            let data = try await api.release()
            guard generation == profileVersion else { return }
            remote = data
            limits = Limits(data)
        } catch {
            if generation == profileVersion && requireRelease { remote = [:] }
        }
        tick()
    }
    var rewardDay: String { String(Int((Date().timeIntervalSince1970 - 14400) / 86400)) }
    func tick() {
        now = Date()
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
    var recentItems: [Entry] {
        let pool = devices + inventory + transfers.offline
        let recent = record.recents.compactMap { id in pool.first { $0.id == id } }
        let tail = pool.filter { !$0.folder && !record.recents.contains($0.id) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return Array((recent + tail).prefix(20))
    }
    func mark(_ item: Entry) {
        record.recents = [item.id] + Array(record.recents.filter { $0 != item.id }.prefix(49))
    }
    func localURL(_ item: Entry) throws -> URL {
        guard let local = item.local, !local.contains(".."+"/") else { throw Issue.invalid }
        let location = root.appending(path:local).standardizedFileURL
        guard location.path.hasPrefix(root.standardizedFileURL.path + "/"), FileManager.default.fileExists(atPath:location.path)
        else { throw Issue("File no longer on this device.") }
        return location
    }
    func reloadDevice() {
        let dir = root.appending(path:"Local",directoryHint:.isDirectory)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            let keys: Set<URLResourceKey> = [.isRegularFileKey,.fileSizeKey,.creationDateKey]
            devices = try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles).compactMap { url in
                let meta = try url.resourceValues(forKeys:keys)
                guard meta.isRegularFile == true else { return nil }
                let name = url.lastPathComponent
                return Entry(id:"device:"+name,name:name,size:meta.fileSize.map(Int64.init),date:meta.creationDate,local:"Local/"+name)
            }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        } catch { message("Could not read local files.") }
    }
    func importFiles(_ sources: [URL], uploadTo: Int64? = nil) async {
        var failed = 0
        var imported = [String]()
        for url in sources {
            do {
                try api.check()
                let dir = root.appending(path:"Local",directoryHint:.isDirectory)
                let name = try await Task.detached(priority:.userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    var dst = dir.appending(path:url.lastPathComponent)
                    guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { throw Issue.invalid }
                    var copy = 1
                    while FileManager.default.fileExists(atPath:dst.path) {
                        copy += 1
                        dst = dir.appending(path:"\(copy) – " + url.lastPathComponent)
                    }
                    try FileManager.default.copyItem(at:url,to:dst)
                    return dst.lastPathComponent
                }.value
                try api.check()
                imported.append(name)
            } catch { failed += 1; report(error) }
        }
        reloadDevice()
        let entries = devices.filter { imported.contains($0.name) }
        for item in entries.prefix(50) { mark(item) }
        guard failed == 0, entries.count == sources.count else {
            message("Imported \(entries.count) of \(sources.count) files. No uploads were started.")
            return
        }
        if let uploadTo {
            do {
                try await scheduleUploads(entries,to:uploadTo)
                message("Added to transfers")
            } catch { report(error) }
        } else { message("Saved on this device") }
    }
    func exportProof() throws -> URL {
        let url = root.appending(path:"Stow-review.csv")
        func csv(_ text: String) -> String {
            let safe = "=+-@\t\r".contains(text.first ?? " ") ? "'" + text : text
            return "\"" + safe.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }
        let rows = record.proof.values.sorted { $0.title < $1.title }.map {
            [$0.title,$0.decision,$0.comment].map(csv).joined(separator:",")
        }
        try ("File,Decision,Notes\r\n" + rows.joined(separator:"\r\n")).write(to:url,atomically:true,encoding:.utf8)
        return url
    }
}
