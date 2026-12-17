import Foundation
import Network

// AVPlayer resolves relative segment paths over HTTP. Only serve this playback's
// own VOD manifest and numbered files, on loopback, with a fresh unguessable path.
final class Loopback: @unchecked Sendable {
    private let key = UUID().uuidString
    private let directory: URL
    private let listener: NWListener
    private let queue = DispatchQueue(label:"Stow.local.media")
    private var start: CheckedContinuation<URL,Error>?
    init(manifest: URL) throws {
        guard manifest.lastPathComponent == "index.m3u8" else { throw Issue.invalid }
        directory = manifest.deletingLastPathComponent()
        let config = NWParameters.tcp
        config.requiredInterfaceType = .loopback
        listener = try NWListener(using:config,on:.any)
    }
    func playURL() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                start = continuation
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self, let start = self.start else { return }
                    switch state {
                    case .ready:
                        self.start = nil
                        if let port = self.listener.port,
                           let url = URL(string:"http://localhost:\(port.rawValue)/\(self.key)/index.m3u8") {
                            start.resume(returning:url)
                        } else { start.resume(throwing:Issue.invalid) }
                    case .failed, .cancelled: self.start = nil; start.resume(throwing:Issue.invalid)
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] c in self?.receive(c) }
                listener.start(queue:queue)
                queue.asyncAfter(deadline:.now()+5) { [weak self] in
                    guard let self, let pending = self.start else { return }
                    self.start = nil
                    self.listener.cancel()
                    pending.resume(throwing:Issue("Couldn't start offline playback."))
                }
            }
        }
    }
    func stop() { listener.cancel() }
    deinit { listener.cancel() }
    private func receive(_ connection: NWConnection) {
        guard case let .hostPort(host,_) = connection.endpoint else { connection.cancel(); return }
        switch host {
        case .ipv4(let address) where address.isLoopback: break
        case .ipv6(let address) where address.isLoopback ||
            (address.isIPv4Mapped && address.asIPv4?.isLoopback == true): break
        default: connection.cancel(); return
        }
        connection.start(queue:queue)
        queue.asyncAfter(deadline:.now()+15) { connection.cancel() }
        read(connection,buffer:Data())
    }
    private func read(_ c: NWConnection,buffer: Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:8192) { [weak self] data,_,finished,error in
            guard let self, let data, error == nil, buffer.count + data.count <= 16384 else { c.cancel(); return }
            let payload = buffer + data
            let request = String(decoding:payload,as:UTF8.self)
            if request.contains("\r\n\r\n") { self.respond(c,request) }
            else if !finished { self.read(c,buffer:payload) }
            else { c.cancel() }
        }
    }
    static func byteRange(_ value: String, count: Int) -> Range<Int>? {
        let parts = value.lowercased().split(separator:"=",maxSplits:1)
        guard count > 0, parts.count == 2, parts[0].trimmingCharacters(in:.whitespaces) == "bytes" else { return nil }
        let bounds = parts[1].trimmingCharacters(in:.whitespaces)
            .split(separator:"-",omittingEmptySubsequences:false)
        guard bounds.count == 2 else { return nil }
        if bounds[0].isEmpty {
            guard let suffix = Int(bounds[1]), suffix > 0 else { return nil }
            return max(0,count-suffix)..<count
        }
        guard let start = Int(bounds[0]), start >= 0, start < count else { return nil }
        if bounds[1].isEmpty { return start..<count }
        guard let end = Int(bounds[1]), end >= start else { return nil }
        return start..<(min(end,count-1)+1)
    }
    private func respond(_ connection: NWConnection,_ request: String) {
        let fields = request.split(separator:" ",maxSplits:2)
        let prefix = "/\(key)/"
        guard fields.count == 3, ["GET","HEAD"].contains(String(fields[0])), fields[1].hasPrefix(prefix) else { connection.cancel(); return }
        let name = String(fields[1].dropFirst(prefix.count))
        let master = name == "index.m3u8"
        guard master || name.range(of:"^seg[0-9]+\\.ts$",options:.regularExpression) != nil,
              let data = try? Data(contentsOf:directory.appending(path:name),options:.mappedIfSafe), !data.isEmpty else { connection.cancel(); return }
        var range = 0..<data.count
        var status = "200 OK", extra = ""
        if let header = request.components(separatedBy:"\r\n").first(where:{ $0.lowercased().hasPrefix("range:") }) {
            guard let slice = Self.byteRange(String(header.dropFirst(6)),count:data.count) else {
                let failure = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(data.count)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content:Data(failure.utf8),completion:.contentProcessed { _ in connection.cancel() })
                return
            }
            range = slice
            status = "206 Partial Content"
            extra = "Content-Range: bytes \(range.lowerBound)-\(range.upperBound-1)/\(data.count)\r\n"
        }
        let type = master ? "application/vnd.apple.mpegurl" : "video/mp2t"
        var answer = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nAccept-Ranges: bytes\r\n\(extra)Content-Length: \(range.count)\r\nConnection: close\r\n\r\n".utf8)
        if fields[0] == "GET" { answer.append(data.subdata(in:range)) }
        connection.send(content:answer,completion:.contentProcessed { _ in connection.cancel() })
    }
}
