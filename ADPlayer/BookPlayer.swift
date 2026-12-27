import Foundation
import AVFoundation
import MediaPlayer
import UIKit

struct SleepChoice: Hashable {
    let value: String
    let label: String
}

/// Audiobooks on this phone. The book's own files are played one after another (passed through
/// the PC, which keeps the Audiobookshelf key), so skipping and speed are instant. Her place is
/// saved to Audiobookshelf, so its own apps carry on from the same spot.
@MainActor
final class BookPlayer: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var preparing = false
    @Published private(set) var bookID = ""
    @Published private(set) var title = ""
    @Published private(set) var author = ""
    @Published private(set) var paused = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var chapters: [BookChapter] = []
    @Published private(set) var sleepChoice = "off"
    @Published private(set) var speed: Double = BookPlayer.savedSpeed()

    @Published private(set) var reconnecting = false

    var api: @MainActor () -> API? = { nil }
    var say: @MainActor (String) -> Void = { _ in }
    var onEnded: @MainActor () -> Void = {}
    /// Playing together: each step of getting the book ready goes to the PC's log (to see where a phone gets stuck).
    var trace: ((String) -> Void)?

    /// Set while listening together: the end of the book goes to the shared clock.
    var togetherEnded: (@MainActor () -> Void)?

    nonisolated static let speeds: [Double] = [0.75, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
    nonisolated static let sleepChoices: [SleepChoice] = [
        SleepChoice(value: "off", label: "Off"), SleepChoice(value: "15", label: "15 minutes"),
        SleepChoice(value: "30", label: "30 minutes"), SleepChoice(value: "45", label: "45 minutes"),
        SleepChoice(value: "60", label: "1 hour"), SleepChoice(value: "chapter", label: "End of this chapter")]

    private var tracks: [BookTrack] = []
    private var forceTx = Set<Int>()          // parts this phone couldn't play as they are: use the PC's MP3
    private var part = 0                      // which file is loaded
    private var base: Double = 0              // the PC's MP3 of a part starts part-way in: this far
    private var pendingOffset: Double = 0     // where in the part the one being loaded starts
    private var switching = false
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var generation = 0
    private var loadGeneration = 0
    private var lastSave = Date.distantPast
    private var sleepAt: Date?
    private var sleepPosition: Double?
    private var artwork: MPMediaItemArtwork?
    private var chapterShown = -2
    private var startTask: Task<Void, Never>?
    private var failObserver: NSObjectProtocol?
    private var retryTask: Task<Void, Never>?
    private var retries = 0
    private var together = false
    private let still = StandStill()
    private var pieces = false                // the book comes as pieces fetched onto the phone (newer PC)
    private var offline: Offline.Saved?       // downloaded: every piece is already on the phone
    private var away = false                  // the PC says this phone is away from home (audio quality applies)
    private var dolbyCopy = false             // the book's Dolby sound played as it is (the PC's ready-made parts)
    /// Books whose Dolby sound didn't play on this phone: the PC's converted copy for them until the app is opened again.
    private static var noDolby = Set<String>()
    private var stallSince: Date?             // stopped to load since (Auto's step down)
    private var pieceWaitSince: Date?         // waiting for a piece to arrive on the phone since
    private var waitSince: Date?              // the player stopped to load since (for the record)
    private var streamPieces = Set<Int>()     // pieces that couldn't be fetched: played straight from the PC
    private var fetchTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var wantPlay = false              // what the buttons asked for while a piece loads (it plays, or stays paused)
    private var lastPlaying = Date.distantPast
    private var startArgs: (id: String, label: String, at: Double?)?
    private var togetherFails = 0
    /// Listening together: the room's speed (each new piece starts at it, and the lock screen shows it).
    var roomSpeed: Double? {
        didSet { if roomSpeed != oldValue { updateNowPlaying() } }
    }

    init() {}

    /// The buttons can work it.
    var canControl: Bool { active && !preparing && player != nil }

    /// Playing now, or a moment ago (iPhone may already have paused it when a call or the headphones come in).
    var wasPlaying: Bool { canControl && ((player?.rate ?? 0) != 0 || (switching && wantPlay) || Date().timeIntervalSince(lastPlaying) < 2.5) }

    private var playSpeed: Double { together ? (roomSpeed ?? 1) : speed }

    nonisolated private static func savedSpeed() -> Double {
        let v = UserDefaults.standard.double(forKey: "bookSpeed")
        return (v >= 0.5 && v <= 3) ? v : 1
    }

    nonisolated static func speedLabel(_ v: Double) -> String {
        v == 1 ? "Normal speed" : "\(number(v)) times"
    }

    nonisolated static func number(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// Files iPhone plays as they are; anything else comes as MP3 from the PC.
    nonisolated static func playsDirectly(_ t: BookTrack) -> Bool {
        let codec = (t.codec ?? "").lowercased()
        if !codec.isEmpty {
            return ["mp3", "aac", "alac", "flac", "ac3", "eac3", "pcm_s16le", "pcm_s24le"].contains(codec)
        }
        let mime = (t.mime ?? "").lowercased()
        return mime.contains("mpeg") || mime.contains("mp4") || mime.contains("aac") || mime.contains("flac") || mime.contains("m4a")
    }

    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: what to say

    var statusText: String {
        if !active { return "Nothing is playing on this phone." }
        if preparing { return "Getting \(title) ready…" }
        var s = "\(paused ? "Paused" : "Playing") on this phone: \(title)" + (author.isEmpty ? "" : " by \(author)") + "."
        if let chapter = chapterSentence(position) { s += " " + chapter }
        if duration > 0 { s += " \(Speak.position(position)) of \(Speak.duration(duration))." }
        if speed != 1 { s += " Speed \(BookPlayer.number(speed)) times." }
        if let sleep = sleepText { s += " " + sleep }
        return s
    }

    var sleepText: String? {
        if let at = sleepAt { return "Pausing in \(Speak.count(max(1, Int((at.timeIntervalSinceNow / 60).rounded())), "minute"))." }
        if sleepPosition != nil { return "Pausing at the end of this chapter." }
        return nil
    }

    func chapterSentence(_ pos: Double) -> String? {
        guard let i = chapterIndex(pos) else { return nil }
        return chapters.spoken(i)
    }

    func chapterIndex(_ pos: Double) -> Int? {
        var found: Int?
        for (n, c) in chapters.enumerated() {
            if c.start <= pos + 0.5 { found = n } else { break }
        }
        return found
    }

    /// Ready to play (for listening together).
    var ready: Bool { active && !preparing && !switching && player != nil }

    /// Waiting for more of the book to arrive.
    var buffering: Bool {
        guard let p = player, active, !preparing else { return false }
        return switching || reconnecting || p.timeControlStatus == .waitingToPlayAtSpecifiedRate
    }

    var rate: Double { Double(player?.rate ?? 0) }

    /// Listening together: plays at this speed (the shared speed, a little faster or slower to keep in step).
    func play(rate r: Double) {
        guard active, !preparing, let p = player else { return }
        wantPlay = true
        p.defaultRate = Float(r)
        p.rate = Float(r)
    }

    var hasNextChapter: Bool {
        guard !chapters.isEmpty else { return false }
        return (chapterIndex(currentTime()) ?? -1) < chapters.count - 1
    }

    /// Where she is in the whole book, in seconds.
    func currentTime() -> Double {
        guard active, !preparing, part < tracks.count else { return position }
        if switching { return tracks[part].start + pendingOffset }
        let t = player?.currentTime().seconds ?? 0
        return tracks[part].start + base + (t.isFinite ? t : 0)
    }

    private func partIndex(_ pos: Double) -> Int {
        var i = tracks.count - 1
        while i > 0 && pos < tracks[i].start - 0.01 { i -= 1 }
        return max(0, i)
    }

    // MARK: starting

    /// at: start here (seconds into the book), e.g. a chapter. Otherwise her place when resume is true.
    /// noplay: get ready at that place without playing (listening together: the shared clock says when).
    func start(id: String, label: String, resume: Bool, at: Double?, noplay: Bool = false) {
        if noplay { trace?("book: getting \(id) ready at \(Int(at ?? -1)) s") }
        if !noplay && active && !preparing && bookID == id, let at = at {          // a chapter of the book that's playing
            seek(to: at)
            if paused { play() }
            say(chapterSentence(at) ?? "Playing from \(Speak.position(at)).")
            return
        }
        stop(saving: true, quiet: true, notify: false)
        guard let api = api() else { return }
        generation += 1
        let gen = generation
        configureAudioSession()
        active = true
        preparing = true
        bookID = id
        title = label
        author = ""
        paused = false
        position = 0
        duration = 0
        chapters = []
        tracks = []
        forceTx = []
        dolbyCopy = false
        sleepAt = nil
        sleepPosition = nil
        sleepChoice = "off"
        artwork = nil
        chapterShown = -2
        together = noplay
        if startArgs?.id != id || !noplay { togetherFails = 0 }
        startArgs = (id, label, at)
        retries = 0
        reconnecting = false
        wantPlay = !noplay
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: label,
                                                           MPMediaItemPropertyArtist: "Getting it ready",
                                                           MPNowPlayingInfoPropertyPlaybackRate: 0.0]
        if !noplay { say("Getting \(label) ready.") }

        offline = nil
        let saved = Offline.shared.ready(id, "book")
        startTask = Task { [weak self] in
            do {
                let b: BookDetail
                var place: Double
                var finished: Bool
                if let s = saved, let d = s.detail, let local = try? JSONDecoder().decode(BookDetail.self, from: d) {
                    // downloaded: plays from the phone; her place from the PC if it answers quickly, else the phone's
                    b = local
                    place = s.pos
                    finished = false
                    if !Places.pending(id), let fresh = await BookPlayer.quickDetail(api, id) {
                        place = fresh.position
                        finished = fresh.finished
                    }
                } else {
                    var q = ["id": id]
                    let abr = AudioQuality.ask("book:" + id)
                    if !abr.isEmpty { q["abr"] = abr }
                    // (the phone plays Dolby itself - the PC's copied parts start at once and keep the Atmos; the PC
                    // converted them first, most of a minute for each 10 minutes)
                    if !BookPlayer.noDolby.contains(id) { q["can"] = "ac3,eac3" }
                    b = try await api.get("api/play/books/book", q, as: BookDetail.self)
                    place = b.position
                    finished = b.finished
                    // a place kept on the phone that the PC hasn't had yet is the newest
                    if let mine = Places.pendingPos(id) { place = mine; finished = false }
                }
                guard let self = self, gen == self.generation else { return }
                guard !b.tracks.isEmpty else { throw APIError.server("That book has no audio.") }
                self.away = b.away == true
                self.dolbyCopy = saved?.detail == nil && b.abr == nil && !BookPlayer.noDolby.contains(id) &&
                    b.tracks.contains { ["ac3", "eac3"].contains(($0.codec ?? "").lowercased()) }
                self.stallSince = nil
                self.title = b.title
                self.author = b.author ?? ""
                self.duration = b.duration
                self.chapters = b.chapters.numbered(b.duration)
                if let s = saved, saved?.detail != nil {
                    let list: [(String, Double, Double)] = (b.segs?.isEmpty == false) ? b.segs!.map { ($0.url, $0.start, $0.duration) }
                                                                                     : b.tracks.map { ($0.url, $0.start, $0.duration) }
                    self.tracks = list.map { x in
                        BookTrack(start: x.1, duration: x.2, ino: "", mime: nil, codec: x.0.hasSuffix(".mp3") ? "mp3" : "aac", url: x.0, tx: "")
                    }
                    self.pieces = true
                    self.offline = s
                } else if let segs = b.segs, !segs.isEmpty {
                    // the piece it starts in is fetched onto the phone first, then the next ones while it plays
                    self.tracks = segs.map { s in
                        BookTrack(start: s.start, duration: s.duration, ino: "", mime: nil,
                                  codec: s.url.hasSuffix(".mp3") ? "mp3" : "aac", url: s.url, tx: "")
                    }
                    self.pieces = true
                    BookParts.keepOnly(id, urls: segs.map { $0.url })
                } else {
                    self.tracks = b.tracks
                }
                var pos = at ?? ((resume && !finished) ? max(0, place - 2) : 0)
                if b.duration > 0 && pos >= b.duration - 2 { pos = 0 }
                self.position = pos
                self.makePlayer()
                let i = self.partIndex(pos)
                self.load(i, pos - self.tracks[i].start, play: !noplay, announce: !noplay)
                let coverFile = Offline.dir("book", id).appendingPathComponent("cover.jpg")
                if self.offline != nil && FileManager.default.fileExists(atPath: coverFile.path) { self.loadArtwork(coverFile, gen: gen) }
                else if let cover = b.cover { self.loadArtwork(api.media(cover), gen: gen) }
            } catch is CancellationError {
                return
            } catch {
                guard let self = self, gen == self.generation else { return }
                let message = error.localizedDescription
                if self.together { self.togetherFailed(message); return }
                self.stop(saving: false, quiet: true, notify: true)
                self.say(message)
            }
        }
    }

    private func makePlayer() {
        let p = AVPlayer()
        p.allowsExternalPlayback = true
        p.defaultRate = Float(playSpeed)
        player = p
        controlObservation = p.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor in self?.controlChanged(status) }
        }
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Listening together, getting the book ready went wrong: tried again in a little while (the others wait for
    /// this phone - the screen stays, and Leave still works).
    private func togetherFailed(_ message: String) {
        guard together, let a = startArgs else { return }
        trace?("book: failed - \(message)")
        togetherFails += 1
        let n = togetherFails
        if n == 1 { say(message + " Trying again.") }
        let at = switching || preparing ? (a.at ?? position) : currentTime()
        let gen = generation
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(min(30, 5 * n)) * 1_000_000_000)
            guard let self = self, gen == self.generation, self.together, self.active else { return }
            self.retryTask = nil
            self.start(id: a.id, label: a.label, resume: false, at: at, noplay: true)
        }
    }

    /// iPhone's sound system restarted (it happens, rarely): the player is made again at the same place.
    func mediaReset() {
        guard active, !preparing, player != nil, !tracks.isEmpty, part < tracks.count else { return }
        configureAudioSession()
        let pos = switching ? tracks[part].start + pendingOffset : position
        let play = (!paused || (switching && wantPlay)) && !together
        tearDown()
        makePlayer()
        let i = partIndex(pos)
        load(i, pos - tracks[i].start, play: play)
    }

    /// Loads one file of the book, starting `offset` seconds into it.
    private func load(_ i: Int, _ offset: Double, play: Bool, announce: Bool = false) {
        guard let p = player, let api = api(), i >= 0, i < tracks.count else { return }
        let t = tracks[i]
        let off = max(0, min(offset, max(0, t.duration - 0.5)))
        part = i
        pendingOffset = off
        switching = true
        wantPlay = play
        loadGeneration += 1
        let lg = loadGeneration
        // (a piece that isn't on the phone yet plays straight from the PC at once - it waited for all 10 minutes of it
        // first, half a minute for a book in Atmos, longer playing together; the next ones are fetched while it plays)
        pieceWaitSince = nil
        let direct = pieces || (!forceTx.contains(i) && BookPlayer.playsDirectly(t))
        base = direct ? 0 : off
        let path = direct ? t.url : t.tx + "?t=" + String(format: "%.1f", off)
        let local = pieces ? localPiece(i) : nil
        guard let url = local ?? api.media(path) else { return }
        trace?("book: part \(i) of \(tracks.count) " + (local != nil ? "from the phone" : "straight from the PC") + String(format: ", from %.0f s into it", off))
        statusObservation?.invalidate()
        statusObservation = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        if let f = failObserver { NotificationCenter.default.removeObserver(f) }
        failObserver = nil
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain
        if direct { item.preferredForwardBufferDuration = 300 }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let status = observed.status
            Task { @MainActor in
                self?.itemStatusChanged(status, lg: lg, index: i, offset: off, direct: direct, play: play, announce: announce)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.partEnded(lg) }
        }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lostConnection(lg) }
        }
        p.replaceCurrentItem(with: item)
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, lg: Int, index: Int, offset: Double, direct: Bool, play: Bool, announce: Bool) {
        guard lg == loadGeneration, let p = player else { return }
        if together { trace?("book: part \(index) " + (status == .failed ? "failed: \(p.currentItem?.error?.localizedDescription ?? "?")" : status == .readyToPlay ? "can play (switching \(switching))" : "status \(status.rawValue)")) }
        if status == .failed {
            if BookPlayer.isNetwork(p.currentItem?.error) && retries < 60 {   // the connection: try again shortly
                lostConnection(lg)
                return
            }
            if pieces {                                   // the phone's copy didn't play: straight from the PC instead
                if !streamPieces.contains(index) {
                    if let f = BookParts.have(bookID, index, tracks[index].url) { try? FileManager.default.removeItem(at: f) }
                    streamPieces.insert(index)
                    load(index, offset, play: play, announce: announce)
                    return
                }
                if dolbyCopy, let a = startArgs {             // its Dolby sound didn't play here: the PC's converted copy
                    trace?("book: Dolby part \(index) didn't play (\(p.currentItem?.error?.localizedDescription ?? "?")) - the PC's converted copy instead")
                    BookPlayer.noDolby.insert(a.id)
                    say("This phone couldn't play the Dolby sound of \(title) as it is - playing the PC's copy instead.")
                    let at = tracks[index].start + offset
                    preparing = true                          // (made again from the start, not a seek in this one)
                    start(id: a.id, label: a.label, resume: false, at: at, noplay: together)
                    return
                }
                let name = title
                if together { togetherFailed("This phone couldn't play \(name)."); return }
                stop(saving: false, quiet: true, notify: true)
                say("This phone couldn't play \(name).")
                return
            }
            if direct {                                   // try the PC's MP3 of this part instead
                forceTx.insert(index)
                load(index, offset, play: play, announce: announce)
                return
            }
            let name = title
            if together { togetherFailed("This phone couldn't play \(name)."); return }
            stop(saving: false, quiet: true, notify: true)
            say("This phone couldn't play \(name).")
            return
        }
        guard status == .readyToPlay, switching else { return }
        if direct && offset > 0.5 {
            p.seek(to: CMTime(seconds: offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in self?.partReady(lg: lg, play: play, announce: announce) }
            }
        } else {
            partReady(lg: lg, play: play, announce: announce)
        }
    }

    private func partReady(lg: Int, play: Bool, announce: Bool) {
        guard lg == loadGeneration, let p = player else { return }
        if together { trace?("book: ready" + (reconnecting ? " (after reconnecting)" : "")) }
        switching = false
        preparing = false
        if reconnecting { say("Back again.") }
        reconnecting = false
        retries = 0
        togetherFails = 0
        if wantPlay {
            p.defaultRate = Float(playSpeed)
            p.play()
        }
        position = currentTime()
        updateNowPlaying()
        prefetch(after: part)
        if announce {
            let pos = position
            say("Playing \(title)" + (author.isEmpty ? "" : " by \(author)") + " on this phone" +
                (pos > 5 ? " from \(Speak.position(pos))" : "") + ".")
        }
    }

    /// While it plays: the next two pieces are fetched onto the phone.
    private func prefetch(after i: Int) {
        guard pieces, offline == nil, i + 1 < tracks.count else { return }
        prefetchTask?.cancel()
        let id = bookID, gen = generation, upto = min(i + 2, tracks.count - 1)
        let wanted = Array(tracks[(i + 1)...upto].enumerated()).map { (i + 1 + $0.offset, $0.element.url) }
        prefetchTask = Task { [weak self] in
            for (j, path) in wanted {
                guard let self = self, gen == self.generation, !Task.isCancelled, let api = self.api(), let u = api.media(path) else { return }
                if BookParts.have(id, j, path) != nil { continue }
                // (one download at a time: not while the part playing is still loading ahead from the PC - with a book in
                // Atmos on a slow Wi-Fi, the two at once slowed this phone and everyone's play together; a minute and a
                // half at most, then it goes ahead anyway)
                var waited = 0
                while waited < 90, self.streamLoading() {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    waited += 2
                    guard gen == self.generation, !Task.isCancelled else { return }
                }
                let t0 = Date()
                self.trace?("book: fetching part \(j) onto the phone")
                guard let f = await Downloads.fetch(u, to: BookParts.file(id, j, path)) else { self.trace?("book: part \(j) didn't arrive"); return }
                let mb = Double(((try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber)?.int64Value ?? 0) / 1_048_576
                self.trace?(String(format: "book: part %d on the phone - %.1f MB in %.0f s", j, mb, Date().timeIntervalSince(t0)))
            }
        }
    }

    /// The part playing comes from the PC and is still loading ahead (it loads up to 5 minutes ahead, then stops).
    private func streamLoading() -> Bool {
        guard part < tracks.count, localPiece(part) == nil, let item = player?.currentItem, item.status == .readyToPlay else { return false }
        if item.isPlaybackBufferFull { return false }
        let now = item.currentTime().seconds
        let loaded = item.loadedTimeRanges.map { $0.timeRangeValue }.filter { $0.start.seconds <= now + 1 }.map { ($0.start + $0.duration).seconds }.max() ?? now
        let goal = min(tracks[part].duration, now + max(30, item.preferredForwardBufferDuration - 10))
        return loaded < goal - 1
    }

    private func partEnded(_ lg: Int) {
        guard lg == loadGeneration, active else { return }
        if part + 1 < tracks.count {
            load(part + 1, 0, play: true)
            return
        }
        save(finished: true)
        if together, let ended = togetherEnded { ended(); return }
        let done = title
        stop(saving: false, quiet: true, notify: true)
        say("Finished \(done).")
    }

    // MARK: staying up when the connection drops

    nonisolated static func isNetwork(_ error: Error?) -> Bool {
        guard let e = error as NSError? else { return false }
        if e.domain == NSURLErrorDomain { return true }
        if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError, u.domain == NSURLErrorDomain { return true }
        return false
    }

    private func lostConnection(_ lg: Int) {
        guard lg == loadGeneration, active, retryTask == nil else { return }
        if together { trace?("book: lost the connection (try \(retries + 1))") }
        let wasPlaying = (player?.rate ?? 0) != 0 || !paused
        retries += 1
        if !reconnecting && !together { say("The connection dropped - carrying on as soon as it's back.") }
        reconnecting = true
        let wait = UInt64(min(10, retries)) * 1_000_000_000
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard let self = self else { return }
            self.retryTask = nil
            guard self.active, self.reconnecting else { return }
            self.reloadHere(play: wasPlaying && !self.together)
        }
    }

    /// Loads the part that's playing again, from the same place (and the PC's address as it is now).
    private func reloadHere(play: Bool) {
        guard active, !tracks.isEmpty, part < tracks.count else { return }
        let pos = switching ? tracks[part].start + pendingOffset : currentTime()
        load(part, pos - tracks[part].start, play: play)
    }

    /// The phone found a network again: don't wait for the next try.
    func networkBack() {
        guard active, reconnecting else { return }
        retryTask?.cancel()
        retryTask = nil
        reloadHere(play: !together)
    }

    /// The PC's address changed (home Wi-Fi / away): carry on at the new address.
    func rebase() {
        guard active, !preparing, !switching, part < tracks.count else { return }
        if pieces && !streamPieces.contains(part) && localPiece(part) != nil { return }     // on the phone: nothing to do
        reloadHere(play: (player?.rate ?? 0) != 0)
    }

    private func controlChanged(_ status: AVPlayer.TimeControlStatus) {
        // (for the record, playing together: a stop to load, and how long it lasted)
        if status == .waitingToPlayAtSpecifiedRate {
            if waitSince == nil { waitSince = Date(); trace?("book: stopped to load at \(Int(currentTime())) s, part \(part) " + (localPiece(part) != nil ? "from the phone" : "from the PC")) }
        } else if let w = waitSince {
            waitSince = nil
            trace?(String(format: "book: loaded again after %.1f s", Date().timeIntervalSince(w)))
        }
        guard !switching else { return }
        let was = paused
        paused = status == .paused
        if status == .playing { lastPlaying = Date() }
        // paused (by anything: a button, a call, the headphones): her place is kept straight away
        // (not at the very end - that's kept as finished)
        if paused && !was && Date().timeIntervalSince(lastSave) > 1 && !(duration > 0 && currentTime() > duration - 3) {
            save(finished: false)
        }
        if status != .paused && was && active && !preparing && !together {
            let id = bookID
            still.newer(api(), book: true, item: id, from: currentTime(),
                        here: { [weak self] in
                            guard let s = self, s.active, !s.preparing, s.bookID == id, !s.together, !s.paused else { return nil }
                            return s.currentTime() },
                        go: { [weak self] t in
                            self?.seek(to: t)
                            self?.say("Carrying on from \(Speak.position(t)), where it was left on another device.") })
        }
        updateNowPlaying()
    }

    private func tick() {
        // stopped to load for 8 seconds - waiting for the next piece to arrive, or the player waiting for more - away
        // from home, on Auto: one step lower from here, for the rest of this book
        if active, !preparing, wantPlay, away, offline == nil, !together {
            let stuck = (switching && pieceWaitSince != nil) || (!switching && player?.timeControlStatus == .waitingToPlayAtSpecifiedRate)
            if stuck {
                let since = stallSince ?? Date()
                stallSince = since
                if Date().timeIntervalSince(since) >= 8, let next = AudioQuality.stepDown("book:" + bookID) {
                    stallSince = nil
                    let (id, label) = (bookID, title)
                    let at = currentTime()                // (while a piece loads: where it's loading from)
                    say("The connection is slow - playing the book at \(next) kbps.")
                    start(id: id, label: label, resume: false, at: at)
                    return
                }
            } else { stallSince = nil }
        }
        guard active, !preparing, !switching else { return }
        position = currentTime()
        let playing = (player?.rate ?? 0) != 0
        if playing { lastPlaying = Date() }
        if playing && Date().timeIntervalSince(lastSave) > 30 { save(finished: false) }
        let timeUp = sleepAt.map { Date() >= $0 } ?? false
        let chapterOver = sleepPosition.map { position >= $0 - 0.5 } ?? false
        if playing && (timeUp || chapterOver) {
            sleepAt = nil
            sleepPosition = nil
            sleepChoice = "off"
            pause(quiet: true)
            say("Sleep timer: paused.")
        }
        let shown = chapterIndex(position) ?? -1
        if shown != chapterShown {                         // a new chapter: show its name on the lock screen
            chapterShown = shown
            updateNowPlaying()
        }
    }

    // MARK: buttons

    func togglePause(quiet: Bool = false) {
        guard active, !preparing, let p = player else { return }
        if switching ? !wantPlay : p.rate == 0 {
            play()
            if !quiet { say("Playing.") }
        } else {
            pause(quiet: quiet)
        }
    }

    func pause(quiet: Bool = false) {
        guard active, let p = player else { return }
        wantPlay = false
        if switching { paused = true }
        p.pause()
        save(finished: false)
        if !quiet { say("Paused.") }
    }

    func play() {
        guard active, !preparing, let p = player else { return }
        wantPlay = true
        if reconnecting { networkBack(); return }
        if switching { paused = false; return }           // it plays once the piece is ready
        configureAudioSession()
        p.defaultRate = Float(playSpeed)
        p.play()
    }

    func seek(to target: Double) {
        guard active, !preparing, let p = player, !tracks.isEmpty else { return }
        let pos = max(0, duration > 0 ? min(target, duration - 1) : target)
        position = pos
        let i = partIndex(pos)
        let wasPlaying = p.rate != 0 || (switching && wantPlay)
        if i == part && !switching && !forceTx.contains(i) && BookPlayer.playsDirectly(tracks[i]) {
            p.seek(to: CMTime(seconds: pos - tracks[i].start, preferredTimescale: 600)) { [weak self] _ in
                Task { @MainActor in self?.updateNowPlaying() }
            }
        } else {
            load(i, pos - tracks[i].start, play: wasPlaying)
        }
    }

    func skip(_ by: Double, quiet: Bool = false) {
        guard active, !preparing else { return }
        let t = max(0, min(currentTime() + by, max(0, duration - 1)))
        seek(to: t)
        if !quiet { say("\(by < 0 ? "Back" : "Forward") \(Int(abs(by))) seconds. Now at \(Speak.position(t)).") }
    }

    func nextChapter(quiet: Bool = false) {
        guard active, !preparing else { return }
        guard !chapters.isEmpty else { if !quiet { say("This book has no chapters.") }; return }
        var i = chapterIndex(currentTime()) ?? -1
        if i + 1 >= chapters.count { if !quiet { say("This is the last chapter.") }; return }
        i += 1
        seek(to: chapters[i].start)
        if !quiet { say(chapters.spoken(i)) }
        lastSave = Date.distantPast                         // saved on the next tick
    }

    /// Back to the start of this chapter, or to the one before when it has only just started.
    func previousChapter(quiet: Bool = false) {
        guard active, !preparing else { return }
        guard !chapters.isEmpty else { if !quiet { say("This book has no chapters.") }; return }
        let pos = currentTime()
        var i = chapterIndex(pos) ?? 0
        if pos - chapters[i].start < 5 && i > 0 { i -= 1 }
        seek(to: chapters[i].start)
        if !quiet { say(chapters.spoken(i)) }
        lastSave = Date.distantPast
    }

    func setSpeed(_ v: Double) {
        speed = v
        UserDefaults.standard.set(v, forKey: "bookSpeed")
        if let p = player {
            p.defaultRate = Float(v)
            if p.rate != 0 { p.rate = Float(v) }
        }
        updateNowPlaying()
        say(v == 1 ? "Normal speed." : "Speed \(BookPlayer.number(v)) times.")
    }

    func setSleep(_ choice: String) {
        sleepAt = nil
        sleepPosition = nil
        sleepChoice = choice
        switch choice {
        case "off":
            say("Sleep timer off.")
        case "chapter":
            let pos = currentTime()
            if let i = chapterIndex(pos) {
                let c = chapters[i]
                sleepPosition = c.end > c.start ? c.end : (i + 1 < chapters.count ? chapters[i + 1].start : duration)
            } else {
                sleepPosition = chapters.first?.start ?? duration
            }
            say(chapters.isEmpty ? "It will pause at the end of the book." : "It will pause at the end of this chapter.")
        default:
            let minutes = Int(choice) ?? 15
            sleepAt = Date().addingTimeInterval(Double(minutes) * 60)
            say("It will pause in \(Speak.count(minutes, "minute")).")
        }
    }

    /// saving: keep her place in Audiobookshelf. quiet: don't say "Stopped". notify: tell the app it's over.
    func stop(saving: Bool = true, quiet: Bool = false, notify: Bool = true) {
        let wasActive = active
        if saving && active && !preparing { save(finished: false) }
        generation += 1
        loadGeneration += 1
        startTask?.cancel()
        startTask = nil
        fetchTask?.cancel()
        fetchTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        pieces = false
        streamPieces = []
        retryTask?.cancel()
        retryTask = nil
        tearDown()
        reconnecting = false
        together = false
        roomSpeed = nil
        wantPlay = false
        active = false
        preparing = false
        paused = false
        switching = false
        bookID = ""
        sleepAt = nil
        sleepPosition = nil
        sleepChoice = "off"
        if wasActive { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        if wasActive && !quiet { say("Stopped.") }
        if wasActive && notify { onEnded() }
    }

    /// The app is going to the background: keep her place, just in case.
    func saveNow() {
        if active && !preparing { save(finished: false) }
    }

    // MARK: plumbing

    // the last save's moment, place and book (how long was listened in between is worked out from them)
    private var lsT = 0.0, lsPos = 0.0, lsID = ""

    private func save(finished: Bool) {
        guard let api = api(), active, !preparing, !bookID.isEmpty else { return }
        let t = finished ? duration : currentTime()
        lastSave = Date()
        var form = ["item": bookID, "pos": String(format: "%.1f", t), "duration": String(format: "%.1f", duration),
                    "finished": finished ? "1" : "0"]
        if !finished, let a = still.ago(bookID, t, paused: !together && !(switching ? wantPlay : (player?.rate ?? 0) != 0)) { form["ago"] = a }
        Offline.shared.notePos(bookID, finished ? 0 : t)
        let nowT = Date().timeIntervalSince1970
        var listened: [String: Any]? = nil
        if lsID == bookID && lsT > 0 {
            let l = OfflineListens.between(nowT - lsT, t - lsPos)
            if l > 0 { listened = ["item": bookID, "start": nowT - l, "end": nowT, "listened": l, "from": lsPos, "to": t] }
        }
        lsT = nowT; lsPos = t; lsID = bookID
        Places.send(api, "api/play/books/save", form, listened: listened)
        if finished { LastPlay.clear(bookID) } else {
            LastPlay.note(LastPlay(kind: "book", item: bookID, title: title, type: "Book", hasAD: nil, pos: t, duration: duration))
        }
    }

    private func tearDown() {
        if let o = timeObserver { player?.removeTimeObserver(o) }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        controlObservation?.invalidate()
        controlObservation = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        if let f = failObserver { NotificationCenter.default.removeObserver(f) }
        failObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func configureAudioSession() {
        if let problem = Sound.activate() { say(problem) }
    }

    /// A piece already on the phone: the download, or one fetched while playing.
    private func localPiece(_ i: Int) -> URL? {
        if let s = offline, let f = Offline.shared.file(s, i) { return f }
        guard i >= 0, i < tracks.count else { return nil }
        return BookParts.have(bookID, i, tracks[i].url)
    }

    /// The book from the PC, if it answers within a few seconds (a downloaded book doesn't wait for it).
    static func quickDetail(_ api: API, _ id: String) async -> BookDetail? {
        await withTaskGroup(of: BookDetail?.self) { g in
            g.addTask { try? await api.get("api/play/books/book", ["id": id], as: BookDetail.self) }
            g.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    private func loadArtwork(_ url: URL?, gen: Int) {
        guard let url = url else { return }
        Task { [weak self] in
            guard let result = try? await URLSession.shared.data(from: url), let image = UIImage(data: result.0) else { return }
            guard let self = self, gen == self.generation else { return }
            self.artwork = BookPlayer.makeArtwork(image)
            self.updateNowPlaying()
        }
    }

    /// The lock screen: the chapter as the title, the book as the album, the author as the artist.
    private func updateNowPlaying() {
        guard active, !preparing, let p = player else { return }
        let pos = currentTime()
        var info: [String: Any] = [MPMediaItemPropertyAlbumTitle: title, MPMediaItemPropertyArtist: author]
        if let i = chapterIndex(pos) {
            info[MPMediaItemPropertyTitle] = chapters[i].title
        } else {
            info[MPMediaItemPropertyTitle] = title
        }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = pos
        info[MPNowPlayingInfoPropertyPlaybackRate] = Double(p.rate)
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playSpeed
        if let a = artwork { info[MPMediaItemPropertyArtwork] = a }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // next and previous (headphones, the car) are 30 seconds forward and back; chapters are chosen in the app
        let c = MPRemoteCommandCenter.shared()
        c.nextTrackCommand.isEnabled = true
        c.previousTrackCommand.isEnabled = true
    }
}
