import Foundation
import CryptoKit
import Security

// Talks to the AD Player that runs inside describealign_ultimate.py on the PC (port 5021).
// It uses the same addresses the /play web page uses, so nothing new is needed on the PC.

enum APIError: LocalizedError {
    case server(String)
    case badAddress
    case network
    case signIn(String)
    case networkWhy(String)

    var errorDescription: String? {
        switch self {
        case .server(let message): return message
        case .signIn(let message): return message
        case .badAddress: return "The address of the PC doesn't look right. Check it in Settings."
        case .network: return "Couldn't reach the PC. Is it turned on, and is this phone on the home Wi-Fi?"
        case .networkWhy(let why): return "Couldn't reach the PC: \(why)"
        }
    }
}

struct API {
    /// The start of the message for an error status, and the message for an answer that isn't the PC's.
    static let statusError = "The PC answered with an error "
    static let oddAnswer = "The PC sent something this app didn't expect. Make sure the app on the PC is up to date."
    /// The message isn't the PC's own "no": an error status (a proxy's page with the PC off) or an answer it didn't send.
    static func notThePC(_ message: String) -> Bool { message.hasPrefix(statusError) || message == oddAnswer }

    let base: URL

    /// This phone's sign-in (from the PC, after signing in with the Emby user name and password). Sent with every request.
    static var token: String = Keychain.get("token") ?? ""
    /// Called when the PC says to sign in (again).
    static var signInNeeded: (@MainActor () -> Void)?
    /// The address typed in (away from home), and what to do when a home address stops answering (the phone has left
    /// home, or its Wi-Fi is fading): the request is tried again there, and the app checks which address to use.
    static var awayBase: URL?
    static var homeFailed: ((URL) -> Void)?

    /// A home address (not the one typed in): it answers at once on the home network.
    var onHome: Bool { API.awayBase.map { $0 != base } ?? false }

    /// The same request at the address typed in, when this home address didn't answer - for a GET, or a request that
    /// never reached the PC.
    private func retryAway(_ request: URLRequest, _ e: URLError) -> URLRequest? {
        guard onHome, let away = API.awayBase else { return nil }
        let gone: [URLError.Code] = [.timedOut, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed]
        guard gone.contains(e.code) else { return nil }
        API.homeFailed?(base)
        let unsent = e.code == .cannotConnectToHost || e.code == .notConnectedToInternet || e.code == .cannotFindHost || e.code == .dnsLookupFailed
        guard request.httpMethod ?? "GET" == "GET" || unsent, let u = request.url?.absoluteString else { return nil }
        let rest = String(u.dropFirst(base.absoluteString.count))
        guard u.hasPrefix(base.absoluteString), let nu = URL(string: away.absoluteString + rest) else { return nil }
        var r = request
        r.url = nu
        r.timeoutInterval = 25
        return r
    }

    /// On a home address: a few seconds without an answer means the phone has left home (not 25 seconds of waiting).
    private func timed(_ r: URLRequest) -> URLRequest {
        guard onHome else { return r }
        var r = r
        r.timeoutInterval = 5
        return r
    }

    /// No cookies at all: the PC's sign-in cookie (for the web page) is never kept or sent by the app.
    static func noCookies(_ c: URLSessionConfiguration) {
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
    }

    /// For trying home addresses: no sign-in, no cookies, and no following a redirect somewhere else.
    private static let quick: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2.5
        c.timeoutIntervalForResource = 3
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        noCookies(c)
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// Asks quickly whether the PC is at this address, without the sign-in (used to find it on the home Wi-Fi).
    /// Nil if it didn't answer.
    func quickMe(_ query: [String: String?] = [:]) async -> Me? {
        var r = URLRequest(url: url("api/play/me", query))
        r.httpShouldHandleCookies = false
        guard let result = try? await API.quick.data(for: r),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Me.self, from: result.0)
    }

    /// An address on the home network (or this phone): 10.x, 172.16-31.x, 192.168.x, 127.x, localhost, a .local
    /// name, or a name without a dot. Only these get plain http when typed without http:// or https://.
    static func lan(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h.isEmpty || h == "localhost" || h.hasSuffix(".local") { return true }
        let n = h.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if n.count == 4, n.allSatisfy({ $0 != nil && (0...255).contains($0!) }) {
            let x = n[0]!, y = n[1]!
            return x == 10 || x == 127 || (x == 172 && (16...31).contains(y)) || (x == 192 && y == 168)
        }
        return !h.contains(".") && !h.contains(":")
    }

    /// The host of typed text, before anything is added to it.
    private static func typedHost(_ s: String) -> String {
        var h = s
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        h = String(h.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        h = String(h.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
        if h.hasPrefix("["), let end = h.firstIndex(of: "]") { return String(h[h.index(after: h.startIndex)..<end]) }
        if let colon = h.lastIndex(of: ":") { h = String(h[..<colon]) }
        return h
    }

    /// "192.168.1.20" or "192.168.1.20:5021" or "http://mypc:5021/play" -> http://192.168.1.20:5021;
    /// "player.example.com" -> https://player.example.com (plain http only for an address at home)
    static func normalise(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        let lower = s.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") { s = (lan(typedHost(s)) ? "http://" : "https://") + s }
        guard var parts = URLComponents(string: s), let host = parts.host, !host.isEmpty else { return nil }
        // the PC at home (an IP address or a name without dots) is on port 5021; a web address is used as typed
        // (its own port, or the normal one - https or a forwarded port 80)
        let local = host.allSatisfy { $0.isNumber || $0 == "." } || !host.contains(".") || host.hasSuffix(".local") || host.hasSuffix(".lan")
        if parts.port == nil && local && parts.scheme == "http" { parts.port = 5021 }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// The addresses to try for what was typed: as it is, then (an address at home with no port) on port 5021 too.
    static func candidates(_ text: String) -> [URL] {
        guard let u = normalise(text) else { return [] }
        var out = [u]
        if var parts = URLComponents(url: u, resolvingAgainstBaseURL: false), parts.port == nil, parts.scheme == "http",
           lan(parts.host ?? "") {
            parts.port = 5021
            if let alt = parts.url { out.append(alt) }
        }
        return out
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        noCookies(c)
        return URLSession(configuration: c, delegate: SameHostRedirect(), delegateQueue: nil)
    }()

    func url(_ path: String, _ query: [String: String?] = [:]) -> URL {
        let full = base.appendingPathComponent(path)
        guard var parts = URLComponents(url: full, resolvingAgainstBaseURL: false) else { return full }
        var items: [URLQueryItem] = []
        for (key, value) in query {
            if let value = value { items.append(URLQueryItem(name: key, value: value)) }
        }
        if !items.isEmpty { parts.queryItems = items }
        return parts.url ?? full
    }

    /// A link the PC gave back, like /api/play/listen/hls/<key>/index.m3u8
    func media(_ path: String) -> URL? {
        URL(string: path, relativeTo: base)?.absoluteURL
    }

    /// What went wrong, in words someone can act on.
    static func explain(_ e: URLError) -> APIError {
        if e.networkUnavailableReason == .cellular {
            return .networkWhy("mobile data is turned off for AD Player. In the iPhone's Settings, open Apps, then AD Player, and turn on Mobile Data (on older iPhones: Settings, Mobile Data, AD Player).")
        }
        switch e.code {
        case .notConnectedToInternet, .dataNotAllowed:
            return .networkWhy("this iPhone has no internet connection right now - or mobile data is turned off for AD Player (Settings, Apps, AD Player, Mobile Data).")
        case .cannotFindHost, .dnsLookupFailed:
            return .networkWhy("the iPhone couldn't find that address. Check its spelling in Settings.")
        case .timedOut:
            return .networkWhy("it took too long to answer. On the home Wi-Fi, use the PC's own address (like 192.168.2.10).")
        case .appTransportSecurityRequiresSecureConnection:
            return .networkWhy("this address needs https. Type it with https:// in Settings.")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return .networkWhy("the secure (https) connection failed.")
        default:
            return .networkWhy(e.localizedDescription)
        }
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String?] = [:], as type: T.Type) async throws -> T {
        var request = URLRequest(url: url(path, query))
        request.httpShouldHandleCookies = false
        if !API.token.isEmpty { request.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
        return try await send(request, as: type)
    }

    /// The answer as it came (for pages with many fields, read as a dictionary).
    func raw(_ path: String, _ query: [String: String?] = [:]) async throws -> Data {
        var request = URLRequest(url: url(path, query))
        request.httpShouldHandleCookies = false
        if !API.token.isEmpty { request.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
        do { return try await API.session.data(for: timed(request)).0 }
        catch let e as URLError {
            if let r = retryAway(request, e) {
                do { return try await API.session.data(for: r).0 } catch let e2 as URLError { throw API.explain(e2) }
            }
            throw API.explain(e)
        }
    }

    /// An admin button on the PC (a form): what it says (or why it can't), whatever the answer's status; and whether it went.
    func adminPostForm(_ path: String, _ form: [String: String]) async -> (String, Bool) {
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        let data = (body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return await adminSend(path, data, "application/x-www-form-urlencoded; charset=utf-8")
    }

    /// The same, sending JSON (the PC's addresses that read JSON).
    func adminPost(_ path: String, json: Any) async -> (String, Bool) {
        let data = try? JSONSerialization.data(withJSONObject: json)
        return await adminSend(path, data, "application/json")
    }

    /// One piece of a file being sent to the PC: what it answered, or nil when it couldn't be reached.
    func adminPiece(_ path: String, _ args: [(String, String)], _ body: Data) async -> [String: Any]? {
        // (every sign encoded: a "+" in a file's name would arrive as a space)
        let enc = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        guard var parts = URLComponents(url: url(path), resolvingAgainstBaseURL: false) else { return nil }
        parts.percentEncodedQuery = args.map { enc($0.0) + "=" + enc($0.1) }.joined(separator: "&")
        guard let u = parts.url else { return nil }
        var request = URLRequest(url: u)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        if !API.token.isEmpty { request.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.httpBody = body
        guard let (data, _) = try? await API.session.data(for: request) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// (kept for the first Admin screen's calls)
    func adminPost(_ path: String, _ form: [String: String]) async -> String { await adminPostForm(path, form).0 }

    private func adminSend(_ path: String, _ body: Data?, _ type: String) async -> (String, Bool) {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        if !API.token.isEmpty { request.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (data, resp) = try await API.session.data(for: request)
            let ok = ((resp as? HTTPURLResponse)?.statusCode ?? 500) < 400
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if let e = o?["error"] as? String, !e.isEmpty { return (e, false) }
            let m = (o?["message"] as? String) ?? (String(data: data, encoding: .utf8).map { $0.count < 200 && !$0.contains("<") ? $0 : "" } ?? "")
            return (m.isEmpty ? "Done." : m, ok)
        } catch {
            return ("Couldn't reach the PC.", false)
        }
    }

    /// token: another sign-in to send instead of this phone's own (a sign-out kept for later).
    func post<T: Decodable>(_ path: String, _ form: [String: String], token: String? = nil, as type: T.Type) async throws -> T {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        let t = token ?? API.token
        if !t.isEmpty { request.setValue(t, forHTTPHeaderField: "X-ADP-Token") }
        request.httpShouldHandleCookies = false
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        let encoded = (body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        request.httpBody = encoded.data(using: .utf8)
        return try await send(request, as: type)
    }

    private func send<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let result: (Data, URLResponse)
        do {
            result = try await API.session.data(for: timed(request))
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError {
            guard let r = retryAway(request, e) else { throw API.explain(e) }
            do { result = try await API.session.data(for: r) } catch let e2 as URLError { throw API.explain(e2) }
        } catch {
            throw APIError.network
        }
        let data = result.0
        if let http = result.1 as? HTTPURLResponse, http.statusCode == 401 {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = (object?["error"] as? String) ?? "Please sign in."
            if let hook = API.signInNeeded { Task { @MainActor in hook() } }
            throw APIError.signIn(message)
        }
        if let http = result.1 as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.server(API.statusError + "(\(http.statusCode)). Is the AD Player port turned on in the app's settings?")
        }
        // the PC reports problems as {"error": "..."}
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["error"] as? String, !message.isEmpty {
            throw APIError.server(message)
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw APIError.server(API.oddAnswer)
        }
    }
}

// MARK: - What the PC sends back

/// A server with no videos, only sound to listen to (all of it audio description): nothing about pictures, subtitles or
/// what has description and what hasn't; "watched" is "finished" there, and "watching" "listening".
enum OnlySound {
    static var on = false
    static func words(_ t: String, _ title: Bool? = nil) -> String {
        guard on || title == true else { return t }
        return t.replacingOccurrences(of: "watching", with: "listening").replacingOccurrences(of: "watched", with: "finished")
            .replacingOccurrences(of: "Watched", with: "Finished").replacingOccurrences(of: "WATCHING", with: "LISTENING")
    }
}

/// Who is signed in on this phone, and about the PC.
struct Me: Decodable {
    let signedIn: Bool?
    let name: String?
    let role: String?
    let away: Bool?
    let loginNeeded: Bool?
    let serverID: String?
    let homeURLs: [String]?
    /// The answer to the home-address check (asked with ?nonce=...&kid=...).
    var lanProof: String? = nil
    /// The key for that check (asked with ?lan_key=1 and the sign-in, over the address typed in).
    var lanProofID: String? = nil
    var lanProofKey: String? = nil
    /// How she sees the screen (PC 2.31.0): "none" (the audio-only layout), "low" or "full" - kept on the PC
    var sight: String? = nil
    var sightChosen: Bool? = nil
    var sightOpts: SightOpts? = nil
    /// Runs the server (the public server says so): may open its settings page from the player.
    var admin: Bool? = nil
    /// An admin of the PC app (Settings on the PC, AD Player: Admins): Admin in Settings - the app's own screen.
    var pcAdmin: Bool? = nil
    /// (PC 2.65.0) may delete: shows and movies (Emby's own right), books (Audiobookshelf's)
    var canDelete: CanDelete? = nil
    /// (PC 2.67.0) what a title in a list has, and whether choosing it starts it or opens its About page
    var listPrefs: ListPrefs? = nil
    /// (PC 2.68.0) start with audio description or the usual sound track, and the sound language
    var playPrefs: PlayPrefs? = nil
    /// (PC 2.71.0) the people always let control playing together that this person starts (lower-case names)
    var tgAllow: [String]? = nil
    /// (AD Player Server 0.5.1) it has no videos, only sound to listen to
    var audioOnly: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case name, role, away, sight, admin
        case audioOnly = "audio_only"
        case pcAdmin = "pc_admin"
        case canDelete = "can_delete"
        case listPrefs = "list_prefs"
        case playPrefs = "play_prefs"
        case tgAllow = "tg_allow"
        case sightChosen = "sight_chosen"
        case sightOpts = "sight_opts"
        case signedIn = "signed_in"
        case loginNeeded = "login_needed"
        case serverID = "server_id"
        case homeURLs = "home_urls"
        case lanProof = "lan_proof"
        case lanProofID = "lan_proof_id"
        case lanProofKey = "lan_proof_key"
    }
}

struct SightOpts: Codable, Equatable {
    var size: String? = nil        // normal / large / larger / largest
    var screen: String? = nil      // dark / light / yellow
    var video: Bool? = nil
    var focus: Bool? = nil
    var still: Bool? = nil
    var posters: Bool? = nil
}

struct SightResponse: Decodable {
    let sight: String?
    let sightChosen: Bool?
    let sightOpts: SightOpts?
    enum CodingKeys: String, CodingKey {
        case sight
        case sightChosen = "sight_chosen"
        case sightOpts = "sight_opts"
    }
}

struct LoginResponse: Decodable {
    let message: String
    let token: String?
    var lanProofID: String? = nil
    var lanProofKey: String? = nil

    enum CodingKeys: String, CodingKey {
        case message, token
        case lanProofID = "lan_proof_id"
        case lanProofKey = "lan_proof_key"
    }
}

/// Never follows a redirect (the home-address check: on someone else's Wi-Fi that address can be anyone).
final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Follows a redirect, but the sign-in only goes along to the same address (and never from https to http).
final class SameHostRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var r = request
        let from = task.originalRequest?.url
        let same = from?.host?.lowercased() == request.url?.host?.lowercased() && from?.port == request.url?.port
        let downgrade = from?.scheme == "https" && request.url?.scheme != "https"
        if !same || downgrade { r.setValue(nil, forHTTPHeaderField: "X-ADP-Token") }
        r.httpShouldHandleCookies = false
        completionHandler(r)
    }
}

/// The home-address check (as the Android app does it): at sign-in the PC gives this phone a key, over the address
/// typed in. On the home Wi-Fi, a home address is only used (and sent the sign-in) once it answers a random
/// question (nonce) with that key: HMAC-SHA256, in hex. Only this PC and this phone know the key.
enum LanProof {
    private static var cachedID: String?
    private static var cachedKey: String?

    static var id: String {
        if cachedID == nil { cachedID = Keychain.get("lan_id") ?? "" }
        return cachedID ?? ""
    }
    static var key: String {
        if cachedKey == nil { cachedKey = Keychain.get("lan_key") ?? "" }
        return cachedKey ?? ""
    }
    static var has: Bool { !id.isEmpty && !key.isEmpty }

    static func remember(id newID: String?, key newKey: String?) {
        guard let i = newID, let k = newKey, !i.isEmpty, !k.isEmpty else { return }
        Keychain.set("lan_id", i)
        Keychain.set("lan_key", k)
        cachedID = i
        cachedKey = k
    }

    static func forget() {
        Keychain.set("lan_id", nil)
        Keychain.set("lan_key", nil)
        cachedID = ""
        cachedKey = ""
    }

    /// 16 random bytes, in hex.
    static func nonce() -> String {
        var b = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, b.count, &b) != errSecSuccess {
            var g = SystemRandomNumberGenerator()
            for i in b.indices { b[i] = UInt8.random(in: 0...255, using: &g) }
        }
        return b.map { String(format: "%02x", $0) }.joined()
    }

    static func expected(_ nonce: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(nonce.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// Whether the answer is right (compared in constant time).
    static func matches(_ proof: String?, nonce: String) -> Bool {
        guard has, let p = proof?.lowercased() else { return false }
        let a = Array(p.utf8), b = Array(expected(nonce).utf8)
        guard a.count == b.count, !a.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in a.indices { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}

/// Playing together: what the PC says about the shared clock.
struct Room: Decodable, Equatable {
    let id: String?
    let kind: String?
    let item: String?
    let title: String?
    let iseq: Int?
    let run: Bool?
    let want: Bool?
    let waiting: Bool?
    let hold: [String]?
    let pos: Double?
    let rate: Double?
    let runtime: Double?
    let hasNext: Bool?
    let by: String?
    let role: String?
    let msg: String?
    let msgBy: String?
    let msgSeq: Int?
    let others: [String]?
    let notReady: [String]?
    let gone: Bool?
    let left: Bool?
    /// (PC 2.76.0) gone because it's over (stopped for everyone, or finished) - not to be joined again
    var over: Bool? = nil
    let jseq: Int?
    /// (PC 2.44.0) one line saying what's going on, what each phone is doing, and what happened lately
    let status: String?
    let pausedBy: String?
    let people: [TogetherPerson]?
    let events: [TogetherEvent]?
    /// (PC 2.48.79) the room's clock: the PC's time now, and the place it is at from go_at (the moment everyone starts
    /// together, a little ahead; 0 when paused)
    let srv: Double?
    let goAt: Double?
    let pos0: Double?
    /// (PC 2.62.0) who's in it - a TV says which TV it is
    let members: [TogetherMember]?
    /// (PC 2.71.0) who controls it (the one who started it), whether this phone may, and whether it's this person's
    let owner: String?
    let canControl: Bool?
    let isOwner: Bool?

    enum CodingKeys: String, CodingKey {
        case id, kind, item, title, iseq, run, want, waiting, hold, pos, rate, runtime, by, role, msg, others, gone, left, over, jseq
        case status, people, events, srv, pos0, members, owner
        case canControl = "can_control"
        case isOwner = "is_owner"
        case goAt = "go_at"
        case pausedBy = "paused_by"
        case hasNext = "has_next"
        case msgBy = "msg_by"
        case msgSeq = "msg_seq"
        case notReady = "not_ready"
    }
}

struct TogetherMember: Decodable, Equatable, Hashable {
    let name: String?
    let tv: String?
}

/// Control only (PC 2.95.0): how it goes with what a partner plays, for someone controlling it without listening.
struct RemoteState: Decodable, Equatable {
    var id: String? = nil
    var kind: String? = nil
    var item: String? = nil
    var title: String? = nil
    var run: Bool? = nil
    var rate: Double? = nil
    /// where it plays: "Ann's TV"
    var on: String? = nil
    var status: String? = nil
    var playing: Bool? = nil
    var pos: Double? = nil
    var runtime: Double? = nil
    var chapter: String? = nil
    var hasNext: Bool? = nil
    var hasPrev: Bool? = nil
    var gone: Bool? = nil
    var msg: String? = nil
    enum CodingKeys: String, CodingKey {
        case id, kind, item, title, run, rate, on, status, playing, pos, runtime, chapter, gone, msg
        case hasNext = "has_next"
        case hasPrev = "has_prev"
    }
}

struct TogetherPerson: Decodable, Equatable, Hashable {
    let name: String
    let state: String?
    let stateText: String?
    let me: Bool?
    /// (PC 2.71.0) the person, as a key; may they control it; is it the one who controls it
    let who: String?
    let control: Bool?
    let owner: Bool?
    enum CodingKeys: String, CodingKey {
        case name, state, me, who, control, owner
        case stateText = "state_text"
    }
}

struct TogetherEvent: Decodable, Equatable, Hashable {
    let ago: Int?
    let text: String
    // (how long ago changes every second: not counted, so the screens aren't redrawn every second)
    static func == (a: TogetherEvent, b: TogetherEvent) -> Bool { a.text == b.text }
    func hash(into h: inout Hasher) { h.combine(text) }
}

struct Invite: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let by: String
    let kind: String
    let names: [String]?
    let invited: Bool?
    let invitedBy: String?
    let invitedAgo: Int?
    let tv: Bool?
    let mine: Bool?
    let dev: String?
    /// (PC 2.76.0) a play together partner's playing it (on that show, film or book), and whether it's heard ("audio")
    var partner: Bool? = nil
    var mode: String? = nil
    var item: String? = nil
    /// (PC 2.95.0) this person may control it - also without joining to listen
    var control: Bool? = nil
    enum CodingKeys: String, CodingKey {
        case id, title, by, kind, names, invited, tv, dev, partner, mode, item, control
        case mine = "self"
        case invitedBy = "invited_by"
        case invitedAgo = "invited_ago"
    }

    /// "Ann invites you to watch … together (with Bob)." or "Ann is playing … together."
    var line: String {
        let w = (kind == "book" ? "listen to " : "watch ") + title
        let others = (names ?? []).filter { $0 != by }
        if partner == true {
            let heard = kind == "book" || mode == "audio"
            return "\(by) is \(heard || OnlySound.on ? "listening to" : "watching") \(title)" + ((dev ?? "").isEmpty ? "" : " on their \(dev!)") +
                " - you're play together partners. Join to \(kind == "book" ? "listen" : "watch") with them, in step."
        }
        if tv == true { return "Your \(dev ?? "TV") is playing \(title). Join to carry on here, in step with it." }
        if mine == true { return "Take \(title) with you: Join plays it here, in step with the TV." }
        let head = invited == true ? "\(invitedBy ?? by) invites you to \(w) together" : "\(by) is playing \(title) together"
        return head + (others.isEmpty ? "." : " (with \(others.joined(separator: ", "))).")
    }
}

/// Someone who can be invited to play together (only people who can sign in to the player).
struct Person: Decodable, Identifiable, Hashable {
    let name: String
    let online: Bool?
    let notify: Bool?
    var id: String { name }
}

struct TgAllowAnswer: Decodable {
    let tgAllow: [String]?
    enum CodingKeys: String, CodingKey { case tgAllow = "tg_allow" }
}

struct PeopleResponse: Decodable {
    let people: [Person]
}

/// Play together partners on a show, film or book (PC 2.76.0): whenever either plays it, the other can join.
struct Partner: Decodable, Identifiable, Hashable {
    let id: String
    let kind: String
    let key: String
    let title: String
    let partner: String
    let on: Bool?
    let askedMe: Bool?
    let waiting: Bool?
    let keepUpdated: Bool?
    let partnerKeepsUpdated: Bool?
    /// Books: where I was is bookmarked before my place is moved up (PC 2.94.0; nil from one before it)
    let savePlace: Bool?
    enum CodingKeys: String, CodingKey {
        case id, kind, key, title, partner, on, waiting
        case askedMe = "asked_me"
        case keepUpdated = "keep_updated"
        case partnerKeepsUpdated = "partner_keeps_updated"
        case savePlace = "save_place"
    }
}

struct PartnersResponse: Decodable {
    let partners: [Partner]
}

/// What the PC says to "this is playing here": a room, when someone has joined it.
struct HereAnswer: Decodable {
    let room: Room?
}

struct InvitesResponse: Decodable {
    let rooms: [Invite]
}

struct Device: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let user: String?
    let playing: String?
    /// (PC 2.44.0) when this person last played on it (seconds), and an Apple TV that has to be paired first
    let last: Double?
    let pair: Bool?
    /// (PC 2.50.0) a TV with the AD Player app on it (it opens by itself and plays there), and its address
    var adplayer: Bool? = nil
    var ip: String? = nil
}

struct DevicesResponse: Decodable {
    let devices: [Device]
    let other: [String]?
}

struct Item: Decodable, Identifiable, Hashable {
    let id: String
    let type: String?
    let label: String
    let length: String?
    let played: Bool?
    let resume: String?
    let resumeTicks: Double?
    let hasAD: Bool?
    var favorite: Bool? = nil
    var requested: Bool? = nil
    var count: Int? = nil
    var text: String? = nil
    var date: String? = nil
    /// How much of a show or season has description (nil: all of it, or not known; 0: none of a season).
    var adPct: Int? = nil
    /// Only sound, no video: that is its audio description.
    var audioOnly: Bool? = nil
    /// The letter it's under in a list by title.
    var az: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, type, label, length, played, resume, favorite, requested, count, text, date, az
        case audioOnly = "audio_only"
        case resumeTicks = "resume_ticks"
        case hasAD = "has_ad"
        case adPct = "ad_pct"
    }

    /// "5 percent described" for a show or season only partly described; "without description" when none of it is.
    var adPart: String {
        if let p = adPct, p > 0 { return "\(p) percent described" }
        return hasAD == false || adPct == 0 ? "without description" : ""
    }

    /// What VoiceOver reads for the row, e.g. "Friends, season 4 episode 2: The One with the Cat, 22 minutes, resumes at 5 minutes"
    var spoken: String {
        if type == "Series" {
            return [label, (count ?? 0) > 0 ? "\(count!) seasons" : "", adPart]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        if type == "Season" {
            return [label, (count ?? 0) > 0 ? "\(count!) episodes" : "", adPart, played == true ? OnlySound.words("watched", audioOnly) : ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        var parts = [label]
        if let length = length, !length.isEmpty { parts.append(length) }
        if let resume = resume, !resume.isEmpty { parts.append("resumes at \(resume)") }
        if played == true { parts.append(OnlySound.words("watched", audioOnly)) }
        if hasAD == false { parts.append("without description") }
        return parts.joined(separator: ", ")
    }

    var canResume: Bool { (resumeTicks ?? 0) > 0 && !(resume ?? "").isEmpty }
}

struct ItemsResponse: Decodable {
    let items: [Item]
}

struct MessageResponse: Decodable {
    let message: String
}

struct ListPrefs: Codable, Equatable {
    var books: [String]?
    var video: [String]?
    var booksOpen: String?
    var videoOpen: String?
    enum CodingKeys: String, CodingKey {
        case books, video
        case booksOpen = "books_open"
        case videoOpen = "video_open"
    }
}

struct PlayPrefs: Codable, Equatable {
    var startAd: Bool?
    var lang: String?
    var langs: [[String]]?
    enum CodingKeys: String, CodingKey {
        case lang, langs
        case startAd = "start_ad"
    }
}

struct PlayPrefsAnswer: Decodable {
    let playPrefs: PlayPrefs?
    enum CodingKeys: String, CodingKey { case playPrefs = "play_prefs" }
}

struct ListPrefsAnswer: Decodable {
    let listPrefs: ListPrefs?
    enum CodingKeys: String, CodingKey { case listPrefs = "list_prefs" }
}

struct CanDelete: Decodable {
    let video: Bool?
    let books: Bool?
}

/// One thing that can be deleted from a page (PC 2.65.0): what, how many, and the words for it.
struct DeleteChoice: Decodable, Identifiable {
    let scope: String
    let id: String
    let label: String
    let detail: String
    let count: Int
}

struct DeleteWhat: Decodable {
    let choices: [DeleteChoice]?
}

/// An episode's show and season (from api/play/info), for "Back to <show>, Season <n>".
struct EpisodeInfo: Decodable {
    let type: String?
    let seasonID: String?
    let seriesID: String?
    let seriesName: String?
    let seasonName: String?
    let se: Int?

    enum CodingKeys: String, CodingKey {
        case type, se
        case seasonID = "season_id"
        case seriesID = "series_id"
        case seriesName = "series_name"
        case seasonName = "season_name"
    }
}

/// The episode playing: its show and season.
struct EpInfo: Hashable {
    let id: String
    let seriesID: String
    let seasonID: String
    let series: String
    let season: String
    var backLabel: String { "Back to " + (series.isEmpty ? "" : "\(series), ") + season }
    var listTitle: String { (series.isEmpty ? "" : "\(series), ") + season }
}

struct NextResponse: Decodable {
    let item: Item?
}

struct TVStatus: Decodable, Equatable {
    let playing: Bool
    let paused: Bool?
    let text: String
    let ad: Bool?
    let hasAD: Bool?
    let hasNext: Bool?
    let title: String?
    let posTicks: Double?
    let runTicks: Double?
    // when an audiobook is playing on the TV
    let book: Bool?
    let bookID: String?
    let hasPrev: Bool?
    let sleepVal: String?
    /// (what plays on the TV: its show and season, for "Back to ...")
    var itemID: String? = nil

    enum CodingKeys: String, CodingKey {
        case playing, paused, text, ad, title, book
        case itemID = "item_id"
        case hasAD = "has_ad"
        case hasNext = "has_next"
        case posTicks = "pos_ticks"
        case runTicks = "run_ticks"
        case bookID = "book_id"
        case hasPrev = "has_prev"
        case sleepVal = "sleep_val"
    }
}

// MARK: - Audiobooks (from Audiobookshelf, through the PC)

/// One row of an audiobook list: a book, a series, an author or a chapter.
struct BookItem: Decodable, Identifiable, Hashable {
    let id: String
    let type: String
    let label: String
    let author: String?
    let narrator: String?
    let series: String?
    let length: String?
    let chapters: Int?
    let resume: String?
    let pct: Int?
    let finished: Bool?
    let count: Int?
    let book: String?
    let bookTitle: String?
    let start: Double?
    let at: String?
    /// A chapter's number (none for the credits - `credits`)
    var num: Int? = nil
    var credits: Bool? = nil
    /// (PC 2.67.0) its length in seconds (for marking it finished)
    var duration: Double? = nil

    enum CodingKeys: String, CodingKey {
        case id, type, label, author, narrator, series, length, chapters, resume, pct, finished, count, book, start, at, num, credits, duration
        case bookTitle = "book_title"
    }

    var canResume: Bool { !(resume ?? "").isEmpty }

    /// What VoiceOver reads, worded like the web page:
    /// "The Hobbit, by J.R.R. Tolkien, read by Andy Serkis, 10 hours 25 minutes, 35 percent done, resumes at 3 hours 2 minutes"
    var spoken: String {
        switch type {
        case "BookSeries", "BookAuthor":
            guard let n = count, n > 0 else { return label }
            return "\(label), \(Speak.count(n, "book"))"
        case "Chapter":
            let number = num ?? ((Int(id.split(separator: "|").last ?? "") ?? 0) + 1)
            let lower = label.lowercased()
            let name = (credits == true || lower.hasPrefix("chapter") || lower.hasPrefix("part")) ? label : "Chapter \(number): \(label)"
            return name + (at.map { ", starts at \($0)" } ?? "")
        default:
            var parts = [label]
            if let a = author, !a.isEmpty { parts.append("by \(a)") }
            if let n = narrator, !n.isEmpty { parts.append("read by \(n)") }
            if let s = series, !s.isEmpty { parts.append(s) }
            if let l = length, !l.isEmpty { parts.append(l) }
            if canResume {
                parts.append(((pct ?? 0) > 0 ? "\(pct ?? 0) percent done, " : "") + "resumes at \(resume ?? "")")
            } else if finished == true {
                parts.append("finished")
            }
            return parts.joined(separator: ", ")
        }
    }
}

struct BookItemsResponse: Decodable {
    let items: [BookItem]
}

struct BookChapter: Codable, Hashable {
    let start: Double
    let end: Double
    let title: String
    /// Its chapter number, out of `of` - none for the opening / end credits (`credits`). An older PC sends neither.
    var num: Int? = nil
    var of: Int? = nil
    var credits: Bool? = nil
    var known: Bool { num != nil || credits == true }
}

extension Array where Element == BookChapter {
    /// Chapters with no numbers from the PC (a copy downloaded before it gave them): numbered here the PC's way - the
    /// opening / end credits ("Opening Credits", "Intro", "Outro"; or a first / last part under a minute or so named
    /// only by a number) get no number, the rest are 1, 2, 3; a part named only by its number is "Chapter 1"...
    func numbered(_ dur: Double) -> [BookChapter] {
        let n = count
        if n == 0 || contains(where: { $0.known }) { return self }
        func has(_ t: String, _ re: String) -> Bool { t.range(of: re, options: [.regularExpression, .caseInsensitive]) != nil }
        func creditsTitle(_ t: String) -> Bool {
            let l = t.trimmingCharacters(in: .whitespaces).lowercased()
            return has(l, "\\b(opening|open|beginning|closing|end|ending|final)\\s+credits?\\b")
                || has(l, "^\\W*(\\d+\\W*)?(credits?|intro|outro|audible\\s+intro|audible\\s+outro)\\W*$")
        }
        func generic(_ t: String) -> Bool { has(t, "^\\s*(chapter|chap\\.?|track|ch\\.?)?\\s*0*\\d{1,3}\\s*$") }
        func len(_ i: Int) -> Double {
            let s = self[i].start
            let e = self[i].end > s ? self[i].end : (i + 1 < n ? self[i + 1].start : dur)
            return Swift.max(0, e - s)
        }
        var credits = map { creditsTitle($0.title) }
        var byLen = Array<Bool>(repeating: false, count: n)
        if n >= 3 {
            if !credits[0] && generic(self[0].title) && len(0) < 75 { credits[0] = true; byLen[0] = true }
            if !credits[n - 1] && generic(self[n - 1].title) && len(n - 1) < 90 { credits[n - 1] = true; byLen[n - 1] = true }
        }
        let total = credits.filter { !$0 }.count
        var k = 0
        return enumerated().map { i, c in
            if credits[i] {
                let t = byLen[i] ? (i == 0 ? "Opening credits" : "End credits") : c.title
                return BookChapter(start: c.start, end: c.end, title: t, num: nil, of: nil, credits: true)
            }
            k += 1
            return BookChapter(start: c.start, end: c.end, title: generic(c.title) ? "Chapter \(k)" : c.title, num: k, of: total, credits: nil)
        }
    }

    /// "Chapter 3 of 20" - or "Opening credits", with no number.
    func short(_ i: Int) -> String {
        guard indices.contains(i) else { return "" }
        let c = self[i]
        if !c.known { return "Chapter \(i + 1) of \(count)" }
        guard let n = c.num else { return c.title }
        return "Chapter \(n) of \(c.of ?? count)"
    }
    /// As said: "Chapter 3 of 20: The Title." - "Opening credits."
    func spoken(_ i: Int) -> String {
        guard indices.contains(i) else { return "" }
        let c = self[i]
        if c.known && c.num == nil { return "\(c.title)." }
        let plain = c.title.range(of: "^chapter\\s+\\d+$", options: [.regularExpression, .caseInsensitive]) != nil
        return plain ? "\(short(i))." : "\(short(i)): \(c.title)."
    }
}

/// One file of a book. url plays the file as it is; tx is the PC's MP3 version (add ?t=seconds).
struct BookTrack: Codable, Hashable {
    let start: Double
    let duration: Double
    let ino: String
    let mime: String?
    let codec: String?
    let url: String
    let tx: String
}

struct BookDetail: Codable {
    let id: String
    let title: String
    let author: String?
    let narrator: String?
    let duration: Double
    let chapters: [BookChapter]
    let tracks: [BookTrack]
    let position: Double
    let finished: Bool
    let cover: String?
    let segs: [BookSeg]?
    /// the PC says this phone is away from home (the audio quality setting applies), and the bitrate it used
    let away: Bool?
    let abr: Int?
}

/// A piece of a book as the phone fetches it: a part as it is, or 10 minutes of a long file.
struct BookSeg: Codable, Hashable {
    let start: Double
    let duration: Double
    let url: String
}

struct ListenJob: Decodable {
    let id: String
    let state: String
    let progress: Double?
    let error: String?
    let title: String?
    let runtimeTicks: Double?
    let resumeTicks: Double?
    let hasNext: Bool?
    let encodedSeconds: Double?
    let playable: Bool?
    let url: String?
    let fullURL: String?
    let hasAD: Bool?
    /// (PC 2.76.0) made on the go from this second of the video (playing together) - its own time starts there
    var from: Double? = nil
    /// (PC 2.88.0) this phone is away from home (the audio quality setting applies)
    var away: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id, state, progress, error, title, playable, url, from, away
        case fullURL = "full_url"
        case hasAD = "has_ad"
        case runtimeTicks = "runtime_ticks"
        case resumeTicks = "resume_ticks"
        case hasNext = "has_next"
        case encodedSeconds = "encoded_s"
    }
}

// MARK: - Spoken times, worded the same way as the web page

enum Speak {
    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    /// "12 minutes", "1 hour 5 minutes", "40 seconds"
    static func position(_ seconds: Double) -> String {
        let t = Int(max(0, seconds.isFinite ? seconds : 0))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        if h > 0 { return count(h, "hour") + " " + count(m, "minute") }
        if m > 0 { return count(m, "minute") }
        return count(s, "second")
    }

    /// to the second, for Now playing: "1 hour 5 minutes 12 seconds"
    static func exact(_ seconds: Double) -> String {
        let t = Int(max(0, seconds.isFinite ? seconds : 0))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        var p: [String] = []
        if h > 0 { p.append(count(h, "hour")) }
        if m > 0 || h > 0 { p.append(count(m, "minute")) }
        p.append(count(s, "second"))
        return p.joined(separator: " ")
    }

    /// rounded to the minute: "45 minutes", "2 hours 3 minutes"
    static func duration(_ seconds: Double) -> String {
        let m = Int((max(0, seconds.isFinite ? seconds : 0) / 60).rounded())
        if m < 60 { return count(m, "minute") }
        let h = m / 60, r = m % 60
        return count(h, "hour") + (r > 0 ? " " + count(r, "minute") : "")
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: date)
    }

    /// "Playing Friends, season 4 episode 2. 12 minutes in, 10 minutes left. Ends at 9:42 PM."
    static func whereAmI(title: String, position pos: Double, total: Double, paused: Bool, on place: String) -> String {
        var s = "\(paused ? "Paused" : "Playing") \(title)\(place). \(position(pos)) in"
        if total > 0 {
            let left = max(0, total - pos)
            s += ", \(duration(left)) left"
            if !paused { s += ". Ends at \(clock(Date().addingTimeInterval(left)))" }
        }
        return s + "."
    }
}

/// One of her bookmarks in a book (Audiobookshelf's own, so they show in its apps too).
struct BookmarkEntry: Decodable, Identifiable, Hashable {
    let time: Double
    let title: String
    let at: String
    let chapter: String?
    /// Its place in the list: two bookmarks can be at the same time, so the id is the time and the place.
    var index = 0
    var id: String { "\(time)|\(index)" }

    enum CodingKeys: String, CodingKey { case time, title, at, chapter }

    /// The list with each one's place filled in.
    static func numbered(_ list: [BookmarkEntry]) -> [BookmarkEntry] {
        list.enumerated().map { var b = $0.element; b.index = $0.offset; return b }
    }

    /// What VoiceOver reads: the name, where it is, and the chapter when the name doesn't already say it.
    var spoken: String {
        var s = "\(title), at \(at)"
        if let c = chapter, !c.isEmpty, !title.contains(c) { s += ", in \(c)" }
        return s
    }
}

struct BookmarksResponse: Decodable {
    let bookmarks: [BookmarkEntry]
    let message: String?
}

// MARK: - Sort and filter (the shows and movies lists, as on the web page)

/// How a list is sorted and filtered; kept on the phone for each list.
struct ListView: Codable, Equatable {
    var sort = "title"
    var desc = false
    var state = ""
    var fav = false
    var genre = ""
    var rating = ""
    var year = ""

    /// key, name, newest / highest first when chosen
    static let sorts: [(String, String, Bool)] = [
        ("title", "Title", false), ("added", "Date added", true), ("played", "Date played", true),
        ("released", "Release date", true), ("year", "Year", true), ("runtime", "Runtime", false),
        ("critic", "Critic rating", true), ("rating", "Community rating", true), ("parental", "Parental rating", false),
        ("plays", "Plays", true), ("random", "Random", false)]
    static var states: [(String, String)] { [("", "Any"), ("unplayed", OnlySound.words("Not watched")), ("played", OnlySound.words("Watched")), ("resumable", "In progress")] }

    static func ways(_ sort: String) -> (String, String) {
        switch sort {
        case "title": return ("A to Z", "Z to A")
        case "added", "played", "released", "year": return ("Oldest first", "Newest first")
        case "runtime": return ("Shortest first", "Longest first")
        default: return ("Lowest first", "Highest first")
        }
    }

    var filtersOn: Int { [!state.isEmpty, fav, !genre.isEmpty, !rating.isEmpty, !year.isEmpty].filter { $0 }.count }

    var query: [String: String?] {
        var q: [String: String?] = ["sort": sort, "desc": desc ? "1" : "0"]
        if !state.isEmpty { q["state"] = state }
        if fav { q["fav"] = "1" }
        if !genre.isEmpty { q["genre"] = genre }
        if !rating.isEmpty { q["rating"] = rating }
        if !year.isEmpty { q["year"] = year }
        return q
    }

    var summary: String {
        let name = ListView.sorts.first { $0.0 == sort }?.1 ?? "Title"
        let w = ListView.ways(sort)
        var way = desc ? w.1 : w.0
        if sort != "title" { way = way.lowercased() }
        let n = filtersOn
        return "Sort and filter: \(name)" + (sort == "random" ? "" : ", \(way)") + (n > 0 ? ", \(n) filter\(n == 1 ? "" : "s") on" : "")
    }

    static func load(_ kind: String) -> ListView {
        guard let d = UserDefaults.standard.data(forKey: "listview_\(kind)"),
              let v = try? JSONDecoder().decode(ListView.self, from: d) else { return ListView() }
        return v
    }

    func save(_ kind: String) {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "listview_\(kind)") }
    }

    /// The lists that can be sorted and filtered.
    static func applies(_ kind: String) -> Bool {
        ["shows", "movies", "noad_shows", "noad_movies", "favorites_shows", "favorites_movies"].contains(kind)
    }
}

struct FilterChoices: Decodable {
    var genres: [String] = []
    var ratings: [String] = []
    var years: [String] = []

    enum CodingKeys: String, CodingKey { case genres, ratings, years }

    init() {}
    static var empty: FilterChoices { FilterChoices() }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        genres = (try? c.decode([String].self, forKey: .genres)) ?? []
        ratings = (try? c.decode([String].self, forKey: .ratings)) ?? []
        if let ys = try? c.decode([Int].self, forKey: .years) { years = ys.map(String.init) }
        else { years = (try? c.decode([String].self, forKey: .years)) ?? [] }
    }
}


/// A one-time link to the server's settings page (for whoever runs it).
struct AdminLink: Decodable {
    let url: String?
    let error: String?
}

/// A plain answer: a message, or {"ok": true} (used by the phone and the Apple TV app).
struct OKResponse: Decodable {
    let message: String?
    let ok: Bool?
}
