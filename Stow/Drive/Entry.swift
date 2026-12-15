import Foundation
import UniformTypeIdentifiers

struct Entry: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var folder = false
    var node: Int64?
    var parent: Int64?
    var source: String?
    var virtual: String?
    var aliases: Set<String> = []
    var size: Int64?
    var date: Date?
    var file: URL?
    var stream: URL?
    var cover: URL?
    var personal = false
    var mime: String?
    var isMovie = false
    var local: String?
    var sort: String?
    var ext: String { (name as NSString).pathExtension.lowercased() }
    var uti: UTType? { UTType(filenameExtension: ext) ?? mime.flatMap { UTType(mimeType: $0) } }
    var video: Bool { !folder && (isMovie || stream != nil || uti?.conforms(to: .movie) == true || ext == "m3u8") }
    var audio: Bool { uti?.conforms(to: .audio) == true }
    var photo: Bool { uti?.conforms(to: .image) == true }
    var formatLabel: String? {
        if ext.range(of:"^[a-z0-9]{1,5}$",options:.regularExpression) != nil { return ext.uppercased() }
        if photo { return "IMG" }
        if video { return "VID" }
        if audio { return "AUDIO" }
        return nil
    }
    var lookup: String? { source ?? virtual ?? aliases.sorted().first }
    var subtitle: String {
        [date?.formatted(.relative(presentation: .numeric)), size.map { bytes($0) }].compactMap { $0 }.joined(separator:"  ·  ")
    }
    static func read(_ raw: Map, cloud: Bool = false, fallback: String? = nil, hit: Bool = false) throws -> Entry {
        let ad = raw["advertisementInfo"] as? Map
        if let end = dateValue(ad?["expireTime"]), end <= Date() { throw Issue("This link has expired.") }
        let extra = raw["extraInfo"] as? Map
        let row = raw["netDiskInfo"] as? Map ?? raw
        let save = shortCode(row["flow_virtual_net_disk"]) ?? shortCode(row["landingPage"])
        let own = shortCode(row["externalLinks"])
        let keys = [save, own, shortCode(raw["externalLinks"]), shortCode(raw["shortLink"]),
                    shortCode(extra?["externalLinks"]), shortCode(ad?["externalLinks"])]
        let aliases = Set(keys.compactMap { $0 })
        if let fallback, !aliases.isEmpty && !aliases.contains(fallback) { throw Issue.invalid }
        let link = cloud ? own : (shortCode(raw["shortLink"]) ?? save ?? fallback ?? own ?? aliases.sorted().first)
        let node = cloud ? number(row["id"]) : nil
        let parent = cloud ? number(row["parentId"]) : nil
        let name = str(row["customName"]) ?? str(row["name"]) ?? str(row["videoName"]) ?? str(raw["folderName"]) ?? str(extra?["channelName"])
        guard let folder = flag(row["isFolder"]) ?? (hit ? false : nil),
              let key = node.map(String.init) ?? link ?? str(row["id"]),
              !cloud || ((node ?? 0) > 0 && parent != nil), name != nil || hit else { throw Issue.invalid }
        let title = name == "ROOT" ? str(raw["folderName"]) ?? "Shared files" : name ?? "Shared files"
        let sources = ["originUrl","fileUrl","previewUrl"].compactMap { secure(row[$0]) }
        let category = number(row["videoType"]) ?? number(raw["videoType"]) ?? 0
        let covers = ["coverImage"] + (category == 2 ? ["shortCover","cover"] : ["cover","shortCover"]) + ["videoCover","coverUrl"]
        var result = Entry(id:(cloud ? "cloud:" : "share:") + key, name:title, folder:folder, node:node, parent:parent,
                           source:link, virtual:save, aliases:aliases, size:number(row["fileSize"]), date:dateValue(row["createTime"]))
        result.mime = str(row["mimeType"])
        result.sort = str(extra?["sortOrder"])
        result.personal = folder && cloud && own == nil && str(row["flowNetDiskId"]) == nil && number(row["childrenSyncStatus"]) != 1
        result.file = sources.first(where: { $0.pathExtension.lowercased() != "m3u8" })
        result.stream = secure(row["m3u8Url"]) ?? sources.first(where: { $0.pathExtension.lowercased() == "m3u8" })
        result.isMovie = [1,2,4].contains(category) || [row,raw].contains { str($0["videoId"]) != nil || str($0["videoName"]) != nil }
        if result.video {
            result.cover = covers.lazy.compactMap { secure(row[$0]) ?? secure(raw[$0]) }.first
        }
        return result
    }
}

struct SearchPage {
    var entries: [Entry]
    var next: String?
    var feed: String?
}

extension Gateway {
    func search(_ text: String, after: SearchPage?) async throws -> SearchPage {
        var q = ["userId":account, "packageName":Setup.package, "pageSize":"10", "query":text]
        q["cursor"] = after?.next
        q["feedId"] = after?.feed
        let value = try await call("search-check","GET",q)
        if value is NSNull { return SearchPage(entries:[]) }
        guard let page = value as? Map, let list = page["list"] as? [Map], let more = flag(page["hasMore"]) else { throw Issue.invalid }
        let next = more ? str(page["nextCursor"]) : nil
        guard !more || (!list.isEmpty && next != nil && next != after?.next) else { throw Issue.invalid }
        return SearchPage(entries:try list.map { try Entry.read($0,hit:true) }, next:next, feed:str(page["feedId"]) ?? after?.feed)
    }
    func pages(_ route: String, params: [String:String], cloud: Bool) async throws -> [Entry] {
        var q = params
        q["pageSize"] = "100"
        q["packageName"] = Setup.package
        var page = 1
        var seen = Set<String>()
        var items: [Entry] = []
        while true {
            q["pageNo"] = String(page)
            guard let result = try await call(route,"GET",q) as? Map, let list = result["list"] as? [Map] else { throw Issue.invalid }
            let prior = items.count
            for raw in list {
                let item = try Entry.read(raw,cloud:cloud)
                if seen.insert(item.id).inserted { items.append(item) }
            }
            if let total = number(result["total"]) {
                if items.count >= total { break }
            } else if !cloud && (flag(result["hasMore"]) == false || (result["hasMore"] == nil && list.count < 100)) {
                break
            } else if cloud { throw Issue.invalid }
            guard items.count > prior else { throw Issue.invalid }
            page += 1
        }
        return items
    }
    func tree(_ parent: Int64? = nil, filter: String? = nil) async throws -> [Entry] {
        var params: [String:String] = [:]
        params["parentId"] = parent.map(String.init)
        params["keyword"] = filter
        return try await pages("resource/tree/page",params:params,cloud:true)
    }
    func detail(_ link: String) async throws -> Entry? {
        let q = ["packageName":Setup.package,"externalLinks":link]
        let value = try await call("land-page/info_by_links","GET",q)
        if value is NSNull { return nil }
        guard let row = value as? Map else { throw Issue.invalid }
        return try Entry.read(row,fallback:link)
    }
    func incoming(_ code: String) async throws -> (String,[Entry]) {
        guard let first = try await detail(code) else { throw Issue("The shared file is unavailable.") }
        if !first.folder { return ("Shared files",[first]) }
        var params = ["externalLinks":first.source ?? code]
        params["sortOrder"] = first.sort
        let files = try await pages("land-page/list_by_links_page",params:params,cloud:false)
        return (first.name, files)
    }
    func metadata(_ codes: [String]) async throws -> [String:Entry] {
        var result = [String:Entry]()
        let items = Array(Set(codes))
        for i in stride(from:0,to:items.count,by:40) {
            let group = Array(items[i...].prefix(40))
            let body = group.map { ["packageName":Setup.package,"externalLinks":$0] }
            guard let list = try await call("land-page/info_by_links_list","POST",body:body) as? [Map] else { throw Issue.invalid }
            for raw in list {
                guard let item = try? Entry.read(raw) else { continue }
                for alias in item.aliases.intersection(group) { result[alias] = item }
            }
        }
        return result
    }
}
