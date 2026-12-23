import Foundation
import AVFoundation
import UserNotifications

/// Playing together: one person starts a show, movie or audiobook with "Play together" on, and the other
/// gets a Join button. Every second this phone tells the PC where it is; the PC keeps the one clock both
/// phones follow (play, pause, skipping, chapters, the next episode). This phone plays just the audio:
/// the audio description, or the soundtrack when there is none.
@MainActor
final class Together: ObservableObject {
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "together") {
        didSet { UserDefaults.standard.set(enabled, forKey: "together") }
    }
    @Published private(set) var room: Room?
    @Published private(set) var invites: [Invite] = []
    /// The people she can invite (the picker is open while this isn't nil).
    @Published var inviting: [Person]?
    private var declined: [String: Date] = [:]
    var inBackground = false

    weak var model: AppModel?

    @Published private(set) var roomID = ""
    private var kind = ""
    private var iseq = 0
    private var iseqLoaded = 0
    private var msgSeq = 0
    private var rtt = 0.15
    private var beatTask: Task<Void, Never>?
    private var seenInvites = Set<String>()
    private var bufSince: Date?
    private var stuck = false
    private var seekAt: Date?
    private var seekCost = 0.5
    private var skips = 0
    private var stalls = 0
    private var expectPlay = Date.distantPast
    private var expectPause = Date.distantPast
    private var jseq = 0                    // the last skip (back, forward, a chapter) this phone went to
    private var waitingAhead = false        // ahead of the others: waiting here for them
    private var readyIseq = -1              // the item the PC has heard this phone is ready with (it then says where to go)
    private var held = false                // paused here (headphones out, a call, Pause): not started again until the room has paused
    private var heldAsk = Date.distantPast
    private var rejoining = false
    // the room's clock: how far this phone's clock is from the PC's, from the quickest of the last 30 beats
    private var samples: [(r: Double, o: Double)] = []
    private var clockOff = 0.0
    private var hasClock = false
    private var lastAt = 0.0
    private var fixing = false              // evening out a small difference (until within 0.02 s)
    private var goAt = 0.0, goFired = 0.0              // (goFired: the moment it was started for already, a little early)
    private var goTask: Task<Void, Never>?
    private var aheadTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var lastSeek = 0.0
    private var localHold = false           // paused here only (someone else controls it): Play catches up
    private var overAt = 0.0, fixAt = 0.0, fixBlock = 0.0   // away from home: the calmer evening out
    // a nudge that does nothing (Dolby sound on an iPhone plays on at its own speed): close is close enough - left as it
    // is while it stays within 0.3 s
    private var tryAt = 0.0, tryGap = 0.0, speedNoUse = false
    private var playCall = 0.0, playFrom = 0.0              // timing a start
    /// Seconds this phone takes from being told to play to really playing (learnt) - it's told that much early.
    private var playLat: Double = UserDefaults.standard.object(forKey: "tgPlayLat") as? Double ?? 0.1
    /// May this phone play, pause, skip or stop for everyone? (the one who started it, or someone they let)
    var canControl: Bool { room?.canControl ?? true }

    let cid: String = {
        if let c = UserDefaults.standard.string(forKey: "cid"), !c.isEmpty { return c }
        let c = "i" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        UserDefaults.standard.set(c, forKey: "cid")
        return c
    }()

    var active: Bool { !roomID.isEmpty }
    var isBook: Bool { kind == "book" }

    private var api: API? { model?.api }
    private func say(_ t: String) { model?.say(t) }
    private var phone: PhonePlayer? { model?.phone }
    private var book: BookPlayer? { model?.book }

    // MARK: starting and joining

    func startShow(_ item: Item, resume: Bool) {
        guard let api = api else { return }
        if active { leave(quiet: true) }
        stopPlayers()
        say("Starting \(item.label) to play together.")
        let pos = resume ? (item.resumeTicks ?? 0) / 10_000_000 : 0
        Task {
            do {
                let r = try await api.post("api/play/together/start",
                                           ["cid": cid, "kind": "video", "item": item.id, "pos": String(format: "%.1f", pos),
                                            "mode": "audio", "title": item.label, "invite": "", "dev": "iPhone"], as: Room.self)
                self.begin(r)
                self.say("Ready to play \(r.title ?? item.label) together. Choose who to invite. When they join it starts by itself - or press Play to start now.")
                await self.inviteOpen(first: true)
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }

    func startBook(id: String, label: String, resume: Bool, at: Double?) {
        guard let api = api else { return }
        if active { leave(quiet: true) }
        stopPlayers()
        say("Starting \(label) to listen together.")
        Task {
            do {
                let b = try await api.get("api/play/books/book", ["id": id], as: BookDetail.self)
                var pos = at ?? ((resume && !b.finished) ? max(0, b.position - 2) : 0)
                if b.duration > 0 && pos >= b.duration - 2 { pos = 0 }
                let r = try await api.post("api/play/together/start",
                                           ["cid": cid, "kind": "book", "item": id, "pos": String(format: "%.1f", pos),
                                            "mode": "audio", "title": b.title, "invite": "", "dev": "iPhone"], as: Room.self)
                self.begin(r)
                self.say("Ready to listen to \(r.title ?? label) together. Choose who to invite. When they join it starts by itself - or press Play to start now.")
                await self.inviteOpen(first: true)
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }

    /// Playing together from what plays on this phone now: it carries on (no pause, nothing loaded again); whoever joins
    /// loads a little ahead and starts as it gets there.
    func takeAlong(kind k: String, item: String, title: String, pos: Double, playing: Bool) {
        guard let api = api, !active else { return }
        Task {
            do {
                let r = try await api.post("api/play/together/start",
                                           ["cid": cid, "kind": k, "item": item, "pos": String(format: "%.2f", pos), "mode": "audio",
                                            "title": title, "invite": "", "dev": "iPhone", "run": playing ? "1" : "0"], as: Room.self)
                self.kind = k
                self.begin(r, adopt: true)
                self.say("\(playing ? "Playing" : "Paused") together - it carries on here. Choose who to invite.")
                await self.inviteOpen(first: true)
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }

    func join(_ invite: Invite) {
        guard let api = api else { return }
        stopPlayers()
        say("Joining.")
        Task {
            do {
                let r = try await api.post("api/play/together/join", ["cid": cid, "room": invite.id, "mode": "audio", "dev": "iPhone"], as: Room.self)
                self.begin(r)
                let by = r.by ?? invite.by
                self.say("Joined \(by): \(r.title ?? invite.title). " +
                         (r.kind == "book" ? "Getting the book ready." : "Getting the audio ready - it starts in step with \(by)."))
            } catch {
                self.say(error.localizedDescription)
                await self.pollInvites()
            }
        }
    }

    private func stopPlayers() {
        if model?.video.active == true { model?.video.stop() }
        phone?.stop(saving: true, quiet: true, notify: false)
        book?.stop(saving: true, quiet: true, notify: false)
    }

    private func begin(_ r: Room, adopt: Bool = false) {
        trace("playing together: \(r.title ?? "") (\(r.kind ?? ""), \(r.item ?? ""))" + (adopt ? " - carrying on what plays here" : ""))
        book?.trace = { [weak self] m in self?.trace(m) }
        phone?.trace = { [weak self] m in self?.trace(m) }
        roomID = r.id ?? ""
        kind = r.kind ?? ""
        iseq = 0
        iseqLoaded = 0
        localHold = false; overAt = 0; fixAt = 0; fixBlock = 0; playCall = 0; tryAt = 0; tryGap = 0; speedNoUse = false
        msgSeq = r.msgSeq ?? 0
        jseq = r.jseq ?? 0
        waitingAhead = false
        readyIseq = -1
        held = false
        rejoining = false
        skips = 0
        stalls = 0
        samples = []; hasClock = false; fixing = false; stopTimers(); lastSeek = 0
        invites = []
        phone?.togetherEnded = { [weak self] in self?.ended() }
        book?.togetherEnded = { [weak self] in self?.ended() }
        model?.showPlayer = true
        // (what plays here already is it: carried on, not loaded again)
        if adopt { iseq = r.iseq ?? 0; iseqLoaded = iseq; readyIseq = iseq }
        apply(r)
        beatTask?.cancel()
        let id = roomID
        beatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self = self, self.roomID == id else { return }
                await self.beat()
            }
        }
        // four times a second: where the others are now, by the room's clock
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self = self, self.roomID == id else { return }
                if let r = self.room, (r.iseq ?? 0) == self.iseq, self.iseqLoaded == self.iseq, self.mediaReady { self.sync(r) }
            }
        }
    }

    // MARK: the room's clock

    // (counts on while the phone sleeps - systemUptime stops then, and the room's clock was out by the time asleep)
    private var mono: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 }

    /// A wait as nanoseconds: never negative, never more than a minute, and 0 for a time that isn't a number (UInt64 of
    /// one of those stops the app).
    private func nanos(_ s: Double) -> UInt64 { s.isFinite ? UInt64(min(max(s, 0), 60) * 1_000_000_000) : 0 }

    /// Each beat brings the PC's time. Half the trip there and back is how late it is; the beats that came back quickest
    /// are the truest, so the quickest of the last 30 says how far this phone's clock is from the PC's.
    private func clock(_ t0: Double, _ t1: Double, _ srv: Double?) {
        guard let srv = srv, srv > 0 else { return }
        let r = t1 - t0
        guard r >= 0, r < 3 else { return }
        samples.append((r, srv - (t0 + t1) / 2))
        if samples.count > 30 { samples.removeFirst() }
        clockOff = samples.min(by: { $0.r < $1.r })!.o
        hasClock = true
        let rs = samples.map { $0.r }.sorted()
        rtt = rs[rs.count / 2]
    }

    private func clocked(_ r: Room) -> Bool { hasClock && (r.srv ?? 0) > 0 && r.goAt != nil }
    private func going(_ r: Room) -> Bool {
        clocked(r) ? ((r.goAt ?? 0) > 0 && mono + clockOff >= (r.goAt ?? 0) - 0.02) : (r.run ?? false)
    }

    /// Where this phone should be right now - a little ahead by how late its sound reaches her ears (Bluetooth
    /// headphones), so everyone hears it together.
    private func target(_ r: Room) -> Double {
        let base = (r.rate ?? 1) > 0 ? (r.rate ?? 1) : 1
        let od = outputDelay * base
        if clocked(r) {
            let g = r.goAt ?? 0
            return (g > 0 ? (r.pos0 ?? 0) + max(0, mono + clockOff - g) * base : (r.pos0 ?? 0)) + od
        }
        return (r.pos ?? 0) + ((r.run ?? false) ? (rtt / 2 + (mono - lastAt)) * base : 0) + od
    }

    private func stopTimers() {
        goTask?.cancel(); goTask = nil
        aheadTask?.cancel(); aheadTask = nil
        goAt = 0; goFired = 0
    }

    private func syncSeek(_ t: Double, _ why: String = "") {
        if mono - lastSeek < 1.2 { return }
        lastSeek = mono
        trace("goes to \(hms(t))" + (why.isEmpty ? "" : " - " + why))
        seek(t)
    }

    // MARK: every second

    // MARK: the record of playing together, for the PC's log (where a phone gets stuck)
    private var traceLines: [String] = []
    private var traceSending = false
    private var lastTraced = ""
    func trace(_ msg: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
        traceLines.append(f.string(from: Date()) + " " + msg)
        if traceLines.count > 300 { traceLines.removeFirst(traceLines.count - 300) }
        guard !traceSending else { return }
        traceSending = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self = self else { return }
            while !self.traceLines.isEmpty, let api = self.api {
                let batch = Array(self.traceLines.prefix(40))
                let v = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
                #if os(tvOS)
                let app = "Apple TV app \(v)"
                #else
                let app = "iPhone app \(v)"
                #endif
                if (try? await api.post("api/play/clientlog", ["app": app, "msg": batch.joined(separator: "\n")], as: OKResponse.self)) == nil {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    continue
                }
                self.traceLines.removeFirst(min(batch.count, self.traceLines.count))
            }
            self.traceSending = false
        }
    }

    private func beat() async {
        guard let api = api, active else { return }
        keepAwake()
        let ready = mediaReady
        // (each change of what it tells the others, for the record)
        let said = "ready \(ready), loading \(loading), stuck \(isStuck), held \(held || localHold)" + (kind == "book" ? ", book \(book?.bookID == room?.item ? "the room's" : "another: \(book?.bookID ?? "none") vs \(room?.item ?? "")"), active \(book?.active ?? false), playing \(mediaRate != 0)" : ", playing \(mediaRate != 0)")
        if said != lastTraced { lastTraced = said; trace("tells the others: " + said) }
        let id = roomID
        let t0 = mono
        var form = ["cid": cid, "room": roomID, "pos": String(format: "%.2f", ready ? mediaTime : 0),
                    "ready": ready ? "1" : "0", "buf": isStuck ? "1" : "0", "iseq": String(iseqLoaded),
                    "sk": String(skips), "stl": String(stalls),
                    // which skip this phone has got to, and whether it is still loading there (the others wait for it)
                    "jseq": String(jseq), "ld": (!ready || loading) ? "1" : "0",
                    // paused here only (someone else controls it): the others are told, and don't wait for it
                    "hold": localHold ? "1" : "0"]
        // how long a beat takes there and back, in seconds (the PC allows for it when it works out who is behind) -
        // only once it's been measured
        if !samples.isEmpty { form["rtt"] = String(format: "%.3f", rtt) }
        // how far ahead (+) or behind (-) of the others this phone is, by the room's clock
        if ready, let r = room, (r.iseq ?? 0) == iseqLoaded, clocked(r), going(r), mediaRate != 0 {
            form["off"] = String(format: "%.3f", mediaTime - target(r))
        }
        guard let r = try? await api.post("api/play/together/beat", form, as: Room.self), roomID == id else { return }
        clock(t0, mono, r.srv)
        apply(r, readyBeat: ready)
    }

    /// Paused or waiting with the screen locked: a silent sound keeps the app going (so it keeps beating).
    private func keepAwake() {
        if active && mediaRate == 0 { KeepAlive.shared.start() } else { KeepAlive.shared.stop() }
    }

    private func apply(_ r: Room, readyBeat: Bool = false) {
        guard active else { return }
        if r.gone == true {
            let msg = r.msg ?? "Playing together has ended."
            if r.left == true { end(nil) } else if r.over == true { end(msg) } else { rejoin(msg) }
            return
        }
        guard r.id != nil else { return }
        // the first answer to "ready": a phone that joined late (or is back) is told there to go to where the others are
        if readyBeat && (r.iseq ?? 0) == iseqLoaded { readyIseq = iseqLoaded }
        if room != r { room = r }          // (the screens are only redrawn when something changed)
        lastAt = mono
        kind = r.kind ?? kind
        if let ms = r.msgSeq, ms != msgSeq {
            msgSeq = ms
            if let m = r.msg, !m.isEmpty, r.msgBy != cid { say(m) }
        }
        let n = r.iseq ?? 0
        if n != iseq {
            iseq = n
            load(r)
        } else if iseqLoaded == n && mediaReady {
            sync(r)
        }
    }

    private func load(_ r: Room) {
        let seq = r.iseq ?? 0
        let pos = r.pos ?? 0
        if kind == "book" {
            book?.start(id: r.item ?? "", label: r.title ?? "", resume: false, at: pos, noplay: true)
        } else {
            let item = Item(id: r.item ?? "", type: (r.hasNext ?? false) ? "Episode" : "Movie", label: r.title ?? "",
                            length: nil, played: nil, resume: nil, resumeTicks: nil, hasAD: nil)
            phone?.start(item, resume: false, together: pos)
        }
        if kind == "book" { book?.roomSpeed = r.rate ?? 1 } else { phone?.roomSpeed = r.rate ?? 1 }
        iseqLoaded = seq
    }

    // MARK: this phone's player

    var mediaReady: Bool {
        if kind == "book" { return (book?.ready ?? false) && book?.bookID == room?.item }
        return (phone?.ready ?? false) && phone?.currentItemID == room?.item
    }

    /// Loading right now (even for a moment).
    private var loading: Bool { kind == "book" ? (book?.buffering ?? false) : (phone?.buffering ?? false) }

    private var mediaTime: Double { kind == "book" ? (book?.currentTime() ?? 0) : (phone?.currentTime() ?? 0) }
    private var mediaRate: Double { kind == "book" ? (book?.rate ?? 0) : (phone?.rate ?? 0) }

    /// Still loading for more than a second (a quick hiccup isn't reported); learns how long a skip takes here.
    private var isStuck: Bool {
        let b = mediaReady && (kind == "book" ? (book?.buffering ?? false) : (phone?.buffering ?? false))
        if let s = seekAt, mediaReady, !b {
            seekCost = min(6, max(0.2, seekCost * 0.6 + Date().timeIntervalSince(s) * 0.4))
            seekAt = nil
        }
        guard b else { bufSince = nil; stuck = false; return false }
        if bufSince == nil { bufSince = Date() }
        let long = Date().timeIntervalSince(bufSince ?? Date()) > 1
        if long && !stuck { stuck = true; stalls += 1 }
        return long
    }

    private func seek(_ t: Double) {
        seekAt = Date()
        skips += 1
        if kind == "book" { book?.seek(to: max(0, t)) } else { phone?.seek(to: max(0, t), quiet: true) }
    }

    private func play(rate: Double) {
        if mediaRate == 0 { playCall = mono; playFrom = mediaTime }
        expectPlay = Date()
        if kind == "book" { book?.play(rate: rate) } else { phone?.play(rate: rate) }
        keepAwake()
    }

    private func pause() {
        expectPause = Date()
        if kind == "book" { book?.pause(quiet: true) } else { phone?.pause(quiet: true) }
        keepAwake()
    }

    /// Nobody is skipped ahead to catch up (they may be in different places - nothing should be missed): a phone that
    /// is behind just carries on (the PC moves everyone back to it), and a phone that is ahead waits until the others
    /// reach it. Only a real skip (back, forward, a chapter, the next episode) moves everyone, and the PC then waits
    /// until every phone has got there and loaded.
    private func sync(_ r: Room) {
        let base = (r.rate ?? 1) > 0 ? (r.rate ?? 1) : 1
        if kind == "book" { book?.roomSpeed = base } else { phone?.roomSpeed = base }
        timeStart()
        // paused here only (someone else controls it): stays paused until she presses Play, then catches up
        if localHold { if mediaRate != 0 { pause() }; return }
        // paused here (headphones out, a call, Pause): not started again on the loudspeaker until the room has paused
        // too (asked again every 5 seconds if the pause didn't get through) or she presses Play
        if held {
            if !(r.want ?? false) { held = false }
            else if Date().timeIntervalSince(heldAsk) > 5 { heldAsk = Date(); control("pause", quiet: true) }
        }
        // ready, but the PC hasn't answered that yet: it may say to go to where the others are first - nothing is
        // played from here until then (she hasn't heard any of it yet, so nothing is missed)
        if readyIseq != iseqLoaded {
            if mediaRate != 0 { pause() }
            return
        }
        let go = going(r) && !held
        let tg = target(r)
        let diff = mediaTime - tg
        let js = r.jseq ?? 0
        if js != jseq {
            jseq = js
            waitingAhead = false; fixing = false; stopTimers(); lastSeek = 0
            if go && diff < -0.3 {
                // joining while the others are playing (or back after losing signal): it goes a little ahead of them -
                // by how long loading takes it there - and waits for them at that spot, so it starts with them in one go
                let lead = min(8, max(1 + 6 * rtt, seekCost * 1.3 + 0.3 + rtt))
                syncSeek(tg + lead * base, String(format: "joining: %.1f s behind the room - goes %.1f s ahead of it to load, and waits there", -diff, lead)); waitingAhead = true
                if mediaRate != 0 { pause() }
                return
            }
            // someone pressed back, forward, a chapter or the next episode: every phone goes there (the room waits
            // while every phone gets there, then all start at the same moment)
            if abs(diff) > 0.5 { syncSeek(tg, String(format: "a skip for everyone: %.1f s from the room's place", diff)) }
            if go { play(rate: base) } else if mediaRate != 0 { pause() }
            return
        }
        if !go {
            waitingAhead = false; fixing = false
            aheadTask?.cancel(); aheadTask = nil
            let g = r.goAt ?? 0
            // (started for this moment already - early, by as long as the sound takes to come: it runs on. It was paused
            //  again here, a moment before everyone started, and then started late)
            if clocked(r) && g > 0 && goFired == g && !held && mediaRate != 0 { return }
            if mediaRate != 0 { pause() }
            if clocked(r) && g > 0 && !held {
                // ready at the place, and started at the moment everyone starts (the room set it a little ahead)
                if abs(diff) > 0.15 { syncSeek(tg, String(format: "ready to start: %.2f s from the room's place", diff)) }
                if goAt != g {
                    goTask?.cancel(); goAt = g
                    let wait = g - (mono + clockOff) - playLat      // (told early by how long this phone takes to get going)
                    goTask = Task { [weak self] in
                        if wait > 0 { try? await Task.sleep(nanoseconds: self?.nanos(wait) ?? 0) }
                        guard let self = self, !Task.isCancelled else { return }
                        self.goTask = nil
                        if self.room?.goAt == g && self.mediaReady && !self.held && !self.localHold { self.goFired = g; self.play(rate: base) }
                    }
                }
            } else {
                goTask?.cancel(); goTask = nil; goAt = 0
                if diff > 0.25 { syncSeek(tg, String(format: "paused: %.2f s ahead of the room - back to it", diff)) }               // paused: back to where everyone is (never forward)
            }
            return
        }
        if goTask != nil { return }                         // about to start at the moment everyone starts
        // more than a second ahead: wait here, and go again right when the others get here
        if diff > 1.0 || (waitingAhead && diff > 0.05) {
            if !waitingAhead { waitingAhead = true; skips += 1; trace(String(format: "%.2f s ahead of the others - waits for them", diff)) }
            if mediaRate != 0 { pause() }
            if aheadTask == nil {
                let wait = diff / base - playLat
                aheadTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: self?.nanos(wait) ?? 0)
                    guard let self = self, !Task.isCancelled else { return }
                    self.aheadTask = nil
                    // (not if paused here meanwhile - Pause, headphones out - or the sound isn't ready)
                    if !self.held && !self.localHold && self.mediaReady,
                       let rr = self.room, self.going(rr), self.mediaTime - self.target(rr) <= 0.1 + self.playLat {
                        self.waitingAhead = false
                        self.play(rate: base)
                    }
                }
            }
            return
        }
        waitingAhead = false
        // under 0.05 s apart: left alone; more: a touch faster or slower (1% to 3%, the voices sound the same) until
        // within 0.02 s - behind too (in the same room, on speakers, 0.1 s apart is heard as an echo)
        let ad = abs(diff)
        let now = mono
        if api?.onHome ?? true {
            if speedNoUse && ad > 0.3 { speedNoUse = false; trace(String(format: "%.2f s from the room - tries a touch faster or slower again", ad)) }
            if !speedNoUse {
                if ad > 0.05 { if !fixing { fixing = true; tryAt = now; tryGap = ad } } else if ad < 0.02 { fixing = false }
                // (20 seconds of it and the gap no smaller: the speed isn't taking - close enough, left as it is)
                if fixing && now - tryAt > 20 {
                    if ad > tryGap - 0.03 && ad <= 0.3 {
                        fixing = false; speedNoUse = true
                        trace(String(format: "a touch faster or slower makes no difference here - %.2f s from the room is close enough, left as it is", ad))
                    } else { tryAt = now; tryGap = ad }
                }
            }
        }
        // away from home: calmer - nothing done under half a second (for half a second in a row), stopped at 0.15 s,
        // and a nudge that hasn't closed the gap in a minute given up for half a minute
        else if fixing { if ad <= 0.15 || now - fixAt > 60 { if ad > 0.15 { fixBlock = now + 30 }; fixing = false } }
        else {
            if ad > 0.5 { if overAt == 0 { overAt = now } } else { overAt = 0 }
            if overAt > 0 && now - overAt >= 0.5 && now >= fixBlock { fixing = true; fixAt = now; overAt = 0 }
        }
        var want = base
        if fixing {
            var c = min(0.03, max(-0.03, diff * 0.2))
            if abs(c) < 0.01 { c = c < 0 ? -0.01 : 0.01 }
            want = base * (1 - (c * 200).rounded() / 200)
        }
        if mediaRate == 0 || abs(mediaRate - want) > 0.001 {
            // (the speed, for the record: on a change of direction or size, at most every 5 seconds)
            if (abs(want - rateSaid) >= 0.005 && mono - rateSaidAt > 5) || ((want == base) != (rateSaid == base)) {
                rateSaid = want; rateSaidAt = mono
                trace(String(format: "plays at %.3fx (%.2f s %@ the room)", want, ad, diff < 0 ? "behind" : "ahead of"))
            }
            play(rate: want)
        }
    }
    private func hms(_ t: Double) -> String {
        let n = Int(max(0, t.isFinite ? t : 0))
        return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }
    private var rateSaid: Double = 1
    private var rateSaidAt: Double = 0

    /// A start being timed: once the place has moved, the time it took less what it has played since is how long it
    /// took to get going (evened out with the ones before; a stall isn't learnt from).
    private func timeStart() {
        guard playCall > 0 else { return }
        let now = mono
        if now - playCall > 5 { playCall = 0; return }
        let played = mediaTime - playFrom
        if played < 0.1 { return }
        if played > 5 { playCall = 0; return }
        let took = min(1, max(0, now - playCall - played))
        playLat = (playLat + took) / 2
        UserDefaults.standard.set(playLat, forKey: "tgPlayLat")
        playCall = 0
    }

    // MARK: headphone delay

    static let delays: [(String, String)] = [("auto", "Auto"), ("0", "None"), ("0.1", "0.1 seconds"), ("0.2", "0.2 seconds"),
                                            ("0.3", "0.3 seconds"), ("0.4", "0.4 seconds"), ("0.5", "0.5 seconds")]
    @Published var delayChoice: String = UserDefaults.standard.string(forKey: "hpDelay") ?? "auto" {
        didSet { UserDefaults.standard.set(delayChoice, forKey: "hpDelay") }
    }

    /// Seconds this phone's sound is late: Auto asks iPhone (AirPods and other Bluetooth headphones are about 0.2 s) -
    /// and, playing together with a TV, this phone's own timing with that TV (earlier or later, set by ear).
    var outputDelay: Double {
        var d: Double
        if let v = Double(delayChoice) { d = v } else {
            let l = AVAudioSession.sharedInstance().outputLatency
            d = l.isFinite ? min(0.5, max(0, l)) : 0
        }
        if let tv = tvName { d += phoneOff(tv) }
        return d
    }

    // MARK: this phone's timing with a TV

    /// The TV playing together with this phone, if one is (by its name).
    var tvName: String? { room?.members?.first(where: { !($0.tv ?? "").isEmpty })?.tv }
    @Published var phoneOffs = 0      // (goes up when one changes, for the screens)
    private func phoneOffKey(_ tv: String) -> String { "phone_off:" + tv.trimmingCharacters(in: .whitespaces).lowercased() }
    /// How much earlier (+) or later (-) this phone plays than the room, with this TV.
    func phoneOff(_ tv: String) -> Double { UserDefaults.standard.double(forKey: phoneOffKey(tv)) }
    static func offLabel(_ v: Double) -> String {
        if abs(v) < 0.005 { return "as it is" }
        return v > 0 ? String(format: "%.2f s earlier", v) : String(format: "%.2f s later", -v)
    }
    /// Earlier or later by a step (seconds; earlier = plays further ahead), or back to none - heard at once.
    func nudge(_ step: Double?) {
        guard let tv = tvName else { return }
        let v = step.map { max(-3, min(3, phoneOff(tv) + $0)) } ?? 0
        UserDefaults.standard.set((v * 100).rounded() / 100, forKey: phoneOffKey(tv))
        phoneOffs += 1
        say("This phone with \(tv): \(Together.offLabel(phoneOff(tv))).")
        // straight to its new place (evening out half a second would take about 20 seconds)
        if let r = room, mediaReady, going(r) { lastSeek = mono; seek(target(r)) }
    }

    // MARK: buttons (on screen, lock screen and headphones)

    /// failText: said when the PC can't be reached. quiet: nothing is said if it goes wrong.
    func control(_ action: String, _ extra: [String: String] = [:], okText: String? = nil, failText: String? = nil, quiet: Bool = false) {
        guard let api = api, active else { return }
        let id = roomID
        var form = ["cid": cid, "room": id, "action": action]
        for (k, v) in extra { form[k] = v }
        Task {
            do {
                let r = try await api.post("api/play/together/control", form, as: Room.self)
                guard self.roomID == id else { return }
                if let t = okText { self.say(t) }
                self.apply(r)
            } catch {
                guard self.roomID == id, !quiet else { return }
                switch error {
                case APIError.server(_), APIError.signIn(_): self.say(error.localizedDescription)
                default: self.say(failText ?? error.localizedDescription)
                }
            }
        }
    }

    /// Paused on this phone straight away, then for everyone (asked again every 5 seconds until the room has paused,
    /// so it isn't started again here - on the loudspeaker, say - in the meantime).
    func pauseHere(_ text: String) {
        guard active else { return }
        aheadTask?.cancel(); aheadTask = nil
        if !canControl {
            localHold = true; pause()
            say("Paused here only - \(room?.owner ?? "someone else") controls playing together. Press Play to catch up.")
            return
        }
        held = true
        heldAsk = Date()
        pause()
        control("pause", okText: text, failText: "Paused here. Couldn't reach the PC - the others may still be playing.")
    }

    /// The room is playing (or about to), as far as this phone knows.
    var roomPlaying: Bool { (room?.want ?? false) && !held }

    /// playpause, play, pause, back30, fwd30, next, prev, stop
    func command(_ c0: String) {
        guard active else { return }
        let r = room
        let want = r?.want ?? false
        let waiting = r?.waiting ?? false
        var c = c0
        // someone else controls it: Pause pauses here only, Play catches up with the others; Stop leaves
        if !canControl {
            if c == "stop" { leave(quiet: false); return }
            if c == "playpause" { c = localHold ? "play" : "pause" }
            switch c {
            case "pause":
                localHold = true; pause()
                say("Paused here only - \(r?.owner ?? "someone else") controls playing together. Press Play to catch up.")
            case "play", "unpause":
                if localHold { localHold = false; jseq = -1; say("Catching up with the others.") } else { notYours() }
            default: notYours()
            }
            objectWillChange.send()
            return
        }
        if c == "stop" { stopAll(); return }
        if c == "playpause" { c = (want && !waiting && !held) ? "pause" : "play" }
        if c == "play" {
            held = false
            control("play", okText: waiting ? "Starting." : "Playing.", failText: "Couldn't reach the PC - it didn't start.")
            return
        }
        if c == "pause" { pauseHere("Paused."); return }
        let now = mediaReady ? mediaTime : (r?.pos ?? 0)
        if c == "back30" || c == "fwd30" {
            let np = max(0, now + (c == "back30" ? -30 : 30))
            control("seek", ["pos": String(format: "%.1f", np)],
                    okText: "\(c == "back30" ? "Back" : "Forward") 30 seconds. Now at \(Speak.position(np)).")
            return
        }
        if kind == "book" && (c == "next" || c == "prev"), let b = book {
            let ch = b.chapters
            guard !ch.isEmpty else { say("This book has no chapters."); return }
            var i = b.chapterIndex(now) ?? -1
            if c == "next" {
                if i + 1 >= ch.count { say("This is the last chapter."); return }
                i += 1
            } else {
                if i < 0 { i = 0 } else if now - ch[i].start < 5 && i > 0 { i -= 1 }
            }
            control("seek", ["pos": String(format: "%.1f", ch[i].start)], okText: ch.spoken(i))
            return
        }
        if c == "next" { control("next") }
    }

    private func notYours() { say("Only \(room?.owner ?? "the one who started it") can do that for everyone - ask them to let you.") }

    /// The one who controls it lets someone else control it too (this time, or always), or stops letting them.
    func allow(_ who: String, allow: Bool, always: Bool) {
        guard let api = api, active else { return }
        let id = roomID
        Task {
            do {
                let r = try await api.post("api/play/together/allow", ["cid": cid, "room": id, "who": who, "allow": allow ? "1" : "0", "always": always ? "1" : "0"], as: Room.self)
                guard self.roomID == id else { return }
                self.say(allow ? "Done - they can control it\(always ? ", always" : "")." : "Done - they can't control it now.")
                self.apply(r)
            } catch { self.say(error.localizedDescription) }
        }
    }

    func seekTo(_ t: Double) {
        control("seek", ["pos": String(format: "%.1f", max(0, t))])
    }

    func setSpeed(_ v: Double) {
        control("rate", ["rate": String(v)], okText: v == 1 ? "Normal speed." : "Speed \(BookPlayer.number(v)) times.")
    }

    private func ended() {
        control("ended", ["item": room?.item ?? ""])
    }

    /// Stop for everyone: the other phones stop too (and are told who stopped it). Tried a few times; she's told
    /// only once the PC has it, or that it couldn't be reached (the others may then still be playing).
    func stopAll() {
        guard active, api != nil else { return }
        let id = roomID
        seenInvites.insert(id)
        finish()
        Task {
            var ok = false
            for i in 0..<4 {
                if i > 0 { try? await Task.sleep(nanoseconds: UInt64(2 * i) * 1_000_000_000) }
                guard let api = self.api else { break }
                do {
                    _ = try await api.post("api/play/together/control", ["cid": self.cid, "room": id, "action": "stop"], as: Room.self)
                    ok = true
                } catch APIError.signIn(_) {
                    break
                } catch {
                }
                if ok { break }
            }
            self.say(ok ? "Stopped for everyone." : "Couldn't reach the PC - the others may still be playing.")
            await self.pollInvites()
        }
    }

    func leave(quiet: Bool) {
        guard active, let api = api else { return }
        let id = roomID
        seenInvites.insert(id)
        finish()
        if !quiet { say("You left playing together.") }
        Task {
            _ = try? await api.post("api/play/together/control", ["cid": cid, "room": id, "action": "leave"], as: Room.self)
            await self.pollInvites()
        }
    }

    /// The app is being closed (swiped away) while it's paused or waiting together: it leaves the room, so the
    /// others aren't kept waiting for this phone. Best effort - it waits two seconds at most.
    func leaveIfIdle() {
        guard active, !roomPlaying, let api = api else { return }
        let form = ["cid": cid, "room": roomID, "action": "leave"]
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            _ = try? await api.post("api/play/together/control", form, as: Room.self)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    private func end(_ message: String?) {
        finish()
        if let m = message { say(m) }
        Task { await self.pollInvites() }
    }

    /// The PC let go of this phone (no signal for a few minutes): it joins the same room again by itself, then goes
    /// to where the others are. Only when the room has really ended does it stop.
    private func rejoin(_ msg: String) {
        guard !rejoining, let api = api else { return }
        rejoining = true
        let id = roomID
        Task {
            do {
                let r = try await api.post("api/play/together/join", ["cid": self.cid, "room": id, "mode": "audio", "dev": "iPhone"], as: Room.self)
                guard self.roomID == id else { return }
                self.rejoining = false
                if r.gone == true || r.id == nil { self.end(msg); return }
                self.jseq = -1                  // (so it goes straight to where the others are)
                self.readyIseq = -1
                self.waitingAhead = false
                self.stopTimers()
                self.msgSeq = r.msgSeq ?? self.msgSeq
                self.say("Back with the others.")
                self.apply(r)
            } catch APIError.server(_) {
                guard self.roomID == id else { return }
                self.rejoining = false
                self.end(msg)                   // the room is over
            } catch {
                guard self.roomID == id else { return }
                self.rejoining = false          // no connection yet: the next beat tries again
            }
        }
    }

    private func finish() {
        inviting = nil
        beatTask?.cancel()
        beatTask = nil
        tickTask?.cancel(); tickTask = nil
        stopTimers()
        roomID = ""
        room = nil
        held = false
        phone?.togetherEnded = nil
        book?.togetherEnded = nil
        stopPlayers()
        KeepAlive.shared.stop()
        model?.showPlayer = false
        model?.soundIdle()
    }

    // MARK: what to say

    var statusText: String {
        guard let r = room else { return "Joining…" }
        let others = r.others ?? []
        let names = others.joined(separator: " and ")
        let ready = mediaReady
        let state = stateSentence
        let pos = ready ? mediaTime : (r.pos ?? 0)
        var text = (others.isEmpty ? "Playing together" : "Together with \(names)") + ": \(r.title ?? ""). \(state) \(Speak.position(pos))"
        if let rt = r.runtime, rt > 0 { text += " of \(Speak.duration(rt))" }
        text += "."
        if kind == "book", let b = book, let chapter = b.chapterSentence(pos) { text += " " + chapter }
        if ready && kind != "book" { text += phone?.hasAD == false ? " You hear the soundtrack." : " You hear the audio description." }
        return text
    }

    /// How it's going, in a sentence: "Playing.", "Paused.", "Waiting for Jen to be ready.", "Getting the book ready."
    var stateSentence: String {
        guard let r = room else { return "Joining…" }
        let others = r.others ?? []
        let names = others.joined(separator: " and ")
        let ready = mediaReady
        let part: String
        if kind == "book" { part = "the book" }
        else if phone?.hasAD == false && ready { part = "the soundtrack (this one has no audio description)" }
        else { part = "the audio" }
        var state: String
        if !ready {
            let p = phone?.progress ?? 0
            state = "Getting \(part) ready" + (kind != "book" && p > 0 ? ", \(p) percent" : "") + "."
        } else if r.waiting == true {
            let notReady = (r.notReady ?? []).joined(separator: " and ")
            state = others.isEmpty ? "Waiting for someone to join. Press Play to start now."
                                   : "Waiting for \(notReady.isEmpty ? names : notReady) to be ready."
        } else if held {
            state = "Paused."
        } else if let h = r.hold, !h.isEmpty {
            state = "Waiting a moment for \(h.joined(separator: " and ")) to catch up."
        } else {
            state = (r.want ?? false) ? "Playing." : "Paused."
        }
        if ready && !held, let st = r.status, !st.isEmpty { state = st }
        return state
    }

    /// Where it is and how long it is, in seconds (VoiceOver's value for the place).
    var place: (pos: Double, total: Double) { (mediaReady ? mediaTime : (room?.pos ?? 0), room?.runtime ?? 0) }

    var paused: Bool { held || localHold || !((room?.want ?? false) && !(room?.waiting ?? false)) }
    var hasNextEpisode: Bool { kind != "book" && (room?.hasNext ?? false) }

    // MARK: invitations

    func pollInvites() async {
        await pollPartnerAsks()
        #if os(tvOS)
        invites = []; return                 // (the TV doesn't join from invitations: it hands playing together to a phone)
        #endif
        guard !active, let api = api, model?.needSignIn == false else { invites = []; return }
        guard let r = try? await api.get("api/play/together/list", ["cid": cid], as: InvitesResponse.self) else { return }
        guard !active else { return }
        // "Not now" hides it - until she's invited again after that
        for inv in r.rooms where declined[inv.id] != nil && inv.invited == true && Double(inv.invitedAgo ?? 1_000_000) < Date().timeIntervalSince(declined[inv.id]!) {
            declined[inv.id] = nil; seenInvites.remove(inv.id + ":i")
        }
        invites = r.rooms.filter { declined[$0.id] == nil && $0.id != remote?.id }
        for inv in invites where !seenInvites.contains(inv.id + (inv.invited == true ? ":i" : "")) {
            seenInvites.insert(inv.id + (inv.invited == true ? ":i" : ""))     // (again when an invitation comes for a room already listed)
            if inBackground {
                if inv.invited == true { notify(inv) }
            } else {
                say(inv.line + " The Join button is at the top.")
            }
        }
    }

    /// Not now: the invitation goes away here, and the one who invited sees "said not now".
    func decline(_ inv: Invite) {
        declined[inv.id] = Date()
        invites.removeAll { $0.id == inv.id }
        #if os(iOS)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["together-" + inv.id])
        #endif
        if inv.invited == true, let api = api {
            Task { _ = try? await api.post("api/play/together/decline", ["room": inv.id], as: MessageResponse.self) }
        }
        say("Okay.")
    }

    /// A phone notification while the app is in the background (asked for once, the first time).
    private func notify(_ inv: Invite) {
        #if os(iOS)
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.title = "Play together"
            n.body = inv.line
            n.sound = .default
            n.userInfo = ["room": inv.id]
            c.add(UNNotificationRequest(identifier: "together-" + inv.id, content: n, trigger: nil))
        }
        #endif
    }

    // MARK: control only

    /// What a partner (or her own TV) plays, controlled from here without joining to listen - what the PC said last.
    /// The player opens as if it played here; nothing plays on this phone.
    @Published private(set) var remote: RemoteState?
    @Published private(set) var remoteChapters: [BookChapter] = []
    @Published private(set) var remoteAuthor = ""
    private var remoteAt = Date()
    private var remoteTask: Task<Void, Never>?
    private var remoteBusy = false
    var remoteIsBook: Bool { remote?.kind == "book" }

    /// Where it's at now (counted on from what the PC said last).
    var remotePos: Double {
        guard let r = remote else { return 0 }
        let p = (r.pos ?? 0) + (r.run == true ? Date().timeIntervalSince(remoteAt) * (r.rate ?? 1) : 0)
        let len = r.runtime ?? 0
        return len > 0 ? min(p, len) : p
    }
    func remoteChapter(_ pos: Double) -> String? {
        guard let i = remoteChapters.lastIndex(where: { $0.start <= pos + 0.5 }) else { return remote?.chapter }
        return remoteChapters.spoken(i)
    }

    private func remoteGot(_ r: RemoteState) {
        let was = remote?.item
        remoteAt = Date()
        remote = r
        guard was != r.item else { return }
        remoteChapters = []; remoteAuthor = ""
        guard r.kind == "book", let id = r.item, let api = api else { return }
        Task {
            guard let b = try? await api.get("api/play/books/book", ["id": id], as: BookDetail.self), self.remote?.item == id else { return }
            self.remoteChapters = b.chapters
            self.remoteAuthor = b.author ?? ""
        }
    }

    func remoteOpen(_ inv: Invite) {
        guard let api = api else { return }
        say("Connecting.")
        Task {
            do {
                let r = try await api.post("api/play/together/remote", ["cid": cid, "room": inv.id], as: RemoteState.self)
                self.stopPlayers()
                self.remoteBusy = false
                self.remote = nil
                self.remoteGot(r)
                self.invites.removeAll { $0.id == inv.id }
                self.model?.showPlayer = true
                self.say("You control \(r.title ?? inv.title) on \(r.on ?? "the other device"). Nothing plays here.")
                self.remoteWatch()
            } catch {
                self.say(error.localizedDescription)
                await self.pollInvites()
            }
        }
    }

    private func remoteWatch() {
        remoteTask?.cancel()
        remoteTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self = self, !Task.isCancelled, let id = self.remote?.id, let api = self.api else { return }
                // (something is played here now, or together: not controlling any more)
                if self.active || self.phone?.active == true || self.book?.active == true || self.model?.video.active == true { self.remoteClose(quiet: true); return }
                if self.inBackground || self.remoteBusy { continue }
                guard let r = try? await api.get("api/play/together/remote", ["cid": self.cid, "room": id], as: RemoteState.self),
                      self.remote?.id == id, !self.remoteBusy else { continue }
                if r.gone == true { self.remoteEnd(r.msg ?? "It has stopped playing there."); return }
                self.remoteGot(r)
            }
        }
    }

    private func remoteEnd(_ text: String, close: Bool = true) {
        remote = nil; remoteChapters = []
        remoteTask?.cancel(); remoteTask = nil
        if close { model?.showPlayer = false }
        if !text.isEmpty { say(text) }
        Task { await pollInvites() }
    }

    /// play, pause, skip (by), seek (pos), rate, next, prev, stop. quiet: VoiceOver reads the new place by itself.
    func remoteDo(_ action: String, _ more: [String: String] = [:], done: String? = nil, quiet: Bool = false) {
        guard let api = api, let id = remote?.id else { return }
        remoteBusy = true
        var form = ["cid": cid, "room": id, "action": action]
        for (k, v) in more { form[k] = v }
        Task {
            defer { self.remoteBusy = false }
            do {
                let r = try await api.post("api/play/together/remote_do", form, as: RemoteState.self)
                guard self.remote?.id == id else { return }
                if r.gone == true { self.remoteEnd(action == "stop" ? "Stopped." : (r.msg ?? "It has stopped playing there.")); return }
                self.remoteGot(r)
                if quiet { return }
                self.say(done ?? (r.kind == "book" ? self.remoteChapter(r.pos ?? 0) : r.title) ?? "Done.")
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }
    func remotePlayPause() { remote?.playing == true ? remoteDo("pause", done: "Paused.") : remoteDo("play", done: "Playing.") }
    func remoteSkip(_ by: Double, quiet: Bool = false) {
        remoteDo("skip", ["by": String(Int(by))], done: "\(by < 0 ? "Back" : "Forward") \(Int(abs(by))) seconds. Now at \(Speak.position(max(0, remotePos + by))).", quiet: quiet)
    }

    func remoteClose(quiet: Bool = false) {
        guard let id = remote?.id else { return }
        remoteEnd(quiet ? "" : "Done. It carries on there.", close: !quiet)
        if let api = api {
            Task { _ = try? await api.post("api/play/together/remote_do", ["cid": cid, "room": id, "action": "leave"], as: RemoteState.self) }
        }
    }

    /// From controlling it to listening as well.
    func remoteJoin() {
        guard let r = remote, let id = r.id else { return }
        remote = nil; remoteChapters = []
        remoteTask?.cancel(); remoteTask = nil
        join(Invite(id: id, title: r.title ?? "", by: r.on ?? "", kind: r.kind ?? "video", names: nil, invited: nil, invitedBy: nil, invitedAgo: nil, tv: nil, mine: nil, dev: nil))
    }

    // MARK: inviting

    /// Only people who can sign in to the player; the ones already playing or invited aren't offered again.
    func inviteOpen(first: Bool = false) async {
        guard active, let api = api else { return }
        guard let r = try? await api.get("api/play/people", as: PeopleResponse.self) else {
            if !first { say("Couldn't reach the app.") }
            return
        }
        let have = Set((room?.people ?? []).filter { $0.state != "declined" }.map { $0.name })
        let avail = r.people.filter { !have.contains($0.name) }
        if avail.isEmpty {
            if !first { say(r.people.isEmpty ? "Nobody else can sign in to the player." : "Everyone is already invited or playing.") }
            return
        }
        if active { inviting = avail }
    }

    func inviteSend(_ names: [String]) {
        inviting = nil
        guard active, !names.isEmpty, let api = api else { return }
        let rid = roomID
        Task {
            do {
                let r = try await api.post("api/play/together/invite", ["cid": cid, "room": rid, "names": names.joined(separator: ",")],
                                           as: MessageResponse.self)
                self.say(r.message)
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }

    // MARK: play together partners

    /// Asks to her to be play together partners (on Home, with Say yes / No; a notification once when in the background).
    @Published private(set) var partnerAsks: [Partner] = []
    private var seenAsks = Set<String>()

    func pollPartnerAsks() async {
        #if os(iOS)
        guard let api = api, model?.needSignIn == false else { return }
        guard let r = try? await api.get("api/play/partners", as: PartnersResponse.self) else { return }
        partnerAsks = r.partners.filter { $0.askedMe == true }
        for p in partnerAsks where !seenAsks.contains(p.id) {
            seenAsks.insert(p.id)
            let line = "\(p.partner) asks you to be play together partners for \(p.title)."
            if inBackground { notifyLine("partner-" + p.id, line) } else { say(line + " The answer is on Home.") }
        }
        #endif
    }

    func partnerAnswer(_ p: Partner, yes: Bool) async {
        guard let api = api else { return }
        do {
            let r = try await api.post("api/play/partners/answer", ["id": p.id, "yes": yes ? "1" : "0"], as: MessageResponse.self)
            say(r.message)
        } catch { say(error.localizedDescription) }
        await pollPartnerAsks()
    }

    private func notifyLine(_ id: String, _ line: String) {
        #if os(iOS)
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.title = "Play together"
            n.body = line
            n.sound = .default
            c.add(UNNotificationRequest(identifier: id, content: n, trigger: nil))
        }
        #endif
    }

    // MARK: what plays here alone, told to the PC - so a play together partner (on that show, film or book) can join it

    private var hereSent = false
    private var hereTask: Task<Void, Never>?

    /// Every 5 seconds (the app in the background too, while it plays).
    func startHere() {
        #if os(iOS)
        hereTask?.cancel()
        hereTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self = self else { return }
                await self.here()
            }
        }
        #endif
    }

    private func here() async {
        guard let api = api, let m = model else { return }
        var f: [String: String]? = nil
        var k = "", item = ""
        if !active && !m.needSignIn && m.isPhone {
            if let b = book, b.active && b.ready && !b.bookID.isEmpty {
                k = "book"; item = b.bookID
                f = ["item": item, "title": b.title, "pos": String(format: "%.1f", b.currentTime()), "playing": b.rate != 0 ? "1" : "0",
                     "kind": "book", "mode": "audio"]
            } else if let p = phone, p.active && p.ready, let id = p.currentItemID {
                k = "video"; item = id
                f = ["item": item, "title": p.title, "pos": String(format: "%.1f", p.currentTime()), "playing": p.rate != 0 ? "1" : "0",
                     "kind": "audio", "mode": "audio"]
            }
        }
        if f == nil && !hereSent { return }
        var form = f ?? ["stop": "1"]
        form["cid"] = cid; form["dev"] = "iPhone"; form["own"] = "0"       // (a phone's: shown to partners only)
        guard let r = try? await api.post("api/play/together/here", form, as: HereAnswer.self) else { return }
        hereSent = f != nil
        // a partner joined: playing together now - it carries on here as it is
        guard let room = r.room, f != nil, !active else { return }
        let still = k == "book" ? (book?.bookID == item && book?.active == true) : (phone?.currentItemID == item && phone?.active == true)
        guard still else { return }
        kind = k
        begin(room, adopt: true)
        say(room.status.flatMap { $0.isEmpty ? nil : $0 } ?? "Playing together now.")
    }

}
