import Foundation

actor StreamReader {
    private weak var desk: Session?
    private let job: UUID
    private(set) var received: Int64 = 0
    private let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    init(desk: Session,job: UUID) { self.desk = desk; self.job = job }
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
    private func write(_ data: Data,_ handle: FileHandle,_ desk: Session,_ total: Int64?) async throws {
        try await desk.api.check()
        if await desk.member != true { try await Task.sleep(for:.seconds(Double(data.count)/37_500)) }
        try handle.write(contentsOf:data)
        received += Int64(data.count)
        let count = received
        let jobID = job
        await MainActor.run {
            desk.progress(jobID,count,(total ?? -1) > 0 ? total : nil)
        }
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

extension Session {
    // Dart schedules a single active job. URLSession streams to disk and never receives the API token.
    func fetchOffline(_ args: Map) async throws -> Map {
        guard download == nil, let id = UUID(uuidString:args["job"] as? String ?? ""),
              let address = secure(args["file"]) ?? secure(args["stream"]) else { throw Issue.invalid }
        let task = Task { () throws -> Map in
            let directory = "Offline/" + id.uuidString
            let dir = root.appending(path:directory,directoryHint:.isDirectory)
            let fm = FileManager.default
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            let raw = str(args["ext"]) ?? ""
            let ext = raw.range(of:"^[a-z0-9]{1,10}$",options:.regularExpression) == nil ? "bin" : raw
            var output = dir.appending(path:"document."+ext)
            var success = false
            defer { if !success { try? fm.removeItem(at:dir) } }
            let reader = StreamReader(desk:self,job:id)
            var playlist = secure(args["file"]) == nil || address.pathExtension.lowercased() == "m3u8"
            if !playlist {
                do {
                    try await reader.fetch(address,to:output)
                    playlist = try StreamReader.isPlaylist(output)
                } catch {
                    guard secure(args["stream"]) != nil, !Task.isCancelled else { throw error }
                    playlist = true
                }
            }
            if playlist {
                try? fm.removeItem(at:output)
                output = dir.appending(path:"index.m3u8")
                try await reader.hls(secure(args["stream"]) ?? address,in:dir)
            }
            try api.check()
            let count = await reader.received
            guard count > 0 else { throw Issue.invalid }
            success = true
            return ["local":directory+"/"+output.lastPathComponent,"size":count]
        }
        download = task
        downloadID = id
        defer { download = nil; downloadID = nil }
        return try await task.value
    }
}
