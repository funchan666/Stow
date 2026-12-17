import Foundation
import AVFoundation

// Cloud names can be edited independently of the bytes in the download.
// Use the same format check for new downloads and existing offline copies.
enum OfflineVideo {
    enum Format { case playlist, mp4, quickTime, other }

    static func format(of url: URL) throws -> Format {
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount:64) ?? Data()
        let text = String(decoding:header,as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
        if text.hasPrefix("#EXTM3U") { return .playlist }
        guard header.count >= 12, header[4..<8].elementsEqual("ftyp".utf8) else { return .other }
        let brand = String(decoding:header[8..<12],as:UTF8.self)
        switch brand {
        case "qt  ": return .quickTime
        case "isom", "iso2", "iso4", "iso5", "iso6", "avc1", "mp41", "mp42", "M4V ": return .mp4
        default: return .other
        }
    }

    static func asset(_ url: URL, format: Format) -> AVURLAsset {
        let mime: String
        switch format {
        case .mp4: mime = "video/mp4"
        case .quickTime: mime = "video/quicktime"
        default: return AVURLAsset(url:url)
        }
        return AVURLAsset(url:url, options:[AVURLAssetOverrideMIMETypeKey:mime])
    }

    static func check(_ url: URL, format: Format) async throws {
        let asset = Self.asset(url, format:format)
        let tracks = try await asset.loadTracks(withMediaType:.video)
        guard !tracks.isEmpty, try await asset.load(.isPlayable) else {
            throw Issue("This video cannot be played offline.")
        }
    }
}

actor StreamReader {
    private weak var desk: Session?
    private let job: UUID
    private(set) var received: Int64 = 0
    private let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    init(desk: Session,job: UUID) { self.desk = desk; self.job = job }
    deinit { session.invalidateAndCancel() }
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
    func save(_ address: URL, in dir: URL, ext: String, video: Bool) async throws -> URL {
        let temp = dir.appending(path:"source.dat")
        try await fetch(address,to:temp)
        try Task.checkCancellation()
        let format = try OfflineVideo.format(of:temp)
        if format == .playlist {
            try await hls(address,in:dir,loaded:temp)
            return dir.appending(path:"index.m3u8")
        }
        var suffix = ext
        if video {
            switch format {
            case .quickTime: suffix = "mov"
            case .mp4: suffix = "mp4"
            default:
                let supported = ["mp4","m4v","mov","ts","3gp","avi","mkv","webm","mpeg","mpg"]
                let pathExtension = address.pathExtension.lowercased()
                if supported.contains(pathExtension) { suffix = pathExtension }
                if !supported.contains(suffix) { suffix = "mp4" }
            }
        }
        let file = dir.appending(path:"document."+suffix)
        try FileManager.default.moveItem(at:temp,to:file)
        if video {
            do { try await OfflineVideo.check(file,format:format) }
            catch {
                try Task.checkCancellation()
                throw Issue("This video cannot be played offline. Refresh the source and try again.")
            }
        }
        return file
    }

    private func hls(_ source: URL,in dir: URL,depth: Int = 0,loaded: URL? = nil) async throws {
        let unsupported = Issue("This stream is only available online.")
        guard depth < 3 else { throw unsupported }
        let temp = loaded ?? dir.appending(path:"source.txt")
        if loaded == nil { try await fetch(source,to:temp,part:true,small:true) }
        let size = try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 2_000_000 else { throw unsupported }
        let manifest = try String(contentsOf:temp,encoding:.utf8)
        try FileManager.default.removeItem(at:temp)
        let lines = manifest.components(separatedBy:.newlines)
            .map { $0.trimmingCharacters(in:.whitespaces.union(CharacterSet(charactersIn:"\u{FEFF}"))) }
            .filter { !$0.isEmpty }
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
        for line in lines {
            if line.hasPrefix("#") { rewritten.append(line); continue }
            let file = "seg\(index).ts"
            let segment = dir.appending(path:file)
            try await fetch(resolve(line),to:segment,part:true)
            // A CDN can return a successful HTTP response containing an error
            // document instead of the transport stream the player expects.
            let header = try FileHandle(forReadingFrom:segment)
            defer { try? header.close() }
            let prefix = try header.read(upToCount:64) ?? Data()
            let text = String(decoding:prefix,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            if text.hasPrefix("<") || text.hasPrefix("{") || text.hasPrefix("#EXTM3U") {
                throw Issue("A video segment was unavailable. Refresh the source and try again.")
            }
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
            var success = false
            defer { if !success { try? fm.removeItem(at:dir) } }
            let stream = secure(args["stream"])
            let video = args["video"] as? Bool == true || stream != nil
            var reader = StreamReader(desk:self,job:id)
            let output: URL
            do {
                output = try await reader.save(address,in:dir,ext:ext,video:video)
            } catch {
                try api.check()
                guard let stream, stream != address else { throw error }
                // A 200 response can still be an error page or an unplayable original.
                // Restart only this job's staging directory and byte count.
                try fm.removeItem(at:dir)
                try fm.createDirectory(at:dir,withIntermediateDirectories:true)
                reader = StreamReader(desk:self,job:id)
                output = try await reader.save(stream,in:dir,ext:ext,video:true)
            }
            try api.check()
            let count = await reader.received
            guard count > 0 else { throw Issue.invalid }
            success = true
            return ["local":directory+"/"+output.lastPathComponent,"size":count,
                    "video":video || output.pathExtension == "m3u8"]
        }
        download = task
        downloadID = id
        defer { download = nil; downloadID = nil }
        return try await task.value
    }
}
