import Foundation
import Observation
import Photos
import AVFoundation

struct Transfer: Identifiable, Codable {
    enum State: String, Codable { case queued, running, complete, failed, stopped }
    var id = UUID()
    var item: Entry
    var uploading: Bool
    var target: Int64
    var state = State.queued
    var transferred: Int64 = 0
    var total: Int64?
    var reason: String?
    var output: Entry?
}

@MainActor @Observable final class TransferQueue {
    var rows: [Transfer]
    var offline: [Entry]
    let root: URL
    private let index: URL
    @ObservationIgnored private var worker: Task<Void,Never>?
    @ObservationIgnored private var current: UUID?
    @ObservationIgnored private var cancelled: Set<UUID> = []
    @ObservationIgnored private var lastTime = Date.distantPast
    var pending: Int { rows.filter { $0.state == .queued || $0.state == .running }.count }
    private struct Manifest: Codable { var tasks: [Transfer]; var offline: [Entry] }

    init(root: URL) {
        self.root = root
        let file = root.appending(path:"Transfers.json")
        index = file
        let json = try? Data(contentsOf:file)
        let previous = json.flatMap { try? JSONDecoder().decode(Manifest.self,from:$0) }
        var old = previous?.tasks ?? []
        for i in old.indices {
            if old[i].state == .running || old[i].state == .queued {
                old[i].state = .stopped
                old[i].reason = "Interrupted. Check My drive before retrying an upload."
            }
        }
        rows = old
        offline = previous?.offline ?? []
        var folder = root.appending(path:"Offline",directoryHint:.isDirectory)
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }
    private func persist() {
        let value = Manifest(tasks:rows,offline:offline)
        try? JSONEncoder().encode(value).write(to:index,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    func progress(_ id: UUID,_ done: Int64,_ total: Int64?) {
        guard let i = rows.firstIndex(where: { $0.id == id }), rows[i].state == .running else { return }
        if done != total && Date().timeIntervalSince(lastTime) < 0.15 { return }
        lastTime = Date()
        rows[i].transferred = done
        rows[i].total = total
    }
    @discardableResult func enqueue(_ item: Entry, up: Bool = false, target: Int64 = 0, desk: Desk) -> UUID {
        if let found = rows.first(where:{ $0.item.id == item.id && $0.uploading == up && $0.target == target &&
            ($0.state == .queued || $0.state == .running) }) { return found.id }
        var snapshot = item
        snapshot.file = nil
        snapshot.cover = nil
        snapshot.stream = nil
        snapshot.isMovie = item.video
        let job = Transfer(item:snapshot,uploading:up,target:target,total:item.size)
        rows.append(job)
        persist()
        pump(desk)
        return job.id
    }
    func cancel(_ id: UUID) {
        if current == id { cancelled.insert(id); worker?.cancel() }
        else if let i = rows.firstIndex(where:{ $0.id == id && $0.state == .queued }) { rows[i].state = .stopped }
        persist()
    }
    func stop() { worker?.cancel(); persist() }
    func removeOffline(_ item: Entry) {
        offline.removeAll { $0.id == item.id }
        rows.removeAll { $0.output?.id == item.id }
        persist()
    }
    func clear() { rows.removeAll { $0.state == .complete }; persist() }
    func retry(_ id: UUID, desk: Desk) {
        guard desk.online, let i = rows.firstIndex(where: { $0.id == id }),
              rows[i].state != .running && rows[i].state != .queued else { return }
        rows[i].state = .queued
        rows[i].reason = nil
        rows[i].transferred = 0
        pump(desk)
    }
    // A single worker deliberately serializes foreground preview downloads, offline
    // files, playlists and uploads. Retrying never allocates another bandwidth budget.
    private func pump(_ desk: Desk) {
        guard desk.online, worker == nil, let i = rows.firstIndex(where: { $0.state == .queued }) else { return }
        rows[i].state = .running
        let job = rows[i]
        current = job.id
        persist()
        worker = Task { [weak self,weak desk] in
            guard let self, let desk else { return }
            var done = job
            do {
                if job.uploading { try await desk.upload(job) }
                else {
                    try await desk.reloadInventory()
                    let item = try await desk.media(job.item)
                    done.output = try await self.download(item,job.id,desk:desk)
                }
                try desk.api.check()
                if let output = done.output {
                    self.offline.removeAll { $0.id == output.id }
                    self.offline.insert(output,at:0)
                }
                done.transferred = done.output?.size ?? job.total ?? 0
                done.state = .complete
            } catch {
                done.state = Task.isCancelled ? .stopped : .failed
                done.reason = (error as? Issue)?.description ?? (job.uploading ? "Check My drive before retrying." : "Download interrupted.")
            }
            if let idx = self.rows.firstIndex(where: { $0.id == job.id }) { self.rows[idx] = done }
            self.current = nil
            self.cancelled.remove(job.id)
            self.worker = nil
            self.persist()
            if desk.api.active { self.pump(desk) }
        }
    }
    func cached(_ entry: Entry,desk: Desk) async throws -> URL {
        if let item = offline.first(where: { $0.id == "offline:"+entry.id }), let file = try? desk.localURL(item) { return file }
        let id = enqueue(entry,desk:desk)
        while let row = rows.first(where:{ $0.id == id }) {
            try Task.checkCancellation()
            switch row.state {
            case .complete:
                if let output = row.output { return try desk.localURL(output) }
                throw Issue.invalid
            case .queued,.running: try await Task.sleep(for:.milliseconds(180))
            case .failed,.stopped: throw Issue(row.reason ?? "Download stopped.")
            }
        }
        throw CancellationError()
    }
    private func download(_ item: Entry,_ id: UUID,desk: Desk) async throws -> Entry {
        guard let link = item.file ?? item.stream else { throw Issue.invalid }
        let directory = "Offline/" + id.uuidString
        let dir = root.appending(path:directory,directoryHint:.isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let ext = item.ext.range(of:"^[a-z0-9]{1,10}$",options:.regularExpression) == nil ? (item.video ? "mp4" : "bin") : item.ext
        var output = dir.appending(path:"document."+ext)
        var success = false
        defer { if !success { try? fm.removeItem(at:dir) } }
        let reader = StreamReader(desk:desk,job:id)
        var playlist = item.file == nil || link.pathExtension.lowercased() == "m3u8"
        if !playlist {
            do {
                try await reader.fetch(link,to:output)
                playlist = try StreamReader.isPlaylist(output)
            } catch {
                guard item.stream != nil, !Task.isCancelled else { throw error }
                playlist = true
            }
        }
        if playlist {
            let source = item.stream ?? link
            try? fm.removeItem(at:output)
            output = dir.appending(path:"index.m3u8")
            try await reader.hls(source,in:dir)
        }
        try Task.checkCancellation()
        _ = try desk.granted(item)
        let count = await reader.received
        guard count > 0 else { throw Issue.invalid }
        success = true
        return Entry(id:"offline:"+item.id,name:item.name,size:count,date:Date(),mime:item.mime,isMovie:item.video,local:directory+"/"+output.lastPathComponent)
    }
}

actor StreamReader {
    private weak var desk: Desk?
    private let job: UUID
    private(set) var received: Int64 = 0
    private let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    init(desk: Desk,job: UUID) { self.desk = desk; self.job = job }
    deinit { session.invalidateAndCancel() }
    static func isPlaylist(_ file: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom:file)
        defer { try? handle.close() }
        return try handle.read(upToCount:32).map { String(decoding:$0,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("#EXTM3U") } ?? false
    }
    func fetch(_ url: URL,to dst: URL,part: Bool = false,small: Bool = false) async throws {
        guard url.scheme == "https", let desk else { throw Issue.invalid }
        let (stream,reply) = try await session.bytes(from:url)
        guard let http = reply as? HTTPURLResponse, http.statusCode == 200,
              reply.mimeType != "text/html" else { throw Issue("Download unavailable. Refresh the source.") }
        let length = reply.expectedContentLength
        if length > 0, let room = try? dst.deletingLastPathComponent().resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           length > room { throw Issue("Not enough device storage.") }
        guard FileManager.default.createFile(atPath:dst.path,contents:nil) else { throw Issue("Cannot create a local copy.") }
        let handle = try FileHandle(forWritingTo:dst)
        defer { try? handle.close() }
        var buffer = Data(), local: Int64 = 0
        var plus = await desk.member == true
        for try await byte in stream {
            buffer.append(byte)
            if buffer.count >= (plus ? 65536 : 3750) {
                try Task.checkCancellation()
                plus = await desk.member == true
                try await write(buffer,handle,desk,part ? nil : length)
                local += Int64(buffer.count)
                if small && local > 2_000_000 { throw Issue.invalid }
                buffer.removeAll(keepingCapacity:true)
            }
        }
        if !buffer.isEmpty { try await write(buffer,handle,desk,part ? nil : length); local += Int64(buffer.count) }
        guard local > 0, length < 0 || local == length else { throw Issue("Incomplete download.") }
    }
    private func write(_ data: Data,_ handle: FileHandle,_ desk: Desk,_ total: Int64?) async throws {
        try await desk.api.check()
        if await desk.member != true { try await Task.sleep(for:.seconds(Double(data.count)/37_500)) }
        try handle.write(contentsOf:data)
        received += Int64(data.count)
        let count = received
        await desk.transfers.progress(job,count,(total ?? -1) > 0 ? total : nil)
    }
    func hls(_ source: URL,in dir: URL,depth: Int = 0) async throws {
        let unsupported = Issue("This stream is only available online.")
        guard depth < 3 else { throw unsupported }
        let temp = dir.appending(path:"source.txt")
        try await fetch(source,to:temp,part:true,small:true)
        let manifest = try String(contentsOf:temp,encoding:.utf8)
        try FileManager.default.removeItem(at:temp)
        let lines = manifest.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
        guard lines.first == "#EXTM3U", !manifest.contains("URI="), !manifest.contains("#EXT-X-KEY"),
              !manifest.contains("#EXT-X-BYTERANGE") else { throw unsupported }
        func resolve(_ line: String) throws -> URL {
            guard let next = URL(string:line,relativeTo:source)?.absoluteURL, next.scheme == "https", next.user == nil else { throw unsupported }
            return next
        }
        if let i = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }), i+1 < lines.count {
            try await hls(resolve(lines[i+1]),in:dir,depth:depth+1)
            return
        }
        guard lines.contains("#EXT-X-ENDLIST"), lines.contains(where:{ $0.hasPrefix("#EXTINF:") }) else { throw unsupported }
        var rewritten = [String](), index = 0
        for line in lines where !line.isEmpty {
            if line.hasPrefix("#") { rewritten.append(line); continue }
            let file = "seg\(index).ts"
            try await fetch(resolve(line),to:dir.appending(path:file),part:true)
            index += 1
            rewritten.append(file)
        }
        guard index > 0 else { throw unsupported }
        try (rewritten.joined(separator:"\n") + "\n").write(to:dir.appending(path:"index.m3u8"),atomically:true,encoding:.utf8)
    }
}
