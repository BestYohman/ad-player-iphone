import Foundation
import CryptoKit
import AVFoundation
import MediaPlayer

/// "Listen on this phone": plays just the audio description track, using Apple's own player.
/// It starts streaming from the PC straight away, and meanwhile downloads the whole track to the phone;
/// once that's done it plays from the phone itself, so a weak signal or a change of network doesn't matter.
/// If the connection drops before that, it tries again by itself from the same place.
/// Keeps playing with the screen locked, and works with the lock screen, Control Center, headphones and AirPlay.
@MainActor
final class PhonePlayer: ObservableObject {
    @Published private(set) var active = false        // something is loaded: getting ready, playing or paused
    @Published private(set) var preparing = false
    @Published private(set) var progress = 0
    @Published private(set) var title = ""
    @Published private(set) var paused = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var hasNext = false
    @Published private(set) var hasAD = true
    /// Only sound, no video: nothing to say about its description
    private var onlySound: Bool { OnlySound.on || startedItem?.audioOnly == true }
    @Published private(set) var reconnecting = false

    var api: @MainActor () -> API? = { nil }
    var say: @MainActor (String) -> Void = { _ in }
    var onEnded: @MainActor () -> Void = {}
    /// Set while playing together: the end of an episode goes to the shared clock instead of straight to the next one.
    var togetherEnded: (@MainActor () -> Void)?

    private var player: AVPlayer?
    private var itemID: String?
    private var jobID: String?
    private var mediaPath: String?                    // the stream on the PC
    private var localFile: URL?                       // the whole track, once it's on the phone
    private var away = false                          // the PC says this phone is away from home (audio quality applies)
    private var startedItem: Item?                    // what's playing (Auto's step down starts it again from here)
    private var stallTask: Task<Void, Never>?
    /// the record of what the player does, for the PC's log (set while playing together)
    var trace: ((String) -> Void)?
    private var waitSince: Date?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var lastSave = Date.distantPast
    private var startTask: Task<Void, Never>?
    private var wholeTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var generation = 0
    private var didStart = false
    private var retries = 0
    private(set) var together = false
    private let still = StandStill()
    private var pendingStart: Double = 0
    private var anyAudio = "0"                        // "1": the soundtrack when there's no audio description
    private var lastPlaying = Date.distantPast
    // playing together: getting the audio ready again after a problem (the room waits for this phone)
    private var togetherItem: Item?
    private var togetherAt: Double = 0
    private var togetherSince = Date()
    private var togetherFails = 0
    /// Playing together: the room's speed (for the lock screen).
    var roomSpeed: Double? {
        didSet { if roomSpeed != oldValue { updateNowPlaying() } }
    }

    init() {}

    var statusText: String {
        if !active { return "Nothing is playing on this phone." }
        if preparing {
            return progress > 0 ? "Getting the audio of \(title) ready… \(progress) percent." : "Getting the audio of \(title) ready…"
        }
        if reconnecting { return "The connection dropped - carrying on as soon as it's back. \(title)." }
        let start = "\(paused ? "Paused" : "Playing") on this phone: \(title)."
        return duration > 0 ? start + " \(Speak.position(position)) of \(Speak.duration(duration))." : start
    }

    /// Ready to play (for playing together).
    var ready: Bool { active && didStart && !preparing && player != nil }

    /// Waiting for more of the audio to arrive.
    var buffering: Bool {
        guard let p = player, didStart else { return false }
        return p.timeControlStatus == .waitingToPlayAtSpecifiedRate || reconnecting
    }

    var currentItemID: String? { itemID }

    /// The buttons can work it (it has started).
    var canControl: Bool { active && didStart && player != nil }

    /// Playing now, or a moment ago (iPhone may already have paused it when a call or the headphones come in).
    var wasPlaying: Bool { canControl && ((player?.rate ?? 0) != 0 || Date().timeIntervalSince(lastPlaying) < 2.5) }

    func currentTime() -> Double {
        guard let t = player?.currentTime().seconds, t.isFinite else { return position }
        return t + offset
    }

    /// Playing together: its audio made on the go from this second of the video (the player's own time starts there).
    private var offset: Double = 0

    // MARK: starting

    /// The same one starts again from here (another sound track chosen for it).
    private var hereAt: Double?
    func restartHere() {
        guard active, !together, let it = startedItem else { return }
        if Offline.shared.ready(it.id, "audio") != nil { say("The download has only the sound track it was made with."); return }
        let at = currentTime()
        hereAt = at.isFinite && at > 0 ? at : nil
        start(it, resume: true)
    }

    /// together: the place to get ready at, without playing (the shared clock says when).
    /// retry: playing together, getting it ready again after a problem (not a new item).
    func start(_ item: Item, resume: Bool, together startAt: Double? = nil, retry: Bool = false) {
        stop(saving: true, quiet: true, notify: false)
        let here = hereAt; hereAt = nil
        guard let api = api() else { return }
        generation += 1
        let gen = generation
        together = startAt != nil
        offset = 0
        if together {
            togetherItem = item
            togetherAt = startAt ?? 0
            if !retry { togetherSince = Date(); togetherFails = 0 }
        } else {
            togetherItem = nil
        }
        configureAudioSession()
        active = true
        preparing = true
        progress = 0
        title = item.label
        paused = startAt != nil
        position = 0
        duration = 0
        hasNext = item.type == "Episode"
        hasAD = true
        itemID = item.id
        // the lock screen: this one (getting ready), not the one before
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: item.label,
                                                           MPMediaItemPropertyArtist: "Getting it ready",
                                                           MPNowPlayingInfoPropertyPlaybackRate: 0.0]
        // only the audio description, unless playing together (everyone hears something) or it has none
        anyAudio = (together || item.hasAD == false) ? "1" : "0"
        // downloaded: plays from the phone (no connection needed)
        if startAt == nil, let s = Offline.shared.ready(item.id, "audio"), let f = Offline.shared.file(s, 0) {
            title = s.title
            hasAD = s.hasAD
            hasNext = s.hasNext
            duration = s.runtime
            localFile = f
            let server = (item.resumeTicks ?? 0) / 10_000_000
            let at = !resume ? 0 : ((server > 0 && !Places.pending(item.id)) ? server : s.pos)
            begin(url: f, at: at > 5 ? at : 0, gen: gen, play: true, announce: true)
            return
        }
        if !together {
            say(item.hasAD == false ? "No audio description – playing the soundtrack." : "Getting the audio of \(item.label) ready.")
        }

        let startAny = anyAudio
        startedItem = item
        away = false
        let abr = startAt == nil ? AudioQuality.ask("ad:" + item.id) : ""
        startTask = Task { [weak self] in
            do {
                var soundtrack = startAny
                func prepare() async throws -> ListenJob {
                    var form = ["item": item.id, "fmt": "hls", "any": soundtrack, "whole": "1"]
                    if !abr.isEmpty { form["abr"] = abr }
                    // playing together: made on the go from where everyone is - not the whole video first
                    if let at = startAt { form["live"] = "1"; form["from"] = String(format: "%.1f", at) }
                    else if let a = TrackPick.get(item.id).a { form["aidx"] = String(a) }        // (the sound track picked for it)
                    return try await api.post("api/play/listen/prepare", form, as: ListenJob.self)
                }
                var job = try await prepare()
                guard let self = self, gen == self.generation else { return }
                self.away = job.away == true
                if soundtrack == "0" && job.hasAD == false {
                    // it has no audio description track: the soundtrack instead
                    soundtrack = "1"
                    self.anyAudio = "1"
                    self.say("No audio description – playing the soundtrack.")
                    job = try await prepare()
                    guard gen == self.generation else { return }
                }
                // her place: one the PC hasn't had yet (no connection when it was saved) is the newest
                let serverAt = (job.resumeTicks ?? 0) / 10_000_000
                let resumeAt = startAt ?? here ?? (resume ? (Places.pendingPos(item.id) ?? serverAt) : 0)
                self.title = job.title ?? item.label
                self.duration = (job.runtimeTicks ?? 0) / 10_000_000
                self.hasNext = job.hasNext ?? self.hasNext
                self.hasAD = job.hasAD ?? true
                self.jobID = job.id
                // The PC makes the audio in small pieces; playing can start once the first ones exist
                // (or, when carrying on part way through, once it has got past that point).
                while true {
                    if job.state == "failed" { throw APIError.server(job.error ?? "Couldn't get the audio ready.") }
                    let from = job.from ?? 0
                    let farEnough = resumeAt <= 5 || from + (job.encodedSeconds ?? 0) >= resumeAt + 15
                    let canStream = job.url != nil && (job.state == "ready" || ((job.playable ?? false) && farEnough))
                    // it starts as soon as it's made a little past where it plays from (playing together: made from there)
                    if canStream { break }
                    self.progress = Int(job.progress ?? 0)
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    guard gen == self.generation else { return }
                    job = try await api.get("api/play/listen/job/\(job.id)", as: ListenJob.self)
                    guard gen == self.generation else { return }
                }
                self.progress = 100
                guard let path = job.url, let url = api.media(path) else { throw APIError.server("Couldn't get the audio ready.") }
                self.mediaPath = path
                self.offset = startAt != nil ? (job.from ?? 0) : 0
                let at = startAt ?? (resumeAt > 5 ? resumeAt : 0)
                self.begin(url: url, at: max(0, at - self.offset), gen: gen, play: startAt == nil, announce: startAt == nil)
                if startAt == nil { self.fetchWhole(gen: gen) }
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

    /// Playing together, getting the audio ready went wrong: tried again in a little while (the others wait for
    /// this phone - the screen stays, and Leave still works). After a minute it streams from the PC instead.
    private func togetherFailed(_ message: String) {
        guard together, let item = togetherItem else { return }
        togetherFails += 1
        let n = togetherFails
        if n == 1 { say(message + " Trying again.") }
        let at = togetherAt
        let gen = generation
        tearDown()
        preparing = true
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(min(30, 5 * n)) * 1_000_000_000)
            guard let self = self, gen == self.generation, self.together, self.active else { return }
            self.retryTask = nil
            self.start(item, resume: false, together: at, retry: true)
        }
    }

    private func begin(url: URL, at start: Double, gen: Int, play: Bool, announce: Bool) {
        pendingStart = start
        let item = AVPlayerItem(url: url)
        // Ask for about 10 minutes loaded ahead, so skipping and a weak signal don't stop it.
        item.preferredForwardBufferDuration = 600
        item.audioTimePitchAlgorithm = .timeDomain
        let p = AVPlayer(playerItem: item)
        p.allowsExternalPlayback = true
        player = p
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let status = observed.status
            Task { @MainActor in self?.itemStatusChanged(status, gen: gen, start: start, play: play, announce: announce) }
        }
        controlObservation = p.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor in self?.controlChanged(status) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.finished() }
        }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lostConnection(gen: gen) }
        }
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in self?.tick(seconds) }
        }
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, gen: Int, start: Double, play: Bool, announce: Bool) {
        guard gen == generation, let p = player else { return }
        if status == .failed {
            if retries < 60 && localFile == nil { lostConnection(gen: gen); return }
            if together {
                if let f = localFile { try? FileManager.default.removeItem(at: f) }    // fetched again
                togetherFailed("This phone couldn't play the audio.")
                return
            }
            stop(saving: false, quiet: true, notify: true)
            say("This phone couldn't play the audio.")
            return
        }
        guard status == .readyToPlay, !didStart else { return }
        p.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, gen == self.generation else { return }
                self.didStart = true
                self.preparing = false
                if self.reconnecting { self.say("Back again.") }
                self.reconnecting = false
                self.retries = 0
                self.togetherFails = 0
                self.position = start + self.offset
                if play { self.player?.play() }
                self.updateNowPlaying()
                if announce {
                    let from = start > 0 ? " from \(Speak.position(start))" : ""
                    self.say("Playing \(self.title) on this phone\(from)" + (self.onlySound ? "." : self.hasAD ? ", with audio description." : ", without description."))
                }
            }
        }
    }

    private func controlChanged(_ status: AVPlayer.TimeControlStatus) {
        if status == .waitingToPlayAtSpecifiedRate {
            if waitSince == nil { waitSince = Date(); trace?("audio: stopped to load at \(Int(currentTime())) s" + (localFile != nil ? " (from the phone)" : " (from the PC)")) }
        } else if let w = waitSince {
            waitSince = nil
            trace?(String(format: "audio: loaded again after %.1f s", Date().timeIntervalSince(w)))
        }
        // stopped to load for 8 seconds, away from home, on Auto: one step lower from here, for the rest of this show
        stallTask?.cancel()
        if status == .waitingToPlayAtSpecifiedRate, away, !together, localFile == nil, let item = startedItem {
            let gen = generation
            stallTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self = self, !Task.isCancelled, gen == self.generation, self.active,
                      self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                      let next = AudioQuality.stepDown("ad:" + item.id) else { return }
                self.say("The connection is slow - playing the audio at \(next) kbps.")
                self.start(item, resume: true)              // (from here: her place is kept as it stops)
            }
        }
        let was = paused
        paused = status == .paused
        if status == .playing { lastPlaying = Date() }
        // paused (by anything: a button, a call, the headphones): her place is kept straight away
        // (not at the very end - that's kept as finished)
        if paused && !was && didStart && player != nil && Date().timeIntervalSince(lastSave) > 1
            && !(duration > 0 && currentTime() > duration - 3) {
            save(finished: false)
        }
        if !paused && was && didStart && !together, let id = itemID {
            still.newer(api(), book: false, item: id, from: currentTime(),
                        here: { [weak self] in
                            guard let s = self, s.itemID == id, s.didStart, !s.together, s.player?.timeControlStatus != .paused else { return nil }
                            return s.currentTime() },
                        go: { [weak self] t in
                            self?.seek(to: t, quiet: true)
                            self?.say("Carrying on from \(Speak.position(t)), where it was left on another device.") })
        }
        // playing again: the place goes to the PC straight away (so Emby shows it playing, not still paused)
        if !paused && was && didStart && player != nil && Date().timeIntervalSince(lastSave) > 2 {
            save(finished: false)
        }
        updateNowPlaying()
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, didStart else { return }
        position = seconds + offset
        if player?.timeControlStatus == .playing {
            lastPlaying = Date()
            if Date().timeIntervalSince(lastSave) > 30 { save(finished: false) }
        }
    }

    // MARK: staying up when the connection drops

    /// Builds the player again at the same place, from the phone's own copy if there is one, else from the PC.
    private func reload(play: Bool, at given: Double? = nil) {
        guard active, let api = api() else { return }
        let at = given ?? (didStart ? currentTime() : pendingStart + offset)
        let url: URL?
        if let f = localFile { url = f } else if let path = mediaPath { url = api.media(path) } else { url = nil }
        guard let url = url else { return }
        generation += 1
        let gen = generation
        tearDown()
        position = at
        begin(url: url, at: max(0, at - offset), gen: gen, play: play, announce: false)
    }

    private func lostConnection(gen: Int) {
        guard gen == generation, active, retryTask == nil else { return }
        let wasPlaying = !paused || (player?.rate ?? 0) != 0
        retries += 1
        if !reconnecting && !together { say("The connection dropped - carrying on as soon as it's back.") }
        reconnecting = true
        let wait = UInt64(min(10, retries)) * 1_000_000_000
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard let self = self else { return }
            self.retryTask = nil
            guard self.active, self.reconnecting else { return }
            self.reload(play: wasPlaying && !self.together)
        }
    }

    /// The phone found a network again: don't wait for the next try.
    func networkBack() {
        guard active, reconnecting else { return }
        retryTask?.cancel()
        retryTask = nil
        reload(play: !together)
    }

    /// The PC's address changed (home Wi-Fi / away): carry on from the same place at the new address.
    func rebase() {
        guard active, !preparing, didStart, localFile == nil else { return }
        reload(play: (player?.rate ?? 0) != 0)
    }

    /// iPhone's sound system restarted (it happens, rarely): the player is made again at the same place.
    func mediaReset() {
        guard active else { return }
        configureAudioSession()
        guard player != nil else { return }                 // still getting ready: it starts with the new one
        let play = !paused && !together
        reload(play: play, at: didStart ? position : pendingStart + offset)
    }

    /// Downloads the whole track in the background, then plays from the phone's copy.
    private func fetchWhole(gen: Int) {
        wholeTask?.cancel()
        guard let firstID = jobID, let item = itemID else { return }
        let soundtrack = anyAudio
        wholeTask = Task { [weak self] in
            var id = firstID
            var tries = 0
            var askedAgain = false
            while tries < 900 {
                tries += 1
                guard let self = self, self.active, self.jobID == id, let api = self.api() else { return }
                do {
                    let job = try await api.get("api/play/listen/job/\(id)", as: ListenJob.self)
                    if job.state == "failed" { return }
                    if let full = job.fullURL, let url = api.media(full),
                       let file = await Downloads.get(url, name: "\(id)." + (["mp3", "flac", "wav"].contains(url.pathExtension) ? url.pathExtension : "m4a")) {
                        guard self.active, self.jobID == id else { return }
                        self.useLocal(file)
                        return
                    }
                } catch is CancellationError {
                    return
                } catch APIError.server(let message) {
                    // the PC doesn't know this one any more (it was restarted): asked for once more, else left
                    guard !askedAgain, message.contains("isn't being prepared") else { return }
                    askedAgain = true
                    var form = ["item": item, "fmt": "hls", "any": soundtrack, "whole": "1"]
                    if let a = TrackPick.get(item).a { form["aidx"] = String(a) }
                    guard let job = try? await api.post("api/play/listen/prepare", form,
                                                        as: ListenJob.self),
                          self.active, self.jobID == id else { return }
                    id = job.id
                    self.jobID = id
                    continue
                } catch APIError.signIn(_) {
                    return
                } catch {
                    // no connection: tried again in a while
                }
                try? await Task.sleep(nanoseconds: tries < 30 ? 4_000_000_000 : 15_000_000_000)
                if Task.isCancelled { return }
            }
        }
    }

    private func useLocal(_ file: URL) {
        guard localFile == nil else { return }
        localFile = file
        if !didStart || preparing { return }                       // it starts from the copy when it's ready
        reload(play: (player?.rate ?? 0) != 0)
    }

    // MARK: buttons

    func togglePause(quiet: Bool = false) {
        guard let p = player, didStart else { return }
        if p.timeControlStatus == .paused {
            p.play()
            if !quiet { say("Playing.") }
        } else {
            pause(quiet: quiet)
        }
    }

    func pause(quiet: Bool = false) {
        guard let p = player, didStart else { return }
        p.pause()
        save(finished: false)
        if !quiet { say("Paused.") }
    }

    func play() {
        guard let p = player, didStart else { return }
        if reconnecting { networkBack(); return }
        configureAudioSession()
        p.play()
    }

    /// Playing together: plays at this speed (a little faster or slower evens out small differences).
    func play(rate: Double) {
        guard let p = player, didStart else { return }
        p.rate = Float(rate)
    }

    var rate: Double { Double(player?.rate ?? 0) }

    func skip(_ by: Double, quiet: Bool = false) {
        guard didStart else { return }
        var t = currentTime() + by
        if duration > 0 { t = min(t, max(0, duration - 5)) }
        t = max(0, t)
        seek(to: t, quiet: true)
        if !quiet { say("\(by < 0 ? "Back" : "Forward") \(Int(abs(by))) seconds. Now at \(Speak.position(t)).") }
    }

    func seek(to t: Double, quiet: Bool = false) {
        guard let p = player, didStart else { return }
        // playing together, made on the go from `offset`: before it, or past what's made so far (not the end) - made
        // from there instead (the others wait a moment for this phone, as for any loading)
        if together, localFile == nil, let item = togetherItem {
            let rel = t - offset
            let made = p.currentItem?.seekableTimeRanges.last.map { CMTimeRangeGetEnd($0.timeRangeValue).seconds } ?? .infinity
            if rel < -1 || (made.isFinite && rel > made - 2 && offset + made < duration - 3) {
                start(item, resume: false, together: max(0, t))
                return
            }
        }
        position = t
        p.seek(to: CMTime(seconds: max(0, t - offset), preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
        if !quiet { say("Now at \(Speak.position(t)).") }
    }

    func next() {
        guard let api = api(), let id = itemID else { return }
        save(finished: false)
        let gen = generation
        Task {
            do {
                let r = try await api.get("api/play/listen/next", ["item": id], as: NextResponse.self)
                guard gen == self.generation else { return }
                if let n = r.item { self.start(n, resume: true) } else { self.say("There is no next episode with audio description.") }
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }

    /// saving: keep her place in Emby. quiet: don't say "Stopped". notify: tell the app it's over (closes the controls).
    func stop(saving: Bool = true, quiet: Bool = false, notify: Bool = true) {
        let wasActive = active
        if saving && didStart { save(finished: false) }
        generation += 1
        startTask?.cancel()
        startTask = nil
        wholeTask?.cancel()
        wholeTask = nil
        retryTask?.cancel()
        retryTask = nil
        tearDown()
        itemID = nil
        jobID = nil
        mediaPath = nil
        localFile = nil
        active = false
        preparing = false
        paused = false
        reconnecting = false
        retries = 0
        together = false
        togetherItem = nil
        roomSpeed = nil
        if wasActive { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        if wasActive && !quiet { say("Stopped.") }
        if wasActive && notify { onEnded() }
    }

    /// The app is going to the background: keep her place, just in case.
    func saveNow() {
        if didStart { save(finished: false) }
    }

    // MARK: the end of an episode or movie

    private func finished() {
        guard let id = itemID else { return }
        save(finished: true)
        if together, let ended = togetherEnded { ended(); return }
        let done = title
        let lookForNext = hasNext
        let gen = generation
        tearDown()
        guard lookForNext, let api = api() else {
            stop(saving: false, quiet: true, notify: true)
            say("Finished \(done).")
            return
        }
        preparing = true
        progress = 0
        title = "the next episode"
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "Next episode",
                                                           MPMediaItemPropertyArtist: "Getting it ready",
                                                           MPNowPlayingInfoPropertyPlaybackRate: 0.0]
        Task {
            let r = try? await api.get("api/play/listen/next", ["item": id], as: NextResponse.self)
            guard gen == self.generation else { return }
            if let n = r?.item {
                self.start(n, resume: true)
            } else {
                self.stop(saving: false, quiet: true, notify: true)
                self.say("Finished \(done).")
            }
        }
    }

    // MARK: plumbing

    private func save(finished: Bool) {
        guard let api = api(), let id = itemID else { return }
        let t = currentTime()
        lastSave = Date()
        var form = ["item": id, "pos": String(format: "%.1f", t)]
        if finished { form["finished"] = "1" }
        else if let a = still.ago(id, t, paused: !together && player?.timeControlStatus == .paused) { form["ago"] = a }
        Offline.shared.notePos(id, finished ? 0 : t)
        Places.send(api, "api/play/listen/save", form)
        if finished { LastPlay.clear(id) } else {
            LastPlay.note(LastPlay(kind: "audio", item: id, title: title, type: hasNext ? "Episode" : "Movie", hasAD: hasAD,
                                   pos: t, duration: duration))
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
        didStart = false
    }

    private func configureAudioSession() {
        if let problem = Sound.activate() { say(problem) }
    }

    private func updateNowPlaying() {
        guard let p = player, didStart else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: title,
                                   MPMediaItemPropertyArtist: hasAD ? "Audio description" : "Soundtrack"]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime()
        info[MPNowPlayingInfoPropertyPlaybackRate] = Double(p.rate)
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = together ? (roomSpeed ?? 1) : 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // next and previous (headphones, the car) are 30 seconds forward and back
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = true
        MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled = true
    }
}

/// The whole audio tracks kept on the phone (the last four).
enum Downloads {
    private static var folder: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let f = base.appendingPathComponent("listen", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 3600
        API.noCookies(c)
        return URLSession(configuration: c)
    }()

    /// Downloads url as name (or finds it already there). Nil if it didn't finish (tried again later).
    static func get(_ url: URL, name: String) async -> URL? {
        let dest = folder.appendingPathComponent(name)
        if let size = (try? FileManager.default.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber, size.intValue > 1000 {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
            return dest
        }
        var request = URLRequest(url: url)
        if !API.token.isEmpty { request.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
        guard let result = try? await session.download(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.moveItem(at: result.0, to: dest)) != nil else { return nil }
        prune()
        return dest
    }

    /// Downloads url to dest (or finds it already there). Nil if it didn't finish.
    static func fetch(_ url: URL, to dest: URL) async -> URL? {
        if let size = (try? FileManager.default.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber, size.intValue > 1000 {
            return dest
        }
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        var request = URLRequest(url: url)
        if !API.token.isEmpty { request.setValue(API.token, forHTTPHeaderField: "X-ADP-Token") }
        guard let result = try? await session.download(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.moveItem(at: result.0, to: dest)) != nil else { return nil }
        return dest
    }

    private static func prune() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = files.filter { $0.pathExtension == "m4a" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for f in sorted.dropFirst(4) { try? fm.removeItem(at: f) }
    }
}

/// A book's pieces kept on the phone while it plays (the piece it's on and the next few); only the book playing keeps them.
enum BookParts {
    static var folder: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("bookparts", isDirectory: true)
    }

    static func dir(_ bookID: String) -> URL {
        folder.appendingPathComponent(bookID.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
    }

    /// Named after its address, which says which file of the book it's from and at what quality: an upgraded book, or
    /// another quality, never plays an old piece (it was "6.m4a" whatever it held).
    static func file(_ bookID: String, _ i: Int, _ url: String) -> URL {
        let ext = String((url.split(separator: "?").first ?? "").split(separator: ".").last ?? "mp3").prefix(4)
        let h = Insecure.SHA1.hash(data: Data(url.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return dir(bookID).appendingPathComponent("\(i)-\(h).\(ext)")
    }

    static func have(_ bookID: String, _ i: Int, _ url: String) -> URL? {
        let f = file(bookID, i, url)
        let size = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber
        return (size?.intValue ?? 0) > 1000 ? f : nil
    }

    /// Only the book playing keeps its pieces - and only the ones it has now (not an older file's or quality's).
    static func keepOnly(_ bookID: String, urls: [String] = []) {
        let keep = dir(bookID).lastPathComponent
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent != keep {
            try? FileManager.default.removeItem(at: f)
        }
        guard !urls.isEmpty else { return }
        let names = Set(urls.enumerated().map { file(bookID, $0.offset, $0.element).lastPathComponent })
        for f in (try? FileManager.default.contentsOfDirectory(at: dir(bookID), includingPropertiesForKeys: nil)) ?? [] {
            let n = f.lastPathComponent
            if !names.contains(n) && !names.contains(where: { n.hasPrefix($0) }) { try? FileManager.default.removeItem(at: f) }
        }
    }
}

/// Her place, with when it was saved. One that couldn't reach the PC (no connection) is kept on the phone and sent
/// as soon as the PC answers again; the PC keeps a newer place from another device rather than take an older one.
@MainActor
enum Places {
    private static let key = "pendingPlaces"

    static func send(_ api: API, _ path: String, _ form0: [String: String], listened: [String: Any]? = nil) {
        var form = form0
        // (left paused where it is: the place is from when it stopped there - another device may have gone on since)
        form["at"] = String(format: "%.1f", Date().timeIntervalSince1970 - (Double(form["ago"] ?? "") ?? 0))
        let item = form["item"] ?? ""
        // kept on the phone straight away (the app may be closed before the PC answers); let go once the PC has it
        var p = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
        var kept = form
        kept["_path"] = path
        p[item] = kept
        UserDefaults.standard.set(p, forKey: key)
        Task {
            // (a book's listening since the last save: kept for later if the PC can't be reached - for Audiobookshelf's stats)
            guard (try? await api.post(path, form, as: MessageResponse.self)) != nil else {
                if let l = listened { OfflineListens.note(l) }
                return
            }
            var now = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
            if now[item]?["at"] == form["at"] { now[item] = nil }
            UserDefaults.standard.set(now, forKey: key)
            await OfflineListens.flush(api)
        }
    }

    /// Her place kept on the phone that the PC hasn't had yet (0 when it was finished).
    static func pendingPos(_ item: String) -> Double? {
        guard let f = (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]])?[item] else { return nil }
        if f["finished"] == "1" { return 0 }
        return f["pos"].flatMap { Double($0) }
    }

    /// A place for this item is still waiting to reach the PC (so the phone's own place is the newest).
    static func pending(_ item: String) -> Bool {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]])?[item] != nil
    }

    /// Sends the places kept while the PC couldn't be reached.
    static func flush(_ api: API) async {
        let p = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
        for (item, f0) in p {
            var f = f0
            let path = f.removeValue(forKey: "_path") ?? "api/play/listen/save"
            guard (try? await api.post(path, f, as: MessageResponse.self)) != nil else { return }
            var now = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
            if now[item]?["at"] == f["at"] { now[item] = nil }
            UserDefaults.standard.set(now, forKey: key)
        }
        await OfflineListens.flush(api)
    }
}

/// Something left paused here, and perhaps gone on with on another device (the TV, last night): the place saved here is
/// as old as the pause, and Play goes on from the newer place.
@MainActor
final class StandStill {
    private struct Now: Decodable { let pos: Double?; let ago: Double?; let finished: Bool?; let error: String? }
    private var id = "", place = 0.0, since = Date()

    /// Paused at this place: for how long already, for the save ("ago", when that's more than a minute).
    func ago(_ item: String, _ pos: Double, paused: Bool) -> String? {
        guard paused else { return nil }
        if item != id || abs(pos - place) > 3 { id = item; place = pos; since = Date(); return nil }
        let s = Date().timeIntervalSince(since)
        return s > 60 ? String(format: "%.0f", s) : nil
    }

    /// Playing again from here, after a while: a newer place from another device, if there is one. `here`: the place now,
    /// nil when it's something else by then.
    func newer(_ api: API?, book: Bool, item: String, from: Double, here: @escaping @MainActor () -> Double?, go: @escaping @MainActor (Double) -> Void) {
        let gone = Date().timeIntervalSince(since)
        let stood = item == id && abs(from - place) <= 5
        id = ""
        guard stood, gone >= 60, let api = api, !item.isEmpty else { return }
        Task { @MainActor in
            guard let d = try? await api.get("api/play/place", ["kind": book ? "book" : "video", "id": item], as: Now.self), d.error == nil,
                  let pos = d.pos, let ago = d.ago, d.finished != true, let now = here() else { return }
            guard pos > 30, ago < gone - 5, abs(pos - from) >= 30, abs(now - from) <= 20 else { return }
            go(max(0, pos - 2))
        }
    }
}

/// Listening to a book while the PC couldn't be reached: noted here, and sent once it can be - the PC gives it to
/// Audiobookshelf as an offline listening session on the day it was (its Listening Sessions and stats).
enum OfflineListens {
    private static let key = "offlineListens"

    /// Seconds really listened between two saves (as the PC works it out): the time between them while the place moved
    /// on (any speed from 0.7 times counts in full); a pause, a jump or a long gap isn't listening.
    static func between(_ wall: Double, _ moved: Double) -> Double {
        if wall <= 0 || wall > 120 || moved <= 0.3 || moved > wall * 3.5 + 2 { return 0 }
        return min(wall, moved / 0.7)
    }

    private static func all() -> [[String: Any]] { UserDefaults.standard.array(forKey: key) as? [[String: Any]] ?? [] }

    // The first ones being sent to the PC right now: not added to (the minutes added were lost when they were taken
    // off as sent), and not taken off the front for room. One sending at a time.
    private static let lock = NSLock()
    private static var sending = 0
    private static var flushing = false

    /// One piece: joined to the one before when it carries straight on (same book, same day, within 10 minutes).
    static func note(_ c: [String: Any]) {
        lock.lock(); defer { lock.unlock() }
        var a = all()
        let d = { (x: [String: Any], k: String) -> Double in (x[k] as? Double) ?? 0 }
        let day = { (t: Double) -> String in let f = DateFormatter(); f.dateFormat = "yyyyMMdd"; return f.string(from: Date(timeIntervalSince1970: t)) }
        if a.count > sending, var last = a.last, (last["item"] as? String) == (c["item"] as? String), d(c, "start") - d(last, "end") < 600,
           day(d(last, "start")) == day(d(c, "end")), abs(d(c, "from") - d(last, "to")) < 120 {
            last["end"] = d(c, "end"); last["to"] = d(c, "to"); last["listened"] = d(last, "listened") + d(c, "listened")
            a[a.count - 1] = last
        } else {
            a.append(c)
            if a.count > 500 && sending == 0 { a.removeFirst(a.count - 500) }
        }
        UserDefaults.standard.set(a, forKey: key)
    }

    /// Sends what was noted (each kept until the PC has answered for it).
    static func flush(_ api: API) async {
        let a: [[String: Any]]? = lock.withLock {
            if flushing { return nil }                     // (already sending: those go with it, the rest next time)
            let a = all()
            if a.isEmpty { return nil }
            flushing = true; sending = a.count
            return a
        }
        guard let a else { return }
        var sent = 0
        for c in a {
            var form: [String: String] = [:]
            for k in ["start", "end", "listened", "from", "to"] { form[k] = String(format: "%.1f", (c[k] as? Double) ?? 0) }
            form["item"] = c["item"] as? String ?? ""
            do { _ = try await api.post("api/play/books/listened", form, as: MessageResponse.self) }
            catch let e as APIError {
                // a "no" from the PC itself ({"error": ...}): dropped. Anything else - can't reach it, or an error page
                // in its place (the PC off behind Caddy answers 502) - next time: it was dropped too.
                guard case .server(let m) = e, !API.notThePC(m) else { break }
            }
            catch { break }
            sent += 1
        }
        lock.withLock {
            if sent > 0 { UserDefaults.standard.set(Array(all().dropFirst(sent)), forKey: key) }
            sending = 0; flushing = false
        }
    }
}
