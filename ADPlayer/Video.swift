import SwiftUI
import AVFoundation

// Shared by the iPhone and the Apple TV apps: the colours, the poster fields and the video.

// MARK: - Low and full vision: the poster layout, like the AD Player web page

/// The colours of the screen: full vision's dark look, or low vision's dark, light or yellow on black.
struct Look {
    let bg, fg, sub, card, accent, btn, btnFg, line: Color
    let low: Bool

    @MainActor static func of(_ m: AppModel) -> Look {
        guard m.low else {
            return Look(bg: Color(red: 0.043, green: 0.051, blue: 0.067), fg: .white, sub: Color(white: 0.72),
                        card: Color(white: 0.11), accent: Color(red: 0.18, green: 0.83, blue: 0.75), btn: .white, btnFg: .black,
                        line: Color(white: 0.25), low: false)
        }
        switch m.opts.screen ?? "dark" {
        case "light":
            return Look(bg: .white, fg: .black, sub: .black, card: Color(white: 0.95), accent: Color(red: 0, green: 0.2, blue: 0.63),
                        btn: Color(red: 0, green: 0.2, blue: 0.63), btnFg: .white, line: .black, low: true)
        case "yellow":
            let y = Color(red: 1, green: 0.84, blue: 0.04)
            return Look(bg: .black, fg: y, sub: y, card: Color(red: 0.1, green: 0.1, blue: 0), accent: y, btn: .white, btnFg: .black,
                        line: y, low: true)
        default:
            return Look(bg: .black, fg: .white, sub: .white, card: Color(white: 0.04), accent: Color(red: 1, green: 0.84, blue: 0.04),
                        btn: Color(red: 1, green: 0.84, blue: 0.04), btnFg: .black, line: .white, low: true)
        }
    }

    var lineWidth: CGFloat { low ? 3 : 1 }

    @MainActor static func typeSize(_ m: AppModel) -> DynamicTypeSize {
        guard m.low else { return .large }
        switch m.opts.size ?? "large" {
        case "normal": return .xLarge
        case "larger": return .accessibility2
        case "largest": return .accessibility4
        default: return .xxxLarge
        }
    }
}

/// A poster or a picture in a list (the web page's fields).
struct Card: Decodable, Identifiable, Hashable {
    let id: String
    let type: String?
    let label: String
    let name: String?
    let poster: String?
    let thumb: String?
    let backdrop: String?
    let hasAD: Bool?
    let pct: Int?
    let resume: String?
    let seriesName: String?
    let length: String?
    /// "New with audio description": a show's new episodes as one - how many, and from when they're counted.
    var count: Int? = nil
    var since: Double? = nil
    /// The letter it's under in a list by title ("The Matrix": M; a number: #).
    var az: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, type, label, name, poster, thumb, backdrop, pct, resume, length, count, since, az
        case hasAD = "has_ad"
        case seriesName = "series_name"
    }

    var isNewEps: Bool { type == "NewEpisodes" }
    var newEps: String { let n = count ?? 0; return "\(n) new episode" + (n == 1 ? "" : "s") + " with description" }
}


struct CardsResponse: Decodable { let items: [Card] }

/// An empty text counts as none (the PC sends "" for a picture it doesn't have).
func nz(_ s: String?) -> String? { (s ?? "").isEmpty ? nil : s }

// MARK: - First sign-in: how do you see the screen?

let SIGHTS: [(String, String, String, [String])] = [
    ("none", "No vision", "I use a screen reader and don't look at the screen.",
     ["Audio-only layout", "Short lists in reading order", "Everything spoken, nothing to look at"]),
    ("low", "Low vision", "I can see the screen, but it needs to be big and clear.",
     ["Large text and buttons", "High contrast, light or dark", "Fewer things on each line"]),
    ("full", "Full vision", "I see the screen fine.", ["Posters and rows", "Like other media apps", "Still works with VoiceOver"]),
]

func sightName(_ v: String) -> String { SIGHTS.first { $0.0 == v }?.1 ?? "No vision" }
func sightSaid(_ v: String) -> String {
    sightName(v) + (v == "none" ? ": the audio-only layout." : v == "low" ? ": big text and high contrast." : ": the poster layout.")
}


// MARK: - The video on this phone

struct VideoPrepare: Decodable {
    let tok: String
    let url: String
    let title: String?
    let runtimeTicks: Double?
    let resumeTicks: Double?
    let hasNext: Bool?
    let aidx: Int?
    /// The subtitles it was asked with (-1: none), and where their words are (none when they're drawn into the picture).
    var sidx: Int? = nil
    var subVtt: String? = nil
    enum CodingKeys: String, CodingKey {
        case tok, url, title, aidx, sidx
        case subVtt = "sub_vtt"
        case runtimeTicks = "runtime_ticks"
        case resumeTicks = "resume_ticks"
        case hasNext = "has_next"
    }
}

struct TrackList: Decodable {
    /// text: subtitles that are words (shown by this app; picture ones are drawn into the video by the PC).
    struct Track: Decodable, Hashable { let index: Int?; let label: String; var ad: Bool? = nil; var text: Bool? = nil }
    let audio: [Track]
    var subs: [Track]? = nil
    var src: String? = nil
    var adIndex: Int? = nil
    var mainIndex: Int? = nil
    var startIndex: Int? = nil
    enum CodingKeys: String, CodingKey {
        case audio, subs, src
        case adIndex = "ad_index"
        case mainIndex = "main_index"
        case startIndex = "start_index"
    }
    /// The sound track it starts with when none was picked for it: by this person's settings, as the PC says.
    var start: Int? { startIndex ?? adIndex ?? mainIndex }
}

/// The sound track and subtitles picked for a title on this iPhone.
enum TrackPick {
    static func get(_ id: String) -> (a: Int?, s: Int?) {
        let p = (UserDefaults.standard.string(forKey: "trk_" + id) ?? "").components(separatedBy: ",")
        return (p.first.flatMap { Int($0) }, p.count > 1 ? Int(p[1]) : nil)
    }
    /// (nil: as it was)
    static func set(_ id: String, a: Int? = nil, s: Int? = nil) {
        let old = get(id)
        UserDefaults.standard.set([a ?? old.a, s ?? old.s].map { $0.map(String.init) ?? "" }.joined(separator: ","), forKey: "trk_" + id)
    }
}

/// One line of subtitles: from when to when, and its words.
struct SubCue {
    let from: Double, to: Double, text: String

    private static func time(_ s: String) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").components(separatedBy: ":").compactMap { Double($0) }
        return p.isEmpty ? nil : p.reduce(0) { $0 * 60 + $1 }
    }

    static func parse(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        for block in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let p = lines[i].components(separatedBy: "-->")
            guard p.count == 2, let a = time(p[0]), let b = time(p[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0]) else { continue }
            var t = lines[(i + 1)...].joined(separator: "\n").replacingOccurrences(of: "<[^>]+>|\\{[^}]*\\}", with: "", options: .regularExpression)
            for (k, v) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] { t = t.replacingOccurrences(of: k, with: v) }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(SubCue(from: a, to: b, text: t)) }
        }
        return out.sorted { $0.from < $1.from }
    }
}

/// The video (Emby's stream, passed through the PC, with the sound track she picked - audio description first).
@MainActor
final class VideoModel: ObservableObject {
    @Published var shown = false
    @Published private(set) var active = false
    @Published private(set) var paused = false
    @Published private(set) var title = ""
    @Published var stats = false
    let player = AVPlayer()
    weak var model: AppModel?
    private(set) var tok = ""
    private(set) var item: Item?
    @Published private(set) var aidx: Int?
    @Published private(set) var sidx = -1
    /// The subtitles' words to show now.
    @Published private(set) var subLine = ""
    private var cues: [SubCue] = []
    private var subTask: Task<Void, Never>?
    private(set) var runtime: Double = 0
    private var hasNext = false
    private var saveTask: Task<Void, Never>?
    private var endObs: NSObjectProtocol?

    private var statusObs: NSKeyValueObservation?
    private var itemObs: NSKeyValueObservation?
    private var failObs: NSObjectProtocol?
    /// Counts starts and stops: a start that's still asking the PC when another start or Stop comes is dropped.
    private var gen = 0
    private let still = StandStill()

    init() {
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible     // the description goes on with the screen locked
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] t in
            let at = t.seconds
            Task { @MainActor in self?.showSub(at) }
        }
        statusObs = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let paused = p.timeControlStatus == .paused
            Task { @MainActor in
                guard let s = self, s.active else { return }
                if s.paused != paused { s.paused = paused }
                if p.timeControlStatus == .playing { s.goOn() }
                else if p.timeControlStatus == .paused, let id = s.item?.id { _ = s.still.ago(id, p.currentTime().seconds, paused: true) }
            }
        }
    }

    /// The same video again from where it is (another quality chosen).
    func restartHere() {
        // (playing together: from the next video - starting again here would leave the room)
        guard let it = item, active, model?.together.active != true else { return }
        start(it, resume: false, aidx: aidx, sidx: sidx, at: player.currentTime().seconds)
    }

    private func showSub(_ at: Double) {
        let l = cues.isEmpty ? "" : cues.filter { $0.from <= at && at < $0.to }.map { $0.text }.joined(separator: "\n")
        if l != subLine { subLine = l }
    }

    /// The words of the subtitles at this address (nil: none shown).
    private func loadSubs(_ path: String?) {
        subTask?.cancel()
        cues = []; subLine = ""
        guard let p = path, !p.isEmpty, let url = model?.api?.media(p) else { return }
        subTask = Task { [weak self] in
            var r = URLRequest(url: url)
            r.httpShouldHandleCookies = false
            if !API.token.isEmpty { r.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
            guard let d = try? await API.session.data(for: r).0, !Task.isCancelled else { return }
            self?.cues = SubCue.parse(String(decoding: d, as: UTF8.self))
        }
    }

    /// Another sound track, or other subtitles (-1: none), while it plays; kept for this title. Subtitles that are words
    /// change at once; anything else starts it again from the same place.
    func pick(audio a: Int? = nil, subs s: Int? = nil, of t: TrackList) {
        guard let it = item else { return }
        TrackPick.set(it.id, a: a, s: s)
        let (na, ns) = (a ?? aidx, s ?? sidx)
        if na == aidx && ns == sidx { return }
        let words = { (i: Int) -> Bool in i < 0 || (t.subs ?? []).first { $0.index == i }?.text != false }
        if na == aidx && words(ns) && words(sidx) {
            sidx = ns
            loadSubs(ns < 0 ? nil : "/api/play/v/\(tok)/\(t.src ?? "")/Subtitles/\(ns)/Stream.vtt")
            model?.say(ns < 0 ? "Subtitles off." : "Subtitles on.")
            return
        }
        start(it, resume: false, aidx: na, sidx: ns, at: player.currentTime().seconds + 3)
    }

    func start(_ it: Item, resume: Bool, aidx a0: Int? = nil, sidx s0: Int? = nil, at: Double? = nil, show: Bool = true) {
        guard let api = model?.api else { return }
        model?.phone.stop(saving: true, quiet: true, notify: false)
        model?.book.stop(saving: true, quiet: true, notify: false)
        if model?.together.active == true { model?.together.leave(quiet: true) }
        model?.say("Starting \(it.label).")
        gen += 1
        let g = gen
        Task {
            do {
                var f = ["item": it.id]
                Quality.add(to: &f)
                let was = TrackPick.get(it.id)               // (what was picked for this title)
                let a = a0 ?? was.a
                if let s = s0 ?? was.s, s >= 0 { f["sidx"] = String(s) }
                if let a = a { f["aidx"] = String(a) } else { f["aidx"] = "-5" }        // by her settings: audio description or not, her language
                // (which app this is, for the PC's log of how each player's video is timed)
                f["app"] = "iPhone " + ((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "")
                let r = try await api.post("api/play/video/prepare", f, as: VideoPrepare.self)
                guard g == self.gen else { if r.tok != self.tok { self.stopStream(r.tok) }; return }
                guard let url = api.media(r.url) else { return }
                if !self.tok.isEmpty && self.tok != r.tok { self.stopStream(self.tok) }
                self.tok = r.tok; self.item = it; self.aidx = r.aidx; self.sidx = r.sidx ?? -1
                self.loadSubs(r.subVtt)
                self.title = r.title ?? it.label
                self.runtime = (r.runtimeTicks ?? 0) / 10_000_000
                self.hasNext = r.hasNext ?? false
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
                try? AVAudioSession.sharedInstance().setActive(true)
                let pi = AVPlayerItem(url: url)
                self.player.replaceCurrentItem(with: pi)
                let pos = at ?? (resume ? (r.resumeTicks ?? 0) / 10_000_000 : 0)
                if pos > 5 { await self.player.seek(to: CMTime(seconds: max(0, pos - 3), preferredTimescale: 600)) }
                guard g == self.gen else { return }
                self.player.play()
                self.active = true; self.paused = false
                if show { self.shown = true }
                self.watchEnd(pi)
                self.saveLoop()
            } catch {
                self.model?.say(error.localizedDescription)
            }
        }
    }

    func playPause() {
        // (playing again: the place goes to the PC straight away, so Emby shows it playing)
        if player.timeControlStatus == .paused { player.play(); paused = false; save(); model?.say("Playing.") }
        else { player.pause(); paused = true; save(); model?.say("Paused.") }
    }

    func skip(_ s: Double) {
        let t = max(0, player.currentTime().seconds + s)
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600))
    }

    func switchAudio(_ index: Int) {
        guard let it = item else { return }
        TrackPick.set(it.id, a: index)
        start(it, resume: false, aidx: index, sidx: sidx, at: player.currentTime().seconds + 3)
    }

    func stop(saving: Bool = true) {
        gen += 1
        if saving { save() }
        saveTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if !tok.isEmpty { stopStream(tok) }
        tok = ""; active = false; shown = false; stats = false; item = nil; aidx = nil; sidx = -1
        loadSubs(nil)
        model?.soundIdle()                     // (the sound session is let go when nothing else plays)
    }

    private func stopStream(_ t: String) {
        guard let api = model?.api else { return }
        Task { _ = try? await api.post("api/play/video/stop", ["tok": t], as: MessageResponse.self) }
    }

    func save(finished: Bool = false) {
        guard let api = model?.api, let it = item else { return }
        let pos = player.currentTime().seconds
        guard pos.isFinite else { return }
        // (left paused where it is: the place is from when it stopped there - another device may have gone on since)
        let ago = finished ? nil : still.ago(it.id, pos, paused: model?.together.active != true && player.timeControlStatus == .paused)
        let form = ["item": it.id, "pos": String(format: "%.1f", pos), "finished": finished ? "1" : "0", "ago": ago ?? "0",
                    "at": String(format: "%.0f", Date().timeIntervalSince1970 - (Double(ago ?? "") ?? 0))]
        Task { _ = try? await api.post("api/play/listen/save", form, as: MessageResponse.self) }
    }

    /// Playing again: from a newer place, when it was gone on with on another device while it was left paused here.
    private func goOn() {
        guard let it = item, model?.together.active != true else { return }
        still.newer(model?.api, book: false, item: it.id, from: player.currentTime().seconds,
                    here: { [weak self] in
                        guard let s = self, s.active, s.item?.id == it.id, s.player.timeControlStatus != .paused else { return nil }
                        return s.player.currentTime().seconds },
                    go: { [weak self] t in
                        self?.player.seek(to: CMTime(seconds: t, preferredTimescale: 600))
                        self?.model?.say("Carrying on from \(Speak.position(t)), where it was left on another device.") })
    }

    private func saveLoop() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self = self, self.active else { return }
                if self.player.timeControlStatus == .playing { self.save() }
                let p = self.player.timeControlStatus == .paused
                if self.paused != p { self.paused = p }
            }
        }
    }

    private func watchEnd(_ pi: AVPlayerItem) {
        if let o = endObs { NotificationCenter.default.removeObserver(o) }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: pi, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ended() }
        }
        if let o = failObs { NotificationCenter.default.removeObserver(o) }
        failObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: pi, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model?.say("The video stopped working. Press Stop, then start it again.") }
        }
        // (one that never starts - the stream not there - was a black screen that said nothing)
        itemObs = pi.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let which = ObjectIdentifier(item)
            Task { @MainActor in
                guard let self = self, let now = self.player.currentItem, ObjectIdentifier(now) == which else { return }
                self.model?.say("The video couldn't be started. Press Stop, then start it again.")
            }
        }
    }

    private func ended() {
        save(finished: true)
        guard let api = model?.api, let it = item else { return }
        let done = title
        let g = gen
        Task {
            if self.hasNext, let r = try? await api.get("api/play/listen/next", ["item": it.id, "kind": "video"], as: NextResponse.self), let n = r.item {
                // (Stop pressed - or something else started - while the next one was asked for: not started anyway)
                guard g == self.gen else { return }
                self.start(n, resume: true, show: self.shown)
            } else {
                self.stop(saving: false)
                self.model?.say("Finished \(done).")
            }
        }
    }
}

struct VideoStats: Decodable {
    struct Emby: Decodable { let video: String?; let audio: String?; let size: String?; let mbps: Double?; let hw: String?; let reasons: String? }
    struct Source: Decodable { let container: String?; let mbps: Double?; let video: String?; let audio: String?; let audioName: String?
        enum CodingKeys: String, CodingKey { case container, mbps, video, audio; case audioName = "audio_name" } }
    let emby: Emby?
    let source: Source?
    let outKbps: Int?
    let bytes: Int?
    let maxMbps: Double?
    enum CodingKeys: String, CodingKey {
        case emby, source, bytes
        case outKbps = "out_kbps"
        case maxMbps = "max_mbps"
    }
}

/// Like YouTube's "Stats for nerds": this phone's side and the PC's side.
struct StatsPanel: View {
    #if os(tvOS)
    static let tv = true
    #else
    static let tv = false
    #endif
    @EnvironmentObject var model: AppModel
    @ObservedObject var video: VideoModel
    @State private var srv: VideoStats?
    @State private var rtt = 0
    @State private var lines: [String] = []

    var body: some View {
        Text(lines.joined(separator: "\n"))
            .font(.system(size: StatsPanel.tv ? (model.low ? 30 : 22) : (model.low ? 15 : 11), design: .monospaced))
            .foregroundStyle(.white)
            .padding(StatsPanel.tv ? 24 : 10)
            .frame(maxWidth: StatsPanel.tv ? 1200 : 560, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(model.low ? 1 : 0.8)))
            .task {
                var n = 0
                while !Task.isCancelled {
                    if n % 3 == 0, let api = model.api, !video.tok.isEmpty {
                        let t0 = Date()
                        if let s = try? await api.get("api/play/video/stats", ["tok": video.tok], as: VideoStats.self) {
                            srv = s; rtt = Int(Date().timeIntervalSince(t0) * 1000)
                        }
                    }
                    lines = draw(); n += 1
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
    }

    private func draw() -> [String] {
        let p = video.player
        var L = ["Video          \(video.title)"]
        if let it = p.currentItem {
            let sz = it.presentationSize
            L.append("Resolution     \(Int(sz.width))x\(Int(sz.height))")
            if let e = it.accessLog()?.events.last {
                L.append("Frames         \(e.numberOfDroppedVideoFrames) dropped, \(e.numberOfStalls) stalls")
                if e.indicatedBitrate > 0 { L.append(String(format: "Stream         %.1f Mbps", e.indicatedBitrate / 1e6)) }
                if e.observedBitrate > 0 { L.append("Connection     \(Int(e.observedBitrate / 1000)) Kbps") }
                L.append("Network        \(e.numberOfBytesTransferred / 1024) KB in \(Int(e.transferDuration)) s")
            }
            let now = p.currentTime().seconds
            if let r = it.loadedTimeRanges.map({ $0.timeRangeValue }).first(where: { $0.start.seconds <= now && $0.end.seconds >= now }) {
                L.append(String(format: "Buffer health  %.1f s", r.end.seconds - now))
            }
            L.append("Playback       \(Speak.position(now)) of \(Speak.duration(video.runtime))   speed \(p.rate)")
        }
        if let s = srv {
            if let e = s.emby {
                L.append("Emby           video \(e.video ?? "?"), audio \(e.audio ?? "?")" + (e.size.map { ", \($0)" } ?? "") +
                         (e.mbps.map { $0 > 0 ? ", \($0) Mbps" : "" } ?? "") + ((e.hw ?? "").isEmpty ? "" : ", \(e.hw!)"))
                if let r = e.reasons, !r.isEmpty { L.append("  why remade   \(r)") }
            }
            if let so = s.source {
                L.append("Source         \(so.container ?? ""), \(so.mbps ?? 0) Mbps")
                if let v = so.video { L.append("  video        \(v)") }
                if let a = so.audio { L.append("  sound        \(a)") }
                if let n = so.audioName, !n.isEmpty { L.append("  track        \(n)") }
            }
            L.append("From the PC    \(s.outKbps.map { "\($0) Kbps" } ?? "-"), \((s.bytes ?? 0) / 1_048_576) MB sent, limit \(s.maxMbps ?? 0) Mbps")
            L.append("PC answers in  \(rtt) ms")
        } else { L.append("Asking the PC…") }
        return L
    }
}


/// Video quality, kept on this device: "res-mbps" (res = the picture's height, 2160 = 4K), "auto" or "orig".
/// Audio quality away from home (kept on this iPhone): "auto", "orig" or a bitrate in kbps - books and a show's audio
/// description. Sent to the PC as abr; it's used only away from home (at home always the original sound). Auto: the
/// original, and one step lower for the rest of that book or show when it keeps stopping to load.
@MainActor enum AudioQuality {
    static let all: [(String, String)] = [("auto", "Auto"), ("orig", "Original"), ("256", "256 kbps"), ("192", "192 kbps"),
                                          ("128", "128 kbps"), ("96", "96 kbps"), ("64", "64 kbps")]
    static let rates = ["256", "192", "128", "96", "64"]
    static var current: String {
        get { UserDefaults.standard.string(forKey: "audioQuality") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "audioQuality") }
    }
    static func name(_ k: String) -> String { all.first { $0.0 == k }?.1 ?? k }
    /// Auto's step down, and what it's for (a book or a show: back to the original for the next one)
    private static var step = ""
    private static var stepFor = ""
    /// what to ask the PC for this book or show ("" = the original)
    static func ask(_ forID: String) -> String {
        switch current {
        case "orig": return ""
        case "auto":
            if stepFor != forID { stepFor = forID; step = "" }
            return step
        default: return current
        }
    }
    /// one step lower for this book or show (nil: already at the lowest, or not on Auto)
    static func stepDown(_ forID: String) -> String? {
        guard current == "auto" else { return nil }
        if stepFor != forID { stepFor = forID; step = "" }
        let next = step.isEmpty ? rates[0] : (rates.firstIndex(of: step).map { $0 + 1 < rates.count ? rates[$0 + 1] : nil } ?? nil)
        guard let n = next else { return nil }
        step = n
        return n
    }
}

enum Quality {
    static let all: [(String, String)] = {
        var l = [("auto", "Auto"), ("orig", "Original (the file as it is)")]
        func add(_ res: String, _ ms: [Double]) {
            for m in ms {
                let n = m.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(m)) : String(m)
                l.append(("\(res)-\(n)", (res == "2160" ? "4K" : res + "p") + " - " + (m >= 1 ? "\(n) Mbps" : "\(Int((m * 1000).rounded())) kbps")))
            }
        }
        add("2160", [200, 160, 140, 120, 100, 80, 60, 40])
        add("1080", [60, 50, 40, 30, 25, 20, 15, 12, 10, 8, 6, 5, 4])
        add("720", [4, 3, 2, 1.5, 1]); add("480", [1, 0.72, 0.42])
        add("360", [0.3]); add("240", [0.2]); add("144", [0.1])
        return l
    }()
    static var current: String {
        get { UserDefaults.standard.string(forKey: "videoQuality") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "videoQuality") }
    }
    static func name(_ k: String) -> String { all.first { $0.0 == k }?.1 ?? k }
    /// what to ask the PC for (Auto: nothing - the PC's setting, at home at least 1080p at 20 Mbps)
    static func add(to f: inout [String: String]) {
        let k = current
        if k == "orig" { f["orig"] = "1"; return }
        let p = k.split(separator: "-")
        if p.count == 2 { f["res"] = String(p[0]); f["mbps"] = String(p[1]) }
    }
}
