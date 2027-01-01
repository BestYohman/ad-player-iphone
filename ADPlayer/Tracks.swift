import SwiftUI

// Which sound track and subtitles a title plays with, and the letters down the left of Movies and TV shows.

/// The choices. On a title's page: what it will play with (kept for that title); while it plays: changed at once.
/// look: the poster layouts' own buttons; nil: rows of a list (the no-vision layout, Now playing).
struct TrackMenus: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var video: VideoModel
    let id: String
    let list: TrackList
    var look: Look? = nil
    var subtitles = true
    @State private var seq = 0                              // (picked here: read again)

    private var playing: Bool { video.active && video.item?.id == id }

    private var audioNow: Int {
        _ = seq
        let p = playing ? video.aidx : TrackPick.get(id).a
        if let p = p, list.audio.contains(where: { $0.index == p }) { return p }
        return list.start ?? list.audio.first?.index ?? -1
    }

    private var subsNow: Int {
        _ = seq
        let p = playing ? video.sidx : (TrackPick.get(id).s ?? -1)
        return (list.subs ?? []).contains { $0.index == p } ? p : -1
    }

    private func name(_ l: [TrackList.Track], _ i: Int, _ none: String) -> String { l.first { $0.index == i }?.label ?? none }

    private func choose(a: Int? = nil, s: Int? = nil) {
        if playing { video.pick(audio: a, subs: s, of: list); seq += 1; return }
        TrackPick.set(id, a: a, s: s)
        seq += 1
        if model.isPhone {
            if a != nil, model.phone.active, !model.together.active, model.phone.currentItemID == id { model.phone.restartHere() }
        } else if let st = model.tvState.status, st.playing, st.itemID == id {
            if let a = a { model.tv("audio:\(a)") }
            if let s = s { model.tv("sub:\(s)") }
        }
    }

    var body: some View {
        let subs = list.subs ?? []
        if !list.audio.isEmpty || !subs.isEmpty {
            if let look = look {
                VStack(alignment: .leading, spacing: 10) {
                    part("Audio", "speaker.wave.2.fill", list.audio, audioNow, name(list.audio, audioNow, "None found"), list.audio.count > 1, look) { choose(a: $0) }
                    if subtitles { part("Subtitles", "captions.bubble.fill", [.init(index: -1, label: "Off")] + subs, subsNow, subs.isEmpty ? "None in this file" : name(subs, subsNow, "Off"), !subs.isEmpty, look) { choose(s: $0) } }
                }
                .frame(maxWidth: 560)
            } else {
                if list.audio.count > 1 {
                    Picker("Audio", selection: Binding(get: { audioNow }, set: { choose(a: $0) })) {
                        ForEach(list.audio, id: \.self) { Text($0.label).tag($0.index ?? -1) }
                    }
                } else if let t = list.audio.first { Text("Audio: \(t.label)") }
                if subtitles {
                    if subs.isEmpty { Text("Subtitles: none in this file") } else {
                        Picker("Subtitles", selection: Binding(get: { subsNow }, set: { choose(s: $0) })) {
                            Text("Off").tag(-1)
                            ForEach(subs, id: \.self) { Text($0.label).tag($0.index ?? -1) }
                        }
                    }
                }
            }
        }
    }

    /// One of them as a button with what it has now; pressing it opens its choices (the one it has is ticked).
    @ViewBuilder private func part(_ what: String, _ symbol: String, _ l: [TrackList.Track], _ now: Int, _ says: String, _ many: Bool, _ look: Look,
                                   _ pick: @escaping (Int) -> Void) -> some View {
        let face = HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(what).font(.footnote.weight(.semibold)).foregroundStyle(look.sub)
                Text(says).font(.body.weight(.semibold)).multilineTextAlignment(.leading).lineLimit(look.low ? 4 : 2)
            }
            Spacer(minLength: 0)
            if many { Image(systemName: "chevron.up.chevron.down").font(.footnote.bold()) }
        }
        .foregroundStyle(look.fg)
        .padding(.horizontal, many ? 14 : 2).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: look.low ? 64 : 52, alignment: .leading)
        if many {
            Menu {
                Picker(what, selection: Binding(get: { now }, set: { pick($0) })) { ForEach(l, id: \.self) { Text($0.label).tag($0.index ?? -1) } }
            } label: {
                face.background(RoundedRectangle(cornerRadius: 12).fill(look.card))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(look.line, lineWidth: look.lineWidth))
            }
            .accessibilityLabel("\(what): \(says)")
            .accessibilityHint("Opens the choices.")
        } else {
            face.accessibilityElement(children: .ignore).accessibilityLabel("\(what): \(says)")
        }
    }
}

/// The same, fetched for what plays now (the rows of Now playing).
struct TrackRows: View {
    @EnvironmentObject var model: AppModel
    let id: String
    var subtitles = true
    @State private var list: TrackList?
    var body: some View {
        Section {
            if let l = list { TrackMenus(video: model.video, id: id, list: l, subtitles: subtitles) } else { Text("Loading the sound tracks…") }
        } header: { Heading(subtitles ? "Audio and subtitles" : "Audio") }
        .task(id: id) { if let api = model.api { list = try? await api.get("api/play/tracks", ["id": id], as: TrackList.self) } }
    }
}

/// The subtitles' words, over the bottom of the video.
struct SubtitleLine: View {
    @ObservedObject var video: VideoModel
    let low: Bool
    var body: some View {
        VStack {
            Spacer()
            if !video.subLine.isEmpty {
                Text(video.subLine).font(low ? .title.bold() : .title3.weight(.semibold)).multilineTextAlignment(.center)
                    .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.72)))
                    .padding(.horizontal, 12).padding(.bottom, 28)
            }
        }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The letters

/// The letters of a list by title: which there are, where each starts, how many titles it has.
struct Az {
    let letters: [String]
    let first: [String: Int]
    let n: [String: Int]

    init?(_ l: [String?]) {
        var letters: [String] = [], first: [String: Int] = [:], n: [String: Int] = [:]
        for (i, x) in l.enumerated() {
            guard let c = x, !c.isEmpty else { continue }
            if first[c] == nil { first[c] = i; letters.append(c) }
            n[c, default: 0] += 1
        }
        guard l.count >= 15, letters.count > 1 else { return nil }
        self.letters = letters; self.first = first; self.n = n
    }

    func said(_ c: String) -> String { let k = n[c] ?? 0; return (c == "#" ? "Numbers" : c) + ", \(k) title" + (k == 1 ? "" : "s") }
}

/// Down the left: press one to go to it, or slide a finger along them. Low vision: big ones, that scroll.
struct AzRail: View {
    let az: Az
    let look: Look
    /// (the letter, and whether that's the end of it: pressed, or the finger lifted)
    let go: (String, Bool) -> Void
    @State private var slide = ""

    static func wide(_ look: Look) -> CGFloat { look.low ? 62 : 30 }

    var body: some View {
        GeometryReader { g in
            let h = min(30, g.size.height / CGFloat(az.letters.count))
            if look.low || h < 15 {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: look.low ? 6 : 0) { ForEach(az.letters, id: \.self) { c in letter(c, look.low ? 54 : 32, look.low ? 26 : 16) } }
                }
            } else {
                VStack(spacing: 0) { ForEach(az.letters, id: \.self) { c in letter(c, h, min(h * 0.62, 14)) } }
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { v in
                        let i = min(az.letters.count - 1, max(0, Int(v.location.y / h)))
                        if az.letters[i] != slide { slide = az.letters[i]; go(slide, false) }
                    }.onEnded { _ in if !slide.isEmpty { go(slide, true) }; slide = "" })
            }
        }
        .frame(width: AzRail.wide(look))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Letters")
    }

    private func letter(_ c: String, _ h: CGFloat, _ size: CGFloat) -> some View {
        Button { go(c, true) } label: {
            Text(c).font(.system(size: size, weight: .bold)).foregroundStyle(slide == c ? look.accent : look.low ? look.fg : look.sub)
                .frame(width: AzRail.wide(look) - 4, height: h)
                .background(RoundedRectangle(cornerRadius: 12).stroke(look.low ? look.line : .clear, lineWidth: look.low ? 2 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(az.said(c))
    }
}
