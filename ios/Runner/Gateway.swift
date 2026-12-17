import Foundation
import CryptoKit
import Security

typealias Map = [String: Any]

enum Setup {
    static func value(_ key: String) -> String {
        let fields = Bundle.main.object(forInfoDictionaryKey: "Service") as? [String: String]
        return fields?[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let host = value("API_HOST")
    static let uploadHost = value("UPLOAD_HOST")
    static let package = value("BUSINESS_PACKAGE")
    static let tenant = value("TENANT")
    static let policyKeys = ["TERMS_URL","PRIVACY_URL","SITE_URL"]
    static let namespace = "Stow." + digest([host, package, tenant].joined(separator: "|"))
}

struct Issue: LocalizedError {
    var description: String
    var denied: Bool
    init(_ text: String, denied: Bool = false) { self.description = text; self.denied = denied }
    var errorDescription: String? { description }
    static let invalid = Issue("The server returned incomplete data. Try again.")
    static let deletionUnconfirmed = Issue("Stow could not confirm account deletion. Check your account before trying again.")
    static let access = Issue("Sign in to use your drive.")
    static let locked = Issue("File locked. Free up space or upgrade to open it.")
    static let space = Issue("Not enough cloud space. Free up space and try again.")
}

func digest(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}
func str(_ any: Any?) -> String? {
    if let s = any as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
    return (any as? NSNumber)?.stringValue
}
func number(_ any: Any?) -> Int64? {
    if let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
    guard let s = str(any), let n = Int64(s), n >= 0 else { return nil }
    return n
}
func flag(_ any: Any?) -> Bool? {
    switch str(any)?.lowercased() {
    case "true","1": return true
    case "false","0": return false
    default: return nil
    }
}
func secure(_ any: Any?) -> URL? {
    guard let raw = any as? String, let url = URL(string: raw), url.scheme == "https",
          url.host != nil, url.user == nil, url.password == nil else { return nil }
    return url
}
func dateValue(_ any: Any?) -> Date? {
    if let n = number(any) { return Date(timeIntervalSince1970: Double(n) / (n > 10_000_000_000 ? 1000 : 1)) }
    guard let s = str(any) else { return nil }
    let iso = ISO8601DateFormatter()
    if let d = iso.date(from: s) { return d }
    iso.formatOptions.insert(.withFractionalSeconds)
    if let d = iso.date(from: s) { return d }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return formatter.date(from: String(s.prefix(19)).replacingOccurrences(of: "T", with: " "))
}
func bytes(_ size: Int64?) -> String {
    guard let size else { return "—" }
    if size == 0 { return "0 B" }
    return ByteCountFormatter.string(fromByteCount: size, countStyle: .decimal)
}
func shortCode(_ raw: Any?) -> String? {
    guard let text = str(raw) else { return nil }
    let candidate = secure(text)?.lastPathComponent ?? text
    guard candidate != ".", candidate != "..",
          candidate.range(of: "^[a-zA-Z0-9_~.-]{1,256}$", options: .regularExpression) != nil else { return nil }
    return candidate
}
func sumBytes(_ values: [Int64?]) throws -> Int64 {
    try values.reduce(0) { total, v in
        guard let v, v >= 0, total <= Int64.max - v else { throw Issue("Storage usage is unavailable. Refresh your drive.") }
        return total + v
    }
}

enum Vault {
    static func query(_ key: String, sync: Bool) -> Map {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Setup.namespace,
         kSecAttrAccount as String: key, kSecAttrSynchronizable as String: sync]
    }
    static func save<T: Encodable>(_ value: T, as key: String, sync: Bool = false) throws {
        let q = query(key, sync: sync)
        let access = sync ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let fields: Map = [kSecValueData as String: try JSONEncoder().encode(value), kSecAttrAccessible as String: access]
        var result = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(q.merging(fields, uniquingKeysWith: { _, new in new }) as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw Issue("Could not save the account securely.") }
    }
    static func get<T: Decodable>(_ key: String, sync: Bool = false) -> T? {
        try? read(key,sync:sync)
    }
    static func read<T: Decodable>(_ key: String, sync: Bool = false) throws -> T? {
        var q = query(key, sync: sync)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw Issue("Can’t access your saved sign-in. Unlock your device and try again.")
        }
        return try JSONDecoder().decode(T.self, from:data)
    }
    @discardableResult static func clear(_ key: String) -> Bool {
        let result = SecItemDelete(query(key, sync: false) as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}

struct Credential: Codable {
    var user: String
    var token: String
    var provider: String
    var apple: String?
    var refresh: String?
    var expiry: Date?
    // Older sessions have only the business user ID until their next successful restore.
    var googleSubjectHash: String?
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor final class Gateway {
    static let logOffRoute = "auth/log-off"
    private(set) var identity: Credential?
    private(set) var active = true
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    var onExpired: (() -> Void)?
    var account: String { identity?.user ?? "" }

    init(_ identity: Credential? = nil) { self.identity = identity }
    func close() {
        active = false
        identity = nil
        session.invalidateAndCancel()
    }
    func check() throws {
        try Task.checkCancellation()
        guard active else { throw CancellationError() }
        if let expiry = identity?.expiry, expiry <= Date() {
            onExpired?()
            throw Issue.access
        }
    }
    func request(_ route: String, method: String, query: [String: String] = [:]) throws -> URLRequest {
        try check()
        let isUpload = route.hasPrefix("s3/") || route == "net-disk/createFile"
        let host = isUpload ? Setup.uploadHost : Setup.host
        guard !host.isEmpty, !Setup.package.isEmpty, !route.isEmpty else { throw Issue("Check the service configuration.") }
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.path = route.hasPrefix("/") ? route : Setup.value("API_PREFIX") + "/" + route
        let fields = query.filter { $0.key != "input" }
        if !fields.isEmpty {
            c.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = c.url else { throw Issue.invalid }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        req.httpMethod = method
        if let token = identity?.token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return req
    }
    func unpack(_ data: Data, _ response: URLResponse, route: String) throws -> Any {
        // A successful log-off invalidates the credential used to send the request.
        guard active else { throw CancellationError() }
        if route != Self.logOffRoute { try check() }
        guard let http = response as? HTTPURLResponse else { throw Issue.invalid }
        let env = (try? JSONSerialization.jsonObject(with: data)) as? Map
        let code = number(env?["code"])
        if [401,403].contains(http.statusCode) || code == 401 || code == 403 {
            if identity != nil && (http.statusCode == 401 || code == 401) { onExpired?() }
            throw Issue("This account is not authorized for that action.", denied: true)
        }
        if route == Self.logOffRoute {
            guard (200...299).contains(http.statusCode),
                  env?["code"] is NSNumber, code == 0,
                  let confirmed = env?["data"] as? NSNumber,
                  CFGetTypeID(confirmed) == CFBooleanGetTypeID(), confirmed.boolValue else {
                throw Issue.deletionUnconfirmed
            }
            return true
        }
        let apple = route == "auth/apple-login" || route == "/app-api/member/auth/refresh-token"
        guard (200...299).contains(http.statusCode), code == 0 || (apple && code == 200) else {
            if route == "auth/apple-login" || route == "auth/google-login" {
                // Keep HTTP failures distinct from errors in a successful HTTP response.
                let detail = code.map { ", code \($0)" } ?? ""
                throw Issue("Sign-in failed (HTTP \(http.statusCode)\(detail)). Try again later.")
            }
            if code == 409 || http.statusCode == 409 { throw Issue("This folder is still syncing. Try again shortly.") }
            throw Issue("Request failed (\(code.map(String.init) ?? String(http.statusCode))). Try again.")
        }
        return env?["data"] ?? NSNull()
    }
    // Batch requests can contain dictionaries inside lists. Keep field values intact.
    static func requestFields(_ value: Any) -> Any {
        if let fields = value as? Map {
            return fields.filter { $0.key != "input" }.mapValues(requestFields)
        }
        if let items = value as? [Any] { return items.map(requestFields) }
        return value
    }
    func call(_ route: String, _ method: String = "GET", _ query: [String:String] = [:], body: Any? = nil) async throws -> Any {
        var req = try request(route, method: method, query: query)
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: Self.requestFields(body))
        }
        let (data, response) = try await session.data(for: req)
        return try unpack(data, response, route:route)
    }
    func logOffRequest() throws -> URLRequest {
        guard identity != nil else { throw Issue.access }
        return try request(Self.logOffRoute,method:"POST")
    }
    func logOff() async throws {
        let request = try logOffRequest()
        do {
            let (data, response) = try await session.data(for:request)
            _ = try unpack(data,response,route:Self.logOffRoute)
        } catch is URLError {
            throw Issue.deletionUnconfirmed
        }
    }
    func profile() async throws -> Map {
        guard let info = try await call("user/get","GET",["userId":account]) as? Map else { throw Issue.invalid }
        let id = str(info["userId"]) ?? str(info["id"])
        guard id == nil || id == account, info["rightExpireTime"] != nil || id == account else { throw Issue.invalid }
        return info
    }
    func release() async throws -> Map {
        guard !Setup.tenant.isEmpty else { throw Issue("Missing release package name.") }
        let lang = Locale.preferredLanguages.first(where: { !$0.isEmpty }) ?? "en"
        let q = ["name":Setup.tenant,"platform":"IOS","userId":account,"version":Setup.version,
                 "time":TimeZone.current.identifier,"lang":lang]
        guard let data = try await call("release-package/getV2","GET",q) as? Map else { throw Issue.invalid }
        return data
    }
}
