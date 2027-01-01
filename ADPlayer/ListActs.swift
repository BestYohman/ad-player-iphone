import SwiftUI

// MARK: - Titles in lists (no vision)
// What a book, show or movie in a list has - its VoiceOver actions (swipe up or down) and the buttons under it - and
// whether choosing it starts it or opens its About page. Chosen in Settings; kept on the PC for each person, so the
// web page and the Android app have the same.

/// One action on a title in a list.
struct RowAct: Identifiable {
    let id: String
    let label: String
    let run: () -> Void
}

extension View {
    /// The row's chosen actions, as VoiceOver actions.
    func rowActs(_ acts: [RowAct]) -> some View {
        accessibilityActions { ForEach(acts) { a in Button(a.label, action: a.run) } }
    }
}

/// The same actions as buttons under the row (one VoiceOver stop is the row itself: these are hidden from it).
struct RowActButtons: View {
    let acts: [RowAct]
    var body: some View {
        if !acts.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(acts) { a in Button(a.label, action: a.run).buttonStyle(.bordered) } }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Settings: the people always let control playing together that she starts.
struct TgAllowView: View {
    @EnvironmentObject var model: AppModel
    @State private var people: [String]?
    var body: some View {
        Form {
            Section {
                if let l = people {
                    if l.isEmpty { Text("Nobody else can sign in to the player.") }
                    ForEach(l, id: \.self) { n in
                        Toggle(n, isOn: Binding(get: { model.tgAllow.contains(n.trimmingCharacters(in: .whitespaces).lowercased()) },
                                                set: { model.setTgAllow(n, on: $0) }))
                    }
                } else { Text("Getting the people…") }
            } footer: {
                Text("When you start playing together, only you (on any of your devices) can play, pause, skip or stop it for everyone. Turn on the people who can always do it too. A play together partner you turn on can also control what you play from their own phone without joining to listen (Control only). You can also let someone while playing together.")
            }
        }
        .navigationTitle("Who can control playing together")
        .task {
            guard let api = model.api else { people = []; return }
            people = ((try? await api.get("api/play/people", [:], as: PeopleResponse.self))?.people ?? []).map { $0.name }
        }
    }
}

/// Settings: the video quality on this iPhone.
struct QualitySettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var q = Quality.current
    var body: some View {
        Form {
            Section {
                Picker("Video quality", selection: Binding(get: { q }, set: { v in
                    q = v; Quality.current = v
                    model.announce("Video quality: \(Quality.name(v)).")
                    model.video.restartHere()
                })) {
                    ForEach(Quality.all, id: \.0) { x in Text(x.1).tag(x.0) }
                }
                .pickerStyle(.inline)
            } footer: {
                Text("Auto: the PC's setting, and at home at least 1080p at 20 Mbps. Original: the file as it is when this iPhone can play it (otherwise the PC makes it at the file's own size). A 4K choice on a film that isn't 4K plays it at its own size. Lower quality starts faster and uses less data away from home.")
            }
        }
        .navigationTitle("Video quality")
    }
}

/// Settings: the audio quality away from home on this iPhone (books and a show's audio description).
struct AudioQualitySettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var q = AudioQuality.current
    var body: some View {
        Form {
            Section {
                Picker("Audio quality away from home", selection: Binding(get: { q }, set: { v in
                    q = v; AudioQuality.current = v
                    model.announce("Audio quality away from home: \(AudioQuality.name(v)). Used from the next book or show.")
                })) {
                    ForEach(AudioQuality.all, id: \.0) { x in Text(x.1).tag(x.0) }
                }
                .pickerStyle(.inline)
            } footer: {
                Text("For audiobooks and listening to a show's audio description. At home it's always the original sound. Auto: the original sound, and one step lower for the rest of that book or show only if it keeps stopping to load. Original: always the original sound. A bitrate: the PC makes the sound at that rate (never more than the original).")
            }
        }
        .navigationTitle("Audio quality")
    }
}

/// Settings: what shows and movies start with, and the sound language - kept on the PC, the same in every app.
struct SoundSettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section {
                Picker("Shows and movies start with", selection: Binding(get: { model.startAd ? "1" : "0" }, set: { v in
                    model.savePlayPrefs(["start_ad": v], said: v == "1" ? "Shows and movies start with audio description when they have it."
                        : "Shows and movies start with the usual sound track. Audio description is in Audio and subtitles.")
                })) {
                    Text("Audio description, when it has it").tag("1")
                    Text("The usual sound track").tag("0")
                }
                .pickerStyle(.inline)
            } header: {
                Text("Shows and movies start with")
            } footer: {
                Text("A sound track you choose for a title in Audio and subtitles still comes first.")
            }
            Section {
                Picker("Sound language", selection: Binding(get: { model.soundLang.isEmpty ? "-" : model.soundLang }, set: { v in
                    let n = model.soundLangs.first { $0.0 == v }?.1 ?? v
                    model.savePlayPrefs(["lang": v], said: v == "-" ? "Sound language: as the movie or show has it." : "Sound language: \(n), when a show or movie has it.")
                })) {
                    ForEach(model.soundLangs, id: \.0) { l in Text(l.1).tag(l.0) }
                }
                .pickerStyle(.inline)
            } header: {
                Text("Sound language")
            } footer: {
                Text("The language to play in when a show or movie has it, even when it isn't the one it starts with. The same in every app.")
            }
        }
        .navigationTitle("Sound")
    }
}

/// Settings: what a title in a list has, and what choosing one does - books, and shows and movies.
struct ListsSettingsView: View {
    @EnvironmentObject var model: AppModel
    static let books: [(String, String)] = [("about", "About it"), ("together", "Play together"), ("over", "Start over"), ("chapters", "Chapters"),
        ("bookmarks", "Bookmarks"), ("download", "Download"), ("finished", "Mark as finished"), ("delete", "Delete (for those allowed to)")]
    static let video: [(String, String)] = [("about", "About it"), ("together", "Play together"), ("over", "Start over"), ("watched", "Mark as watched"),
        ("download", "Download"), ("fav", "Favorite"), ("ask_ad", "Ask for audio description"), ("delete", "Delete (for those allowed to)")]

    var body: some View {
        Form {
            Section {
                Text("What a book, show or movie in a list has - its actions when swiping up or down with VoiceOver, and the buttons under it - and what choosing it does.")
            }
            group("books", "Books", ListsSettingsView.books)
            group("video", "Shows and movies", ListsSettingsView.video.filter { !(OnlySound.on && $0.0 == "ask_ad") }.map { ($0.0, OnlySound.words($0.1)) })
        }
        .navigationTitle("Titles in lists")
    }

    @ViewBuilder private func group(_ k: String, _ name: String, _ all: [(String, String)]) -> some View {
        let on = model.listActs(k)
        Section {
            ForEach(all, id: \.0) { a in
                Toggle(a.1, isOn: Binding(get: { on.contains(a.0) }, set: { now in
                    let next = all.map { $0.0 }.filter { $0 == a.0 ? now : on.contains($0) }
                    model.saveListPrefs([k: next.isEmpty ? "-" : next.joined(separator: ",")], said: "\(a.1): \(now ? "on" : "off").")
                }))
            }
        } header: {
            Text("\(name): on each title in a list")
        }
        Section {
            Picker("Choosing a title", selection: Binding(get: { model.opensAbout(k) ? "about" : "start" }, set: { v in
                model.saveListPrefs([k + "_open": v], said: v == "about" ? "\(name): opens its About page first." : "\(name): starts it.")
            })) {
                Text(k == "books" ? "Starts the book" : "Starts it (a show opens its seasons)").tag("start")
                Text("Opens its About page first").tag("about")
            }
            .pickerStyle(.inline)
        } header: {
            Text("\(name): choosing a title")
        }
    }
}

// MARK: - About a show, movie or episode

/// What it is and what it's about (read top to bottom), then every button for it.
struct VideoAboutView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var offline = Offline.shared
    @Environment(\.dismiss) private var dismiss
    let id: String
    let title: String
    @State private var info: [String: Any] = [:]
    @State private var item: Item?
    @State private var loaded = false
    @State private var playedNow: Bool?
    @State private var favNow: Bool?
    @State private var askedNow: Bool?
    @State private var delGo = false

    var body: some View {
        List {
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(l) }
                if !loaded { Text("Loading…") }
            }
            if let it = item {
                Section { buttons(it) }
                // which sound track and subtitles it will play with (just the sound here: no subtitles)
                if it.type == "Movie" || it.type == "Episode", it.audioOnly != true, let t = info["tracks"] as? [String: Any],
                   let td = try? JSONSerialization.data(withJSONObject: t), let l = try? JSONDecoder().decode(TrackList.self, from: td) {
                    Section { TrackMenus(video: model.video, id: id, list: l, subtitles: !model.isPhone) } header: { Heading(model.isPhone ? "Audio" : "Audio and subtitles") }
                }
                // choosing someone lists everything they're in
                let cast = Array(CastPerson.list(info).prefix(12))
                if !cast.isEmpty {
                    Section {
                        ForEach(cast) { p in NavigationLink(p.spoken) { ItemListView(kind: "person", parent: p.id, title: "With \(p.name)") } }
                    } header: { Heading("Cast") }
                }
            }
        }
        .navigationTitle(title)
        .task { await load() }
        .modifier(DeleteFlow(kind: "video", id: id, go: $delGo))
    }

    private var lines: [String] {
        var out: [String] = []
        let s = { (k: String) -> String in (info[k] as? String) ?? (info[k].map { "\($0)" } ?? "") }
        let type = item?.type ?? ""
        if type == "Episode" {
            var l = s("series_name")
            if let se = info["se"] as? Int, let ep = info["ep"] as? Int { l += (l.isEmpty ? "" : ", ") + "season \(se), episode \(ep)" }
            if !l.isEmpty { out.append(l + ".") }
            out.append((info["name"] as? String) ?? title)
        }
        var meta: [String] = []
        if !s("year").isEmpty && s("year") != "0" { meta.append(s("year")) }
        if type == "Series" {
            let ss = (info["seasons"] as? [[String: Any]]) ?? []
            let eps = ss.reduce(0) { $0 + (($1["count"] as? Int) ?? 0) }
            if !ss.isEmpty { meta.append("\(ss.count) season" + (ss.count == 1 ? "" : "s") + (eps > 0 ? ", \(eps) episodes" : "")) }
        } else if !s("length").isEmpty { meta.append(s("length")) }
        if !s("rating").isEmpty { meta.append("rated " + s("rating")) }
        if !s("genres").isEmpty { meta.append(s("genres")) }
        if !meta.isEmpty { out.append(meta.joined(separator: ". ") + ".") }
        if loaded && item?.audioOnly != true { out.append(item?.hasAD == false ? "No audio description." : "With audio description.") }
        if playedNow ?? (item?.played ?? false) { out.append(OnlySound.words("Watched.", item?.audioOnly)) } else if let r = item?.resume, !r.isEmpty { out.append("Resumes at \(r).") }
        if !s("tagline").isEmpty { out.append(s("tagline")) }
        if !s("overview").isEmpty { out.append(s("overview")) }
        let cast = ((info["people"] as? [[String: Any]]) ?? []).prefix(8).compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
        if !cast.isEmpty { out.append("Starring " + cast.joined(separator: ", ") + ".") }
        if !s("directors").isEmpty { out.append("Directed by " + s("directors") + ".") }
        return out
    }

    @ViewBuilder private func buttons(_ it: Item) -> some View {
        let vid = it.type == "Movie" || it.type == "Episode"
        if vid {
            Button(it.canResume ? "Resume from \(it.resume ?? "")" : "Play") { dismiss(); model.play(it, resume: it.canResume) }
            Button("Play together") { dismiss(); model.play(it, resume: it.canResume, together: true) }
            if it.canResume { Button("Start over") { dismiss(); model.play(it, resume: false) } }
            let pl = playedNow ?? (it.played ?? false)
            Button(OnlySound.words(pl ? "Mark as not watched" : "Mark as watched", item?.audioOnly)) {
                Task { if let m = await model.setPlayed(it, on: !pl) { playedNow = !pl; model.announce(m) } }
            }
            Button(DownloadButton.text(offline, offline.find(it.id, "audio"))) {
                DownloadButton.press(offline, id: it.id, kind: "audio", label: it.label) { offline.download(it) }
            }
        }
        if it.type == "Series" {
            NavigationLink("Seasons") { ItemListView(kind: "seasons", parent: it.id, title: "\(it.label) seasons") }
        }
        if it.type == "Episode", let sid = info["series_id"] as? String, !sid.isEmpty {
            NavigationLink("Go to \((info["series_name"] as? String) ?? "the show")") {
                ItemListView(kind: "seasons", parent: sid, title: "\((info["series_name"] as? String) ?? "") seasons")
            }
        }
        if it.type == "Movie" || it.type == "Series" {
            let f = favNow ?? (it.favorite ?? false)
            Button(f ? "Remove from favorites" : "Add to favorites") {
                Task { if let m = await model.setFavorite(it, on: !f) { favNow = !f; model.announce(m) } }
            }
        }
        if it.hasAD == false {
            let a = askedNow ?? (it.requested ?? false)
            Button(a ? "Asked for audio description" : "Ask for audio description") {
                Task { if let m = await model.requestAD(it) { askedNow = true; model.announce(m) } }
            }
        }
        if it.type == "Movie" || it.type == "Series" {
            NavigationLink("Play together partner") { PartnerView(kind: it.type == "Movie" ? "movie" : "series", key: it.id, title: (info["name"] as? String) ?? it.label) }
        } else if it.type == "Episode", let sid = info["series_id"] as? String, !sid.isEmpty {
            NavigationLink("Play together partner") { PartnerView(kind: "series", key: sid, title: (info["series_name"] as? String) ?? it.label) }
        }
        if model.mayDelete("video") { Button("Delete…") { delGo = true } }
    }

    private func load() async {
        guard let api = model.api, !loaded else { return }
        if let d = try? await api.raw("api/play/info", ["id": id]) {
            info = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
            item = try? JSONDecoder().decode(Item.self, from: d)
        }
        loaded = true
    }
}

// MARK: - About a book

struct BookAboutView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var offline = Offline.shared
    @Environment(\.dismiss) private var dismiss
    let item: BookItem
    @State private var info: [String: Any] = [:]
    @State private var loaded = false
    @State private var finishedNow: Bool?
    @State private var delGo = false

    private var finished: Bool { finishedNow ?? (item.finished ?? false) }

    var body: some View {
        List {
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(l) }
                if !loaded { Text("Loading…") }
            }
            Section {
                Button(item.canResume ? "Resume" : "Play") { dismiss(); model.playBook(id: item.id, label: item.label, resume: true) }
                Button("Play together") { dismiss(); model.playBook(id: item.id, label: item.label, resume: true, together: true) }
                if item.canResume || finished { Button("Start over") { dismiss(); model.playBook(id: item.id, label: item.label, resume: false, at: 0) } }
                if (item.chapters ?? 0) > 1 { NavigationLink("Chapters") { ChapterList(bookID: item.id, bookTitle: item.label) } }
                NavigationLink("Bookmarks") { BookmarkList(bookID: item.id, bookTitle: item.label) }
                NavigationLink("Play together partner") { PartnerView(kind: "book", key: item.id, title: item.label) }
                Button(DownloadButton.text(offline, offline.find(item.id, "book"))) {
                    DownloadButton.press(offline, id: item.id, kind: "book", label: item.label) { offline.downloadBook(id: item.id, label: item.label) }
                }
                let dur = item.duration ?? ((info["duration"] as? Double) ?? 0)
                if dur > 0 {
                    Button(finished ? "Mark as not finished" : "Mark as finished") {
                        let now = !finished
                        Task { if await model.bookFinished(id: item.id, duration: dur, now) { finishedNow = now } }
                    }
                }
                if model.mayDelete("book") { Button("Delete…") { delGo = true } }
            }
        }
        .navigationTitle(item.label)
        .task { await load() }
        .modifier(DeleteFlow(kind: "book", id: item.id, go: $delGo))
    }

    private var lines: [String] {
        var out: [String] = []
        let s = { (k: String) -> String in (info[k] as? String) ?? "" }
        if let a = item.author, !a.isEmpty { out.append("By \(a).") }
        if let n = item.narrator, !n.isEmpty { out.append("Read by \(n).") }
        if let se = item.series, !se.isEmpty { out.append("Series: \(se).") }
        if let l = item.length, !l.isEmpty { out.append("Length: \(l).") }
        if finished { out.append("Finished.") } else if item.canResume { out.append(((item.pct ?? 0) > 0 ? "\(item.pct!) percent done. " : "") + "Resumes at \(item.resume ?? "").") }
        if !s("description").isEmpty { out.append(s("description")) }
        if !s("genres").isEmpty { out.append("Kind: \(s("genres")).") }
        if !s("publisher").isEmpty { out.append("Publisher: \(s("publisher")).") }
        if !s("year").isEmpty { out.append("Published \(s("year")).") }
        return out
    }

    private func load() async {
        guard let api = model.api, !loaded else { return }
        if let d = try? await api.raw("api/play/books/book", ["id": item.id]) {
            info = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        }
        loaded = true
    }
}

/// An About page opened from a list (a sheet, with Done).
struct AboutSheet<Content: View>: View {
    @EnvironmentObject var model: AppModel
    @Binding var shown: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        NavigationStack {
            content()
                .accessibilityAction(.escape) { shown = false }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { shown = false } } }
        }
        .environmentObject(model)
    }
}
