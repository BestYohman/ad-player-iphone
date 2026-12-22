import SwiftUI
import AVFoundation

/// Skip intro: where a show's opening theme is comes from the PC (Emby finds it), for what plays on this iPhone, alone or
/// together. Together it skips for everyone, so only someone who controls it gets the button.
@MainActor final class Intro: ObservableObject {
    /// The opening is playing, and this iPhone may skip it.
    @Published private(set) var on = false

    weak var model: AppModel?
    private var id = ""
    private var start = 0.0, end = 0.0
    private var told = false                       // said once for each episode
    private var skipped = false                    // skipped here already (going back into the opening plays it)
    private var askAt: Date?                       // when to ask the PC (again)
    private var quietUntil = Date.distantPast      // just skipped: the button stays away while it jumps
    private var timer: Timer?

    /// Settings: skipped by itself (this iPhone only; never while playing together).
    static var auto: Bool {
        get { UserDefaults.standard.bool(forKey: "introAuto") }
        set { UserDefaults.standard.set(newValue, forKey: "introAuto") }
    }

    func begin(_ m: AppModel) {
        model = m
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// What plays here, where it is, and whether it's playing (nil: nothing, or a book).
    private var now: (id: String, pos: Double?, going: Bool)? {
        guard let m = model else { return nil }
        if m.together.active {
            guard !m.together.isBook, let it = m.together.room?.item, !it.isEmpty else { return nil }
            return (it, m.together.mediaReady ? m.together.place.pos : nil, !m.together.paused)
        }
        if m.video.active, let it = m.video.item?.id {
            let t = m.video.player.currentTime().seconds
            return (it, t.isFinite ? t : nil, m.video.player.timeControlStatus != .paused)
        }
        if m.phone.active, let it = m.phone.currentItemID {
            return (it, m.phone.preparing ? nil : m.phone.currentTime(), !m.phone.paused)
        }
        return nil
    }

    private func set(_ v: Bool) { if on != v { on = v } }

    private func tick() {
        guard let m = model else { return }
        let n = now
        if (n?.id ?? "") != id {
            id = n?.id ?? ""; start = 0; end = 0; told = false; skipped = false
            askAt = id.isEmpty ? nil : Date(); quietUntil = .distantPast
        }
        if let a = askAt, a <= Date() { askAt = nil; ask(id) }
        guard end > start, let pos = n?.pos, Date() >= quietUntil else { set(false); return }
        let here = pos >= start && pos < end - 1.5 && (!m.together.active || m.together.canControl)
        if here && Intro.auto && !skipped && !m.together.active && n?.going == true { skip(); return }
        set(here)
        if here && !told {
            told = true
            if m.sight != "full" { m.announce("The opening is playing. Skip intro is available.") }
        }
    }

    private func ask(_ item: String) {
        guard let api = model?.api else { return }
        Task {
            guard let d = try? await api.raw("api/play/info", ["id": item]) else {
                if item == id { askAt = Date().addingTimeInterval(20) }
                return
            }
            guard item == id, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let i = j["intro"] as? [String: Any],
                  let a = (i["start"] as? NSNumber)?.doubleValue, let b = (i["end"] as? NSNumber)?.doubleValue else { return }
            start = a; end = b
        }
    }

    func skip() {
        guard let m = model, end > start else { return }
        skipped = true; set(false); quietUntil = Date().addingTimeInterval(3)
        if m.together.active { m.together.seekTo(end) }
        else if m.video.active { m.video.player.seek(to: CMTime(seconds: end, preferredTimescale: 600)) }
        else { m.phone.seek(to: end, quiet: true) }
        m.say("Opening skipped.")
    }
}
