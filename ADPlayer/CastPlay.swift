import Foundation
import AVFoundation

// MARK: - Play on: a Chromecast or Google TV (Google Cast), and AirPlay - on whatever network the phone is on

/// The PC's answer for a video sent to a Cast device: links the Cast device can fetch itself.
struct CastVideo: Decodable {
    let tok: String
    let url: String
    let title: String?
    let contentType: String?
    let image: String?
    let subVtt: String?
    let hasNext: Bool?
    let runtimeTicks: Double?
    let resumeTicks: Double?
    enum CodingKeys: String, CodingKey {
        case tok, url, title, image
        case contentType = "content_type"
        case subVtt = "sub_vtt"
        case hasNext = "has_next"
        case runtimeTicks = "runtime_ticks"
        case resumeTicks = "resume_ticks"
    }
}

/// A book for a Cast device: its parts, with links the Cast device can fetch (cast_url: as it is, else tx: as MP3).
struct CastBook: Decodable {
    struct Track: Decodable {
        let start: Double
        let duration: Double
        let mime: String?
        let castURL: String?
        let tx: String
        enum CodingKeys: String, CodingKey {
            case start, duration, mime, tx
            case castURL = "cast_url"
        }
    }
    let title: String
    let author: String?
    let duration: Double
    let cover: String?
    let position: Double
    let finished: Bool
    let chapters: [BookChapter]
    let tracks: [Track]
}

struct OKResponse: Decodable { let message: String? }

/// What this phone is casting: the Cast device fetches it from the PC; the phone is its remote.
@MainActor
final class CastPlay {
    let kind: String            // "video" or "book"
    let item: String
    var title: String
    var ready = false, switching = false, hasNext = false
    var tok = "", author = "", cover = ""
    var runtime = 0.0, duration = 0.0
    var chapters: [BookChapter] = []
    var tracks: [CastBook.Track] = []
    var ti = 0, base = 0.0
    var lastSave = Date()
    init(kind: String, item: String, title: String) { self.kind = kind; self.item = item; self.title = title }
}

extension AppModel {
    nonisolated static let airplayID = "__airplay"
    nonisolated static let airplayName = "AirPlay - an Apple TV or AirPlay TV"

    /// A Chromecast or Google TV found on the phone's own network.
    var isCast: Bool { target.hasPrefix("cast:") }
    /// AirPlay: the video (or the book) plays from this phone, sent on to an Apple TV or AirPlay TV.
    var isAirPlay: Bool { target == AppModel.airplayID }

    /// The PC's TVs, then the Cast devices this phone found, then AirPlay.
    func allDevices() -> [Device] {
        var all = serverDevices
        // (a TV with the AD Player on it is listed once, as the AD Player: its Cast entry is left off, by its name)
        let adtvs = Set(serverDevices.filter { $0.adplayer == true }.map { $0.name.components(separatedBy: " – AD Player").first?.lowercased() ?? "" })
        all += CastHub.shared.found.filter { !adtvs.contains($0.name.lowercased()) }.map { Device(id: "cast:" + $0.id, name: $0.name + " (Cast)", user: nil, playing: nil, last: nil, pair: nil) }
        if let c = cst, isCast, !all.contains(where: { $0.id == target }), c.ready {
            all.append(Device(id: target, name: castName + " (Cast)", user: nil, playing: nil, last: nil, pair: nil))   // (casting: kept while the list catches up)
        }
        all.append(Device(id: AppModel.airplayID, name: AppModel.airplayName, user: nil, playing: nil, last: nil, pair: nil))
        return all
    }

    /// Starts looking for Cast devices (while the app is open).
    func castDiscover(_ on: Bool) {
        CastHub.shared.onChange = { [weak self] in self?.castDevicesChanged() }
        CastHub.shared.discover(on)
    }

    private func castDevicesChanged() {
        devices = allDevices()
        // the Cast device chosen last time turns up a moment after the app opens: chosen again then
        if Date() < castWantUntil, let saved = UserDefaults.standard.string(forKey: "targetName"),
           target != AppModel.airplayID, devices.contains(where: { $0.name == saved }) {
            castWantUntil = .distantPast
            choose(byName: saved, tellIfMissing: false)
        }
    }

    var castName: String { castLink?.name ?? devices.first(where: { $0.id == target })?.name.replacingOccurrences(of: " (Cast)", with: "") ?? "the Cast device" }

    private func castErr() -> String { "Couldn't reach \(castName). Is it on, and on the same Wi-Fi as this phone?" }

    /// Connected to the chosen Cast device (connects when it isn't).
    private func castConnect() async -> CastLink? {
        let id = String(target.dropFirst("cast:".count))
        if let l = castLink, l.alive, l.id == id { return l }
        let old = castLink?.id == id ? castLink?.found : nil
        castLink?.close(); castLink = nil
        guard let f = CastHub.shared.find(id) ?? old else { return nil }
        let l = CastLink(f)
        l.onStatus = { [weak self] in Task { @MainActor in await self?.castTick() } }
        guard await l.open() else { return nil }
        castLink = l
        return l
    }

    private func castStopPhone() {
        if phone.active { phone.stop(saving: true, quiet: true, notify: false) }
        if book.active { book.stop(saving: true, quiet: true, notify: false) }
    }

    func castStartVideo(_ it: Item, resume: Bool) {
        guard let api = api else { return }
        castStopPhone()
        if let old = cst { castEndStream(old) }
        let me = CastPlay(kind: "video", item: it.id, title: it.label); cst = me
        showPlayer = true
        tvStatus = TVStatus(playing: true, paused: false, text: "Getting \(it.label) ready to cast…", ad: nil, hasAD: nil, hasNext: nil,
                            title: it.label, posTicks: nil, runTicks: nil, book: false, bookID: nil, hasPrev: nil, sleepVal: nil)
        say("Getting \(it.label) ready to cast…")
        Task {
            do {
                let d = try await api.post("api/play/cast/video", ["item": it.id, "aidx": "-3"], as: CastVideo.self)
                guard self.cst === me else { return }
                me.tok = d.tok; me.title = d.title ?? it.label; me.hasNext = d.hasNext ?? false; me.runtime = (d.runtimeTicks ?? 0) / 10_000_000
                let pos = resume ? (d.resumeTicks ?? 0) / 10_000_000 : 0
                guard let link = await self.castConnect() else { self.say(self.castErr()); self.castDrop(me); return }
                me.switching = true
                let ok = await link.load(url: d.url, contentType: d.contentType ?? "application/x-mpegURL", title: me.title, artist: "",
                                         image: d.image ?? "", start: pos > 5 ? pos - 3 : 0, duration: me.runtime, subVtt: d.subVtt ?? "")
                guard self.cst === me else { return }
                me.switching = false
                guard ok else { self.say("\(link.name) couldn't play it."); self.castEndStream(me); self.castDrop(me); return }
                me.ready = true; me.lastSave = Date()
                self.say("Playing \(me.title) on \(link.name)" + (pos > 5 ? " from \(Speak.duration(pos))" : "") + ".")
                await self.castTick()
            } catch {
                guard self.cst === me else { return }
                self.say(error.localizedDescription); self.castDrop(me)
            }
        }
    }

    func castStartBook(id: String, label: String, resume: Bool, at: Double?) {
        guard let api = api else { return }
        castStopPhone()
        if let old = cst { castEndStream(old) }
        let me = CastPlay(kind: "book", item: id, title: label); cst = me
        showPlayer = true
        say("Getting \(label) ready to cast…")
        Task {
            do {
                let b = try await api.post("api/play/cast/book", ["id": id], as: CastBook.self)
                guard self.cst === me else { return }
                me.title = b.title; me.author = b.author ?? ""; me.duration = b.duration; me.cover = b.cover ?? ""
                me.chapters = b.chapters; me.tracks = b.tracks
                guard !me.tracks.isEmpty else { self.say("That book has no audio."); self.castDrop(me); return }
                var pos = at ?? (resume && !b.finished ? max(0, b.position - 2) : 0)
                if pos >= me.duration - 2 { pos = 0 }
                guard await self.castConnect() != nil else { self.say(self.castErr()); self.castDrop(me); return }
                let i = self.castTrackAt(pos)
                guard await self.castBookLoad(i, pos - me.tracks[i].start) else { return }
                self.say("Playing \(me.title)" + (me.author.isEmpty ? "" : " by \(me.author)") + " on \(self.castName)" +
                         (pos > 5 ? " from \(Speak.duration(pos))" : "") + ".")
            } catch {
                guard self.cst === me else { return }
                self.say(error.localizedDescription); self.castDrop(me)
            }
        }
    }

    private func castDrop(_ me: CastPlay) {
        if cst === me { cst = nil }
        Task { await self.castTick() }
    }

    private func castTrackAt(_ pos: Double) -> Int {
        guard let t = cst?.tracks else { return 0 }
        var i = 0
        for (n, x) in t.enumerated() { if x.start <= pos + 0.01 { i = n } else { break } }
        return i
    }

    /// One part of the book: as it is when the Cast device plays it, else as MP3 from where it starts.
    private func castBookLoad(_ i: Int, _ off0: Double) async -> Bool {
        guard let me = cst, let link = castLink else { return false }
        let t = me.tracks[i]
        let off = min(max(0, off0), max(0, t.duration - 0.5))
        let direct = !(t.castURL ?? "").isEmpty
        me.ti = i; me.base = direct ? 0 : off; me.switching = true
        let url = direct ? t.castURL! : t.tx + "?t=" + String(format: "%.1f", off)
        let ok = await link.load(url: url, contentType: direct ? (t.mime ?? "audio/mpeg") : "audio/mpeg", title: me.title, artist: me.author,
                                 image: me.cover, start: direct ? off : 0, duration: 0, book: true)
        guard cst === me else { return false }
        me.switching = false
        guard ok else { say("\(link.name) couldn't play it."); castDrop(me); return false }
        me.ready = true; me.lastSave = Date()
        await castTick()
        return true
    }

    private func castBookSeek(_ pos0: Double) async {
        guard let me = cst, let link = castLink else { return }
        let pos = min(max(0, pos0), max(0, me.duration - 1))
        let i = castTrackAt(pos), t = me.tracks[i]
        if i == me.ti && !(t.castURL ?? "").isEmpty && !me.switching { link.seek(pos - t.start) }
        else { _ = await castBookLoad(i, pos - t.start) }
    }

    /// Where the Cast device is in it (seconds).
    private func castPos() -> Double {
        guard let c = cst, let link = castLink else { return 0 }
        let p = link.position
        return c.kind == "book" ? (c.tracks.indices.contains(c.ti) ? c.tracks[c.ti].start : 0) + c.base + p : p
    }

    private func castChapter(_ pos: Double) -> Int {
        guard let ch = cst?.chapters else { return -1 }
        var i = -1
        for (n, c) in ch.enumerated() { if c.start <= pos + 0.5 { i = n } else { break } }
        return i
    }

    private func castSave(_ finished: Bool) {
        guard let me = cst, me.ready, let api = api else { return }
        me.lastSave = Date()
        if me.kind == "book" {
            Places.send(api, "api/play/books/save", ["item": me.item, "pos": String(format: "%.1f", finished ? me.duration : castPos()),
                                                     "duration": String(format: "%.1f", me.duration), "finished": finished ? "1" : "0"])
        } else {
            Places.send(api, "api/play/listen/save", ["item": me.item, "pos": String(format: "%.1f", castPos()), "finished": finished ? "1" : "0"])
        }
    }

    private func castEndStream(_ me: CastPlay) {
        guard !me.tok.isEmpty, let api = api else { return }
        let t = me.tok
        Task { _ = try? await api.post("api/play/video/stop", ["tok": t], as: OKResponse.self) }
    }

    /// The Cast device's state as the TV status; saves her place now and then; carries on when it finished.
    func castTick() async {
        guard isCast else { return }
        let name = castName
        guard let me = cst else {
            tvStatus = TVStatus(playing: false, paused: nil, text: "Nothing is playing on \(name).", ad: nil, hasAD: nil, hasNext: nil, title: nil,
                                posTicks: nil, runTicks: nil, book: nil, bookID: nil, hasPrev: nil, sleepVal: nil)
            return
        }
        guard me.ready, !me.switching, var link = castLink else { return }
        if !link.alive {
            if together.inBackground { return }          // (looked at again when the app is opened)
            // the connection closed while the app was in the background: back to what plays there
            me.switching = true
            let back = await castConnect()
            var ok = false
            if let b = back { ok = await b.rejoin() }
            guard cst === me else { return }
            me.switching = false
            guard ok, let l = back else {
                castSave(false); castEndStream(me); cst = nil
                say("\(name) isn't playing \(me.title) any more."); await castTick(); return
            }
            link = l
        }
        switch link.ended {
        case "stopped":
            castSave(false); castEndStream(me); cst = nil
            say("Stopped on \(name): \(me.title)."); await castTick(); return
        case "finished":
            if me.kind == "book" {
                if me.ti + 1 < me.tracks.count { _ = await castBookLoad(me.ti + 1, 0); return }
                castSave(true); cst = nil; say("Finished \(me.title)."); await castTick(); return
            }
            castSave(true)
            me.switching = true
            guard me.hasNext, let api = api else { castEndStream(me); cst = nil; say("Finished \(me.title)."); await castTick(); return }
            let nx = try? await api.get("api/play/listen/next", ["item": me.item, "kind": "video"], as: NextResponse.self)
            guard cst === me else { return }
            castEndStream(me)
            if let n = nx?.item { say("Next: \(n.label)."); castStartVideo(n, resume: false) }
            else { cst = nil; say("That was the last episode."); await castTick() }
            return
        default: break
        }
        let pos = castPos(), paused = link.paused
        if !paused && Date().timeIntervalSince(me.lastSave) > 30 { castSave(false) }
        if me.kind == "book" {
            let i = castChapter(pos)
            var t = (paused ? "Paused" : "Playing") + " on \(name): \(me.title)" + (me.author.isEmpty ? "" : " by \(me.author)") + "."
            if i >= 0 { t += " Chapter \(i + 1) of \(me.chapters.count): \(me.chapters[i].title)." }
            tvStatus = TVStatus(playing: true, paused: paused, text: t, ad: nil, hasAD: nil,
                                hasNext: !me.chapters.isEmpty && i < me.chapters.count - 1, title: me.title,
                                posTicks: pos * 10_000_000, runTicks: me.duration * 10_000_000, book: true, bookID: me.item,
                                hasPrev: !me.chapters.isEmpty, sleepVal: nil)
        } else {
            tvStatus = TVStatus(playing: true, paused: paused, text: (paused ? "Paused" : "Playing") + " on \(name): \(me.title).",
                                ad: nil, hasAD: nil, hasNext: me.hasNext, title: me.title, posTicks: pos * 10_000_000,
                                runTicks: me.runtime > 0 ? me.runtime * 10_000_000 : nil, book: false, bookID: nil, hasPrev: nil, sleepVal: nil)
        }
    }

    /// A button for the Cast device (the same names as the TV's).
    func castCmd(_ c: String) {
        Task {
            let me = cst
            let name = castName
            if c == "stop" {
                if let me = me { castSave(false); castEndStream(me) }
                cst = nil
                castLink?.stopApp(); castLink?.close(); castLink = nil
                showPlayer = false
                say("Stopped."); await castTick(); return
            }
            if c == "volup" || c == "voldown" {
                guard let link = await castConnect() else { say(castErr()); return }
                let v = await link.changeVolume(up: c == "volup")
                say(v < 0 ? "Couldn't change the volume." : "Volume \(v).")
                return
            }
            guard let me = me, me.ready, let link = castLink else { say(me == nil ? "Nothing is playing on \(name)." : "Still getting it ready."); return }
            switch c {
            case "pause": link.pause(); castSave(false); say("Paused.")
            case "unpause", "play": link.play(); say("Playing.")
            case "back30", "back10", "fwd30":
                let d: Double = c == "back30" ? -30 : c == "back10" ? -10 : 30
                let np = max(0, castPos() + d)
                if me.kind == "book" { await castBookSeek(np) } else { link.seek(np) }
                say((d < 0 ? "Back" : "Forward") + " \(Int(abs(d))) seconds.")
            case "next", "prev":
                if me.kind == "book" {
                    let ch = me.chapters
                    guard !ch.isEmpty else { say("This book has no chapters."); return }
                    let pos = castPos()
                    var i = castChapter(pos)
                    if c == "next" { guard i + 1 < ch.count else { say("This is the last chapter."); return }; i += 1 }
                    else { if i < 0 { i = 0 } else if pos - ch[i].start < 5 && i > 0 { i -= 1 } }
                    await castBookSeek(ch[i].start)
                    say("Chapter \(i + 1) of \(ch.count): \(ch[i].title).")
                } else if c == "next", let api = api {
                    castSave(false)
                    let nx = try? await api.get("api/play/listen/next", ["item": me.item, "kind": "video"], as: NextResponse.self)
                    if let n = nx?.item { castEndStream(me); castStartVideo(n, resume: false) } else { say("There is no next episode.") }
                }
            default:
                say("That can't be done while casting.")
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            link.refresh()
            await castTick()
        }
    }

    // MARK: AirPlay

    /// The phone's sound (and the video) goes to an Apple TV or AirPlay TV now.
    var airplayRouted: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// AirPlay: the video plays from this phone and goes on to the TV chosen with the AirPlay button.
    func airplayStartVideo(_ it: Item, resume: Bool) {
        if phone.active { phone.stop(saving: true, quiet: true, notify: false) }
        if book.active { book.stop(saving: true, quiet: true, notify: false) }
        video.start(it, resume: resume, show: videoOK)
        if !videoOK { showPlayer = true }
        if !airplayRouted {
            announce("Choose the Apple TV or AirPlay TV with the AirPlay button in Now playing.")
        }
    }

    /// A button for AirPlay (the same names as the TV's): the video or the book on this phone.
    func airplayCmd(_ c: String) {
        if book.active {
            switch c {
            case "pause", "unpause", "play": book.togglePause()
            case "back30": book.skip(-30)
            case "fwd30": book.skip(30)
            case "next": book.nextChapter()
            case "prev": book.previousChapter()
            case "stop": book.stop()
            default: say("Use the TV's own remote for that.")
            }
            return
        }
        guard video.active else { say("Nothing is playing."); return }
        switch c {
        case "pause", "unpause", "play": video.playPause()
        case "back30": video.skip(-30); say("Back 30 seconds.")
        case "fwd30": video.skip(30); say("Forward 30 seconds.")
        case "stop": video.stop(); showPlayer = false; say("Stopped.")
        default: say("Use the TV's own remote for that.")
        }
    }
}
