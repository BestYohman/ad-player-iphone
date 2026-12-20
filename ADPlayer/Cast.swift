import Foundation
import Network
import Security

/// Google Cast, spoken directly (no kit from Google to add): the Chromecasts and Google TVs on the network the phone is
/// on (at home or away) are found with Bonjour; the phone tells one to play a link from the PC with Google's own player
/// on the TV (the Default Media Receiver - nothing to register), and is its remote. The Cast device fetches the stream
/// from the PC itself, with links that need no sign-in.
@MainActor
final class CastHub {
    static let shared = CastHub()

    struct Found: Equatable {
        let id: String
        let name: String
        let endpoint: NWEndpoint
    }

    private(set) var found: [Found] = []
    var onChange: (@MainActor () -> Void)?
    private var browser: NWBrowser?

    /// Looks for Cast devices while the app is open.
    func discover(_ on: Bool) {
        if !on { browser?.cancel(); browser = nil; return }
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_googlecast._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { results, _ in
            let list = results.compactMap { r -> Found? in
                guard case let .service(name, _, _, _) = r.endpoint else { return nil }
                var fn = name, id = name
                if case let .bonjour(txt) = r.metadata {
                    if let v = txt["fn"], !v.isEmpty { fn = v }
                    if let v = txt["id"], !v.isEmpty { id = v }
                }
                return Found(id: id, name: fn, endpoint: r.endpoint)
            }.sorted { $0.name.lowercased() < $1.name.lowercased() }
            Task { @MainActor in
                if list != CastHub.shared.found { CastHub.shared.found = list; CastHub.shared.onChange?() }
            }
        }
        b.stateUpdateHandler = { st in
            if case .failed = st { Task { @MainActor in CastHub.shared.browser = nil } }
        }
        b.start(queue: .main)
        browser = b
    }

    func find(_ id: String) -> Found? { found.first { $0.id == id } }
}

/// One Cast device, connected: Google's Cast messages (protobuf frames over TLS, with JSON inside).
@MainActor
final class CastLink {
    static let mediaApp = "CC1AD845"           // Google's Default Media Receiver
    private static let nsConn = "urn:x-cast:com.google.cast.tp.connection"
    private static let nsBeat = "urn:x-cast:com.google.cast.tp.heartbeat"
    private static let nsRecv = "urn:x-cast:com.google.cast.receiver"
    private static let nsMedia = "urn:x-cast:com.google.cast.media"

    let id: String
    let name: String
    let found: CastHub.Found
    private let conn: NWConnection
    private(set) var alive = false
    private var reqID = 1
    private var waiting: [Int: CheckedContinuation<[String: Any]?, Never>] = [:]
    private var beat: Task<Void, Never>?
    private var transport = ""
    private var appSession = ""
    private(set) var mediaSession = 0
    /// The media status: PLAYING, PAUSED, BUFFERING or IDLE (with why: FINISHED, CANCELLED, INTERRUPTED, ERROR).
    private(set) var state = ""
    private(set) var idleReason = ""
    private var at = 0.0
    private var atTime = Date()
    private(set) var volume = -1.0
    var onStatus: (@MainActor () -> Void)?
    /// (answered once: a connection's first "ready" or "failed", or the time running out)
    private final class Once { var done = false }

    init(_ f: CastHub.Found) {
        id = f.id; name = f.name; found = f
        let tls = NWProtocolTLS.Options()
        // (Cast devices use their own certificates: the device was found on this network by its name)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, .main)
        conn = NWConnection(to: f.endpoint, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
    }

    /// Connects (true when the Cast device answered).
    func open() async -> Bool {
        let once = Once()
        let ok: Bool = await withCheckedContinuation { k in
            conn.stateUpdateHandler = { [weak self] st in
                switch st {
                case .ready:
                    if !once.done { once.done = true; k.resume(returning: true) }
                case .failed, .cancelled:
                    if !once.done { once.done = true; k.resume(returning: false) }
                    Task { @MainActor in self?.closed() }
                default: break
                }
            }
            conn.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if !once.done { once.done = true; k.resume(returning: false) } }
        }
        guard ok else { conn.cancel(); return false }
        alive = true
        send("receiver-0", CastLink.nsConn, ["type": "CONNECT"])
        readFrame()
        beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self = self, self.alive else { return }
                self.send("receiver-0", CastLink.nsBeat, ["type": "PING"])
            }
        }
        return true
    }

    func close() {
        beat?.cancel()
        if alive { conn.cancel() }
        closed()
    }

    private func closed() {
        guard alive || !waiting.isEmpty else { return }
        alive = false
        beat?.cancel()
        for (_, k) in waiting { k.resume(returning: nil) }
        waiting.removeAll()
        if state != "IDLE" { state = "IDLE"; idleReason = "INTERRUPTED" }
        onStatus?()
    }

    // MARK: frames

    private static func frame(src: String, dst: String, ns: String, payload: String) -> Data {
        var m = Data()
        func varint(_ v0: Int) {
            var v = UInt64(v0)
            repeat {
                var b = UInt8(v & 0x7f); v >>= 7
                if v != 0 { b |= 0x80 }
                m.append(b)
            } while v != 0
        }
        func str(_ field: Int, _ s: String) {
            let d = Data(s.utf8)
            m.append(UInt8(field << 3 | 2)); varint(d.count); m.append(d)
        }
        m.append(contentsOf: [0x08, 0x00])           // protocol version 1.0
        str(2, src); str(3, dst); str(4, ns)
        m.append(contentsOf: [0x28, 0x00])           // payload: text
        str(6, payload)
        let n = UInt32(m.count)
        var out = Data([UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)])
        out.append(m)
        return out
    }

    /// (who sent it, namespace, the JSON text)
    private static func parse(_ d: Data) -> (String, String, String)? {
        let b = [UInt8](d)
        var i = 0
        var src = "", ns = "", pl = ""
        func varint() -> UInt64? {
            var r: UInt64 = 0, s: UInt64 = 0
            while i < b.count {
                let x = b[i]; i += 1
                r |= UInt64(x & 0x7f) << s
                if x & 0x80 == 0 { return r }
                s += 7
                if s > 63 { return nil }
            }
            return nil
        }
        while i < b.count {
            guard let key = varint() else { return nil }
            let f = Int(key >> 3), wt = Int(key & 7)
            if wt == 0 {
                guard varint() != nil else { return nil }
            } else if wt == 2 {
                // (compared as UInt64: a huge length from the TV made Int(n) stop the app)
                guard let n = varint(), n <= UInt64(b.count - i) else { return nil }
                let s = String(decoding: b[i..<(i + Int(n))], as: UTF8.self)
                i += Int(n)
                switch f { case 2: src = s; case 4: ns = s; case 6: pl = s; default: break }
            } else { return nil }
        }
        return (src, ns, pl)
    }

    private func send(_ dst: String, _ ns: String, _ msg: [String: Any]) {
        guard alive, let j = try? JSONSerialization.data(withJSONObject: msg), let s = String(data: j, encoding: .utf8) else { return }
        conn.send(content: CastLink.frame(src: "sender-0", dst: dst, ns: ns, payload: s), completion: .contentProcessed { _ in })
    }

    /// Sends and waits for the answer to it (nil: none within the time, or the connection closed).
    private func ask(_ dst: String, _ ns: String, _ msg0: [String: Any], timeout: Double = 15) async -> [String: Any]? {
        guard alive else { return nil }
        reqID += 1
        let n = reqID
        var msg = msg0
        msg["requestId"] = n
        return await withCheckedContinuation { k in
            waiting[n] = k
            send(dst, ns, msg)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if let k = self?.waiting.removeValue(forKey: n) { k.resume(returning: nil) }
            }
        }
    }

    private func readFrame() {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] d, _, _, err in
            guard let d = d, d.count == 4, err == nil else { Task { @MainActor in self?.closed() }; return }
            let h = [UInt8](d)
            let n = Int(h[0]) << 24 | Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            guard n > 0, n < 1 << 20 else { Task { @MainActor in self?.close() }; return }
            Task { @MainActor in
                guard let self = self else { return }
                self.conn.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] body, _, _, err2 in
                    Task { @MainActor in
                        guard let self = self else { return }
                        guard let body = body, body.count == n, err2 == nil else { self.closed(); return }
                        self.handle(body)
                        self.readFrame()
                    }
                }
            }
        }
    }

    private func handle(_ body: Data) {
        guard let p = CastLink.parse(body) else { return }
        let (src, ns, pl) = p
        guard let j = (try? JSONSerialization.jsonObject(with: Data(pl.utf8))) as? [String: Any] else { return }
        let type = j["type"] as? String ?? ""
        if ns == CastLink.nsBeat && type == "PING" { send(src, ns, ["type": "PONG"]); return }
        if ns == CastLink.nsConn && type == "CLOSE" {
            if src == transport { transport = ""; mediaSession = 0; state = "IDLE"; idleReason = "CANCELLED"; onStatus?() }
            else if src == "receiver-0" { close() }
            return
        }
        if type == "RECEIVER_STATUS", let st = j["status"] as? [String: Any] {
            if let v = st["volume"] as? [String: Any], let l = v["level"] as? Double { volume = l }
            let apps = st["applications"] as? [[String: Any]] ?? []
            if let a = apps.first(where: { ($0["appId"] as? String) == CastLink.mediaApp }) {
                appSession = a["sessionId"] as? String ?? appSession
            } else if !transport.isEmpty {
                // our player closed on the TV (another phone cast something else, or its own remote)
                transport = ""; mediaSession = 0
                if state != "IDLE" { state = "IDLE"; idleReason = "CANCELLED" }
                onStatus?()
            }
        }
        if type == "MEDIA_STATUS", let list = j["status"] as? [[String: Any]] {
            if let s = list.first {
                if let m = s["mediaSessionId"] as? Int { mediaSession = m }
                state = s["playerState"] as? String ?? state
                idleReason = state == "IDLE" ? (s["idleReason"] as? String ?? "") : ""
                if let t = s["currentTime"] as? Double { at = t; atTime = Date() }
            } else if mediaSession != 0 && (j["requestId"] as? Int ?? 0) == 0 {
                state = "IDLE"; if idleReason.isEmpty { idleReason = "CANCELLED" }
            }
            onStatus?()
        }
        if let n = j["requestId"] as? Int, n != 0, let k = waiting.removeValue(forKey: n) { k.resume(returning: j) }
    }

    // MARK: what it can do

    /// Google's player open on the Cast device (opened when it isn't), connected to.
    private func player() async -> Bool {
        if !transport.isEmpty { return true }
        guard let r = await ask("receiver-0", CastLink.nsRecv, ["type": "LAUNCH", "appId": CastLink.mediaApp], timeout: 25),
              let st = r["status"] as? [String: Any],
              let a = (st["applications"] as? [[String: Any]])?.first(where: { ($0["appId"] as? String) == CastLink.mediaApp }),
              let t = a["transportId"] as? String else { return false }
        transport = t; appSession = a["sessionId"] as? String ?? ""
        send(t, CastLink.nsConn, ["type": "CONNECT"])
        return true
    }

    /// After the phone was away (the app in the background, the connection closed): back to Google's player, if it
    /// is still playing what this phone sent. True when it is.
    func rejoin() async -> Bool {
        guard let r = await ask("receiver-0", CastLink.nsRecv, ["type": "GET_STATUS"], timeout: 8),
              let st = r["status"] as? [String: Any],
              let a = (st["applications"] as? [[String: Any]])?.first(where: { ($0["appId"] as? String) == CastLink.mediaApp }),
              let t = a["transportId"] as? String else { return false }
        transport = t; appSession = a["sessionId"] as? String ?? ""
        send(t, CastLink.nsConn, ["type": "CONNECT"])
        guard let m = await ask(t, CastLink.nsMedia, ["type": "GET_STATUS"], timeout: 8) else { return false }
        return mediaSession != 0 && (m["type"] as? String) == "MEDIA_STATUS" && state != "IDLE"
    }

    /// Plays a link on the Cast device. True when it started.
    func load(url: String, contentType: String, title: String, artist: String, image: String, start: Double,
              duration: Double, subVtt: String = "", book: Bool = false) async -> Bool {
        guard await player() else { return false }
        var md: [String: Any] = ["metadataType": book ? 3 : 0, "title": title]
        if !artist.isEmpty { md["artist"] = artist }
        if !image.isEmpty { md["images"] = [["url": image]] }
        var media: [String: Any] = ["contentId": url, "contentUrl": url, "streamType": "BUFFERED", "contentType": contentType, "metadata": md]
        if duration > 0 { media["duration"] = duration }
        if contentType.lowercased().contains("mpegurl") { media["hlsSegmentFormat"] = "ts"; media["hlsVideoSegmentFormat"] = "mpeg2_ts" }
        var msg: [String: Any] = ["type": "LOAD", "autoplay": true, "currentTime": max(0, start)]
        if !subVtt.isEmpty {
            media["tracks"] = [["trackId": 1, "type": "TEXT", "subtype": "SUBTITLES", "trackContentId": subVtt,
                                "trackContentType": "text/vtt", "name": "Subtitles"]]
            msg["activeTrackIds"] = [1]
        }
        msg["media"] = media
        state = "BUFFERING"; idleReason = ""
        guard let r = await ask(transport, CastLink.nsMedia, msg, timeout: 30) else { return false }
        return (r["type"] as? String) == "MEDIA_STATUS"
    }

    /// Where it is (seconds): the last place it said, and the time since while it plays.
    var position: Double { state == "PLAYING" ? at + Date().timeIntervalSince(atTime) : at }
    var paused: Bool { state == "PAUSED" }
    /// "finished", "stopped" (there, or by another phone) or "" (still on).
    var ended: String {
        if !alive { return "stopped" }
        guard state == "IDLE" else { return "" }
        switch idleReason {
        case "FINISHED": return "finished"
        case "CANCELLED", "INTERRUPTED", "ERROR": return "stopped"
        default: return ""
        }
    }

    private func media(_ type: String, _ extra: [String: Any] = [:]) {
        guard !transport.isEmpty, mediaSession != 0 else { return }
        var m = extra
        m["type"] = type; m["mediaSessionId"] = mediaSession; reqID += 1; m["requestId"] = reqID
        send(transport, CastLink.nsMedia, m)
    }

    func play() { media("PLAY") }
    func pause() { media("PAUSE") }
    func seek(_ s: Double) { media("SEEK", ["currentTime": max(0, s)]); at = max(0, s); atTime = Date() }
    func refresh() { media("GET_STATUS") }

    /// The Cast device's own volume, a step up or down: the new level (0 to 100), or -1.
    func changeVolume(up: Bool) async -> Int {
        if volume < 0 { _ = await ask("receiver-0", CastLink.nsRecv, ["type": "GET_STATUS"], timeout: 5) }
        guard volume >= 0 else { return -1 }
        let v = min(1, max(0, volume + (up ? 0.05 : -0.05)))
        guard await ask("receiver-0", CastLink.nsRecv, ["type": "SET_VOLUME", "volume": ["level": v]], timeout: 5) != nil else { return -1 }
        volume = v
        return Int((v * 100).rounded())
    }

    /// Ends casting: Google's player closes on the TV.
    func stopApp() {
        if !appSession.isEmpty { reqID += 1; send("receiver-0", CastLink.nsRecv, ["type": "STOP", "sessionId": appSession, "requestId": reqID]) }
        transport = ""; mediaSession = 0; state = "IDLE"; idleReason = "CANCELLED"
    }
}
