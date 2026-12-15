import Foundation
import Observation
import UniformTypeIdentifiers

struct SharedLink: Identifiable, Hashable {
    var id: String
    var url: URL
    var title: String
    var active: Bool
    var expiry: Date?
    var created: Date?
    var count: Int
    var usable: Bool { active && (expiry ?? .distantFuture) > Date() }

    init(_ row: Map) throws {
        guard let key = str(row["id"]), let address = secure(row["shareUrl"] ?? row["url"]) else { throw Issue.invalid }
        id = key
        url = address
        title = str(row["name"]) ?? address.lastPathComponent
        expiry = dateValue(row["expireTime"])
        if let raw = row["expireTime"], !(raw is NSNull), expiry == nil { throw Issue.invalid }
        if let raw = row["active"], !(raw is NSNull), flag(raw) == nil { throw Issue.invalid }
        active = flag(row["active"]) ?? true
        created = dateValue(row["createTime"])
        count = Int(number(row["fileCount"]) ?? 1)
    }
}

// 1.4 transport assumptions are confined to this file and the sandbox build settings.
@MainActor @Observable final class LinkShelf {
    var history: [SharedLink] = []
    var editing = false
    var preselection: String?
    var working = false
    var errorText: String?
    var dirty = false
    private var revision = 0
    private let route = Setup.value("LINK_ROUTE")
    var activeCount: Int { history.filter(\.usable).count }

    func fetch(_ api: Gateway) async throws {
        revision += 1
        let version = revision
        var result = [SharedLink](), ids = Set<String>(), page = 1
        while true {
            guard let info = try await api.call(route+"/page","GET",["pageNo":String(page),"pageSize":"100"]) as? Map,
                  let list = info["list"] as? [Map], let total = number(info["total"]) else { throw Issue.invalid }
            let old = result.count
            for row in list {
                let link = try SharedLink(row)
                if ids.insert(link.id).inserted { result.append(link) }
            }
            if result.count >= total { break }
            guard result.count > old else { throw Issue.invalid }
            page += 1
        }
        guard revision == version else { throw CancellationError() }
        history = result
        dirty = false
        errorText = nil
    }
    func refresh(_ api: Gateway) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do { try await fetch(api) }
        catch { errorText = "Could not refresh link history." }
    }
    func publish(_ items: [Entry], desk: Desk) async throws -> SharedLink {
        guard !working, !items.isEmpty else { throw Issue("Choose the files to share.") }
        guard !dirty else { throw Issue("Check link history before creating another link.") }
        working = true
        defer { working = false }
        await desk.updateProfile()
        try await fetch(desk.api)
        try await desk.reloadInventory()
        guard let plus = desk.member, desk.storage.available != nil else { throw Issue("Refresh your account before sharing.") }
        guard plus || activeCount < desk.limits.links else {
            throw Issue("Your active link limit is \(desk.limits.links). Revoke a link before sharing again.")
        }
        // A personal folder is free to organize, but sharing it must not expose
        // locked children through a link to their parent.
        var restricted = desk.storage.locked
        var parents = [Int64:Int64]()
        for entry in desk.inventory {
            if let id = entry.node, let parent = entry.parent { parents[id] = parent }
        }
        for child in desk.storage.locked {
            var cursor = child
            while let parent = parents[cursor], parent > 0, restricted.insert(parent).inserted {
                cursor = parent
            }
        }
        let nodes = try items.map { item -> Int64 in
            guard let node = item.node, desk.inventory.contains(where: {
                $0.node == node && $0.parent == item.parent && $0.folder == item.folder
            })
            else { throw Issue("A selected file is no longer available.") }
            guard !restricted.contains(node) else { throw Issue("Your selection contains locked files. Choose unlocked files to share.") }
            return node
        }
        let nonce = UUID().uuidString
        dirty = true
        let body: Map = ["resourceIds":nodes,"requestId":nonce]
        guard let row = try await desk.api.call(route,"POST",body:body) as? Map else { throw Issue.invalid }
        let link = try SharedLink(row)
        guard link.usable else { throw Issue.invalid }
        history.insert(link,at:0)
        dirty = false
        return link
    }
    func remove(_ ids: Set<String>, api: Gateway) async throws {
        guard !working else { return }
        working = true
        defer { working = false }
        for key in ids {
            let result = try await api.call(route,"DELETE",["id":key])
            guard flag(result) != false else { throw Issue.invalid }
            history.removeAll { $0.id == key }
        }
    }
}

private final class Pipe: @unchecked Sendable {
    let input: InputStream
    let output: OutputStream
    init() throws {
        var read: InputStream?
        var write: OutputStream?
        Stream.getBoundStreams(withBufferSize: 16384,inputStream:&read,outputStream:&write)
        guard let read, let write else { throw Issue.invalid }
        input = read
        output = write
    }
    func push(_ data: Data) async throws {
        var sent = 0
        while sent < data.count {
            try Task.checkCancellation()
            guard output.streamStatus != .error && output.streamStatus != .closed else { throw Issue.invalid }
            guard output.hasSpaceAvailable else {
                try await Task.sleep(for:.milliseconds(10))
                continue
            }
            let amount = data.withUnsafeBytes { raw in
                output.write(raw.baseAddress!.assumingMemoryBound(to:UInt8.self).advanced(by:sent),
                             maxLength:min(4096,data.count-sent))
            }
            guard amount > 0 else { throw Issue("Upload interrupted.") }
            sent += amount
        }
    }
}

extension Desk {
    // Validate the complete user selection before adding any item to the worker.
    // Other queued uploads also reserve bytes, but never count an identical job twice.
    func scheduleUploads(_ items: [Entry], to parent: Int64) async throws {
        guard online, !items.isEmpty else { throw Issue.access }
        await updateProfile()
        try await reloadInventory()
        let pending = transfers.rows.filter { $0.uploading && ($0.state == .running || $0.state == .queued) }
        var added = Set<String>()
        let fresh = items.filter { file in
            added.insert(file.id).inserted && !pending.contains { $0.item.id == file.id && $0.target == parent }
        }
        for entry in fresh {
            guard !entry.folder else { throw Issue.invalid }
            _ = try localURL(entry)
            try allowUpload(entry,destination:parent)
        }
        guard let left = storage.available else { throw Issue("Refresh storage before uploading.") }
        let required = try sumBytes(pending.map { $0.item.size } + fresh.map(\.size))
        guard left >= required else { throw Issue("Uploads need " + bytes(required) + " including queued files. " + bytes(left) + " available.") }
        for entry in fresh { transfers.enqueue(entry,up:true,target:parent,desk:self) }
    }
    func allowUpload(_ file: Entry, destination: Int64) throws {
        guard online, let plus = member, let size = file.size else { throw Issue("Refresh your account before uploading.") }
        try checkTarget(destination)
        guard plus || (limits.rate > 0 && size <= limits.file && limits.file > 0) else {
            throw Issue("Free uploads are limited to \(bytes(limits.file)) per file.")
        }
        guard let available = storage.available else { throw Issue("Refresh storage before uploading.") }
        guard available >= size else { throw Issue.space }
    }
    func upload(_ job: Transfer) async throws {
        guard !busyWrite else { throw Issue("Finish the current save before uploading.") }
        busyWrite = true
        defer { busyWrite = false }
        await updateProfile()
        try await reloadInventory()
        let item = job.item, parent = job.target
        try allowUpload(item,destination:parent)
        let file = try localURL(item)
        let actual = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize
        guard let actual, let size = item.size, Int64(actual) == size else { throw Issue("The local file has changed.") }
        let boundary = "Stow-" + UUID().uuidString
        var req = try api.request(Setup.value("UPLOAD_ROUTE"),method:"POST")
        let safe = item.name.components(separatedBy:CharacterSet(charactersIn:"\"\r\n\\")).joined(separator:"_")
        let mime = item.uti?.preferredMIMEType ?? "application/octet-stream"
        let before = Data(("--\(boundary)\r\nContent-Disposition: form-data; name=\"parentId\"\r\n\r\n\(parent)\r\n" +
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: \(mime)\r\n\r\n").utf8)
        let after = Data("\r\n--\(boundary)--\r\n".utf8)
        req.setValue("multipart/form-data; boundary=\(boundary)",forHTTPHeaderField:"Content-Type")
        req.setValue(String(size + Int64(before.count + after.count)),forHTTPHeaderField:"Content-Length")
        req.setValue(job.id.uuidString,forHTTPHeaderField:"Idempotency-Key")
        let pipe = try Pipe()
        req.httpBodyStream = pipe.input
        req.timeoutInterval = 120
        let producer = Task.detached(priority:.utility) { [self] in
            pipe.output.open()
            defer { pipe.output.close() }
            let handle = try FileHandle(forReadingFrom:file)
            defer { try? handle.close() }
            try await pipe.push(before)
            var sent: Int64 = 0
            while sent < size {
                try Task.checkCancellation()
                let limit = try await MainActor.run { () throws -> Int64 in
                    try self.api.check()
                    guard let plus = self.member else { throw Issue.access }
                    guard plus || (size <= self.limits.file && self.limits.rate > 0) else { throw Issue("Upload limit changed.") }
                    return plus ? 0 : min(1_000_000_000,self.limits.rate)
                }
                let block = limit == 0 ? 65536 : min(32768,max(1,limit/10))
                guard let data = try handle.read(upToCount:Int(min(size-sent,block))), !data.isEmpty else { throw Issue.invalid }
                if limit > 0 { try await Task.sleep(for:.seconds(Double(data.count)/Double(limit))) }
                try await pipe.push(data)
                sent += Int64(data.count)
                await self.transfers.progress(job.id,sent,size)
            }
            try await pipe.push(after)
        }
        defer { producer.cancel() }
        let (data,response) = try await withTaskCancellationHandler {
            try await api.session.data(for:req)
        } onCancel: { producer.cancel() }
        let raw = try api.unpack(data,response)
        guard let row = raw as? Map, let id = number(row["id"]), number(row["parentId"]) == parent,
              number(row["fileSize"]) == size else { throw Issue("Check My drive before retrying this upload.") }
        try await producer.value
        invalidateInventory()
        revision += 1
        try await reloadInventory()
        guard let saved = inventory.first(where: { $0.node == id && $0.parent == parent && $0.size == size }) else {
            throw Issue("The upload is awaiting confirmation. Check My drive.")
        }
        mark(saved)
    }
}
