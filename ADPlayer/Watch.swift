import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer

struct SightChoices: View {
    @EnvironmentObject var model: AppModel
    let current: String
    var body: some View {
        let look = Look.of(model)
        VStack(spacing: 12) {
            ForEach(SIGHTS, id: \.0) { s in
                Button {
                    model.sightSave(["sight": s.0], said: sightSaid(s.0))
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: current == s.0 ? "largecircle.fill.circle" : "circle").font(.title2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.1).font(.title3.bold())
                            Text(s.2)
                            ForEach(s.3, id: \.self) { b in Text("· " + b).font(.subheadline).foregroundStyle(look.sub) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(look.fg)
                    .background(RoundedRectangle(cornerRadius: 18).fill(look.card))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(current == s.0 ? look.accent : look.line, lineWidth: current == s.0 ? 3 : look.lineWidth))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(current == s.0 ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

struct SightChooser: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("How do you see the screen?").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Press the one that fits you. Everything works with VoiceOver either way. You can change this any time under Settings.")
                    .foregroundStyle(.secondary)
                SightChoices(current: "")
            }
            .padding()
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}

// MARK: - The tabs

struct WatchRoot: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var video: VideoModel
    @State private var tab = "home"

    var body: some View {
        let look = Look.of(model)
        TabView(selection: $tab) {
            NavigationStack { WatchHome() }
                .tabItem { Label("Home", systemImage: "house") }.tag("home")
            NavigationStack { PosterGrid(kind: "shows", title: "TV shows") }
                .tabItem { Label("Shows", systemImage: "tv") }.tag("shows")
            NavigationStack { PosterGrid(kind: "movies", title: "Movies") }
                .tabItem { Label("Movies", systemImage: "film") }.tag("movies")
            NavigationStack { BooksTab() }
                .tabItem { Label("Books", systemImage: "headphones") }.tag("books")
            NavigationStack { YouPage() }
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag("you")
        }
        .tint(look.accent)
        .modifier(LowSize(size: model.low ? Look.typeSize(model) : nil))
        .preferredColorScheme(look.bg == .white ? .light : .dark)
        .overlay(alignment: .bottom) { MiniBar(video: model.video, phone: model.phone, book: model.book, look: look) }
        .fullScreenCover(isPresented: $model.showPlayer) {
            NowPlayingView(phone: model.phone, book: model.book, together: model.together, tv: model.tvState)
                .environmentObject(model)
        }
        .fullScreenCover(isPresented: $video.shown) {
            VideoScreen(video: video).environmentObject(model)
        }
        .transaction { if model.low && model.opts.still != false { $0.disablesAnimations = true } }
    }
}

/// Low vision's text size; full vision keeps the phone's own.
struct LowSize: ViewModifier {
    let size: DynamicTypeSize?
    func body(content: Content) -> some View {
        // at least the size chosen - never smaller than the iPhone's own text size (an Accessibility size was made smaller)
        if let s = size { content.dynamicTypeSize(s...) } else { content }
    }
}

/// While something plays and the player is closed: what it is, Play / Pause, and back to the player.
struct MiniBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var video: VideoModel
    @ObservedObject var phone: PhonePlayer
    @ObservedObject var book: BookPlayer
    let look: Look

    var body: some View {
        let title = video.active ? video.title : phone.active ? phone.title : book.active ? book.title : ""
        if !title.isEmpty && !video.shown && !model.showPlayer {
            HStack(spacing: 10) {
                Button {
                    if video.active { video.shown = true } else { model.showPlayer = true }
                } label: {
                    VStack(alignment: .leading) {
                        Text(title).bold().lineLimit(1)
                        Text(video.active ? "Playing on this phone" : "Now playing").font(.footnote).foregroundStyle(look.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityLabel("Now playing: \(title). Open the player")
                Button {
                    if video.active { video.playPause() } else { model.playPause() }
                } label: {
                    Image(systemName: (video.active ? video.paused : (phone.active ? phone.paused : book.paused)) ? "play.fill" : "pause.fill")
                        .font(.title2).frame(width: 52, height: 52)
                        .background(Circle().fill(look.btn)).foregroundStyle(look.btnFg)
                }
                .accessibilityLabel((video.active ? video.paused : (phone.active ? phone.paused : book.paused)) ? "Play" : "Pause")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 16).fill(look.card))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(look.line, lineWidth: look.lineWidth))
            .padding(.horizontal, 10).padding(.bottom, 54)
            .foregroundStyle(look.fg)
        }
    }
}

// MARK: - Home
/// Where a card goes: a show's new episodes - just those; anything else - its page.
@ViewBuilder func cardPage(_ c: Card) -> some View {
    if c.isNewEps {
        ItemListView(kind: "new_eps", parent: c.id, title: "\(c.label), new with description", query: String(Int(c.since ?? 0)))
    } else {
        DetailPage(id: c.id, title: c.label)
    }
}


private let ROWS: [(String, String, Bool, [String: String])] = [
    ("continue", "Continue watching", true, [:]),
    ("recent", "New with audio description", true, ["group": "1"]),
    ("shows", "New TV shows", false, ["ad": "all", "sort": "added", "desc": "1"]),
    ("movies", "New movies", false, ["ad": "all", "sort": "added", "desc": "1"]),
]

struct WatchHome: View {
    @EnvironmentObject var model: AppModel
    @State private var rows: [String: [Card]] = [:]
    @State private var loaded = false

    var body: some View {
        let look = Look.of(model)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                InvitesSection(together: model.together).padding(.horizontal)
                PartnerAsksSection(together: model.together).padding(.horizontal)
                if let hero = (rows["continue"] ?? []).first {
                    Hero(card: hero, look: look, head: "CONTINUE WATCHING")
                } else if let hero = (rows["recent"] ?? []).first {
                    Hero(card: hero, look: look, head: "NEW WITH AUDIO DESCRIPTION")
                }
                ForEach(ROWS, id: \.0) { r in
                    if let list = rows[r.0], !list.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(r.1).font(.title2.bold()).padding(.horizontal).accessibilityAddTraits(.isHeader)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(list) { c in
                                        NavigationLink { cardPage(c) } label: {
                                            PosterCard(card: c, wide: r.2 || look.low, look: look)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                }
                if loaded && rows.values.allSatisfy({ $0.isEmpty }) {
                    Text("Nothing here yet.").padding()
                }
            }
            .padding(.vertical)
        }
        .background(look.bg.ignoresSafeArea())
        .foregroundStyle(look.fg)
        .navigationTitle("AD Player")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SearchView() } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Search")
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        for r in ROWS {
            var q: [String: String?] = ["kind": r.0]
            for (k, v) in r.3 { q[k] = v }
            if let got = try? await api.get("api/play/list", q, as: CardsResponse.self) { rows[r.0] = Array(got.items.prefix(20)) }
        }
        loaded = true
    }
}

struct Hero: View {
    @EnvironmentObject var model: AppModel
    let card: Card
    let look: Look
    let head: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.opts.posters != false || !look.low {
                AsyncImage(url: model.api?.media(nz(card.backdrop) ?? nz(card.thumb) ?? "/api/play/img/\(card.id)/Backdrop")) { img in
                    img.resizable().scaledToFill()
                } placeholder: { look.card }
                .frame(height: 210).clipped().accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(head).font(.caption.bold()).foregroundStyle(look.accent)
                Text(nz(card.seriesName) ?? nz(card.name) ?? card.label).font(.title.bold()).accessibilityAddTraits(.isHeader)
                if let r = card.resume, !r.isEmpty { Text("Resumes at \(r)").foregroundStyle(look.sub) }
                if card.isNewEps { Text(card.newEps).foregroundStyle(look.sub) }
                NavigationLink { cardPage(card) } label: {
                    Text("More info").bold().frame(maxWidth: .infinity, minHeight: look.low ? 64 : 48)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(look.line, lineWidth: look.lineWidth))
                }
            }
            .padding(.horizontal)
        }
    }
}

struct PosterCard: View {
    @EnvironmentObject var model: AppModel
    let card: Card
    let wide: Bool
    let look: Look
    var body: some View {
        let w: CGFloat = wide ? (look.low ? 280 : 240) : (look.low ? 190 : 130)
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if model.opts.posters != false || !look.low {
                    AsyncImage(url: model.api?.media(wide ? (nz(card.thumb) ?? nz(card.backdrop) ?? "/api/play/img/\(card.id)/Thumb") : (nz(card.poster) ?? "/api/play/img/\(card.id)/Primary"))) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { look.card }
                } else {
                    look.card.overlay(Text(card.label).bold().multilineTextAlignment(.center).padding(8))
                }
                if card.hasAD == true && card.type != "Book" {
                    Text("AD").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.75))).foregroundStyle(.white).padding(6)
                }
            }
            .frame(width: w, height: wide ? w * 9 / 16 : w * 1.5).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(look.low ? look.line : .clear, lineWidth: look.lineWidth))
            .overlay(alignment: .bottom) {
                if let p = card.pct, p > 0, p < 100 {
                    GeometryReader { g in
                        Rectangle().fill(look.accent).frame(width: g.size.width * CGFloat(p) / 100, height: 4).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            Text(card.label).font(.subheadline.weight(.semibold)).lineLimit(look.low ? 4 : 2).frame(width: w, alignment: .leading)
            if card.isNewEps { Text(card.newEps).font(.footnote).foregroundStyle(look.sub).lineLimit(look.low ? 3 : 1).frame(width: w, alignment: .leading) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.isNewEps ? "\(card.label), \(card.newEps)" :
            card.label + (card.hasAD == true ? ", audio description" : "") + ((card.resume ?? "").isEmpty ? "" : ", resumes at \(card.resume!)"))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Shows and Movies

struct PosterGrid: View {
    @EnvironmentObject var model: AppModel
    let kind: String
    let title: String
    @State private var cards: [Card] = []
    @State private var withAD = true
    @State private var loading = true

    var body: some View {
        let look = Look.of(model)
        ScrollView {
            Toggle("With audio description only", isOn: $withAD).padding(.horizontal).onChange(of: withAD) { _ in Task { await load() } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: look.low ? 170 : 110), spacing: 12)], spacing: 16) {
                ForEach(cards) { c in
                    NavigationLink { DetailPage(id: c.id, title: c.label) } label: { PosterCard(card: c, wide: false, look: look) }
                        .buttonStyle(.plain)
                }
            }
            .padding()
            if loading { ProgressView() } else if cards.isEmpty { Text("Nothing here.").padding() }
        }
        .background(look.bg.ignoresSafeArea())
        .foregroundStyle(look.fg)
        .navigationTitle("\(title) (\(cards.count))")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        loading = true
        let q: [String: String?] = ["kind": kind, "sort": "title", "ad": withAD ? nil : "all"]
        if let r = try? await api.get("api/play/list", q, as: CardsResponse.self) { cards = r.items }
        loading = false
    }
}

// MARK: - A show's, movie's or episode's page

struct DetailPage: View {
    @EnvironmentObject var model: AppModel
    let id: String
    let title: String
    @State private var item: Item?
    @State private var info: [String: Any] = [:]
    @State private var seasons: [Item] = []
    @State private var season: String = ""
    @State private var episodes: [Item] = []

    var body: some View {
        let look = Look.of(model)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.opts.posters != false || !look.low {
                    AsyncImage(url: bigPicture.flatMap { model.api?.media($0) }) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { look.card }
                    .frame(height: 220).clipped()
                    // the bottom of the picture fades gradually to the page's colour, into the names under it
                    .overlay(LinearGradient(stops: [.init(color: look.bg.opacity(0), location: 0.35), .init(color: look.bg.opacity(0.6), location: 0.7),
                                                    .init(color: look.bg, location: 1)], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    // an episode: the show, then the season and episode, bold like its name
                    VStack(alignment: .leading, spacing: 2) {
                        if item?.type == "Episode", let show = nz(info["series_name"] as? String) {
                            Text(show).font(.title2.weight(.heavy))
                            if let se = info["se"] as? Int, let ep = info["ep"] as? Int {
                                Text("Season \(se), episode \(ep)").font(.title2.weight(.heavy))
                            }
                        }
                        Text((info["name"] as? String) ?? title).font(.largeTitle.bold())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    if !metaLine.isEmpty { Text(metaLine).foregroundStyle(look.sub) }
                    if let it = item, it.type != "Series" {
                        BigButton(it.canResume ? "Resume" : "Play", main: true, look: look) { playItem(it, resume: it.canResume) }
                        BigButton("Play together", look: look) { model.play(it, resume: it.canResume, together: true) }
                        if it.canResume { BigButton("Start over", look: look) { playItem(it, resume: false) } }
                    }
                    // play together partners: the show's (an episode's is its show's) or the film's
                    if let pk = partnerKey {
                        NavigationLink {
                            PartnerView(kind: pk.0, key: pk.1, title: pk.2)
                        } label: {
                            Text("Play together partner").bold().frame(maxWidth: .infinity, minHeight: look.low ? 64 : 48)
                                .background(RoundedRectangle(cornerRadius: 14).fill(look.card))
                                .foregroundStyle(look.fg)
                        }
                    }
                    // an opened show, movie or episode: Delete (this one, its season or the whole show)
                    if let it = item, ["Movie", "Episode", "Series", "Season"].contains(it.type ?? "") {
                        DeleteButton(kind: "video", id: it.id, look: look)
                    }
                    if let o = info["overview"] as? String, !o.isEmpty { Text(o) }
                    if !seasons.isEmpty {
                        Text("Seasons").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(seasons) { s in
                                    Button(s.label) { season = s.id; Task { await loadEpisodes() } }
                                        .padding(.horizontal, 14).frame(minHeight: look.low ? 60 : 44)
                                        .background(RoundedRectangle(cornerRadius: 22).fill(season == s.id ? look.btn : look.card))
                                        .foregroundStyle(season == s.id ? look.btnFg : look.fg)
                                        .accessibilityAddTraits(season == s.id ? .isSelected : [])
                                }
                            }
                        }
                        ForEach(episodes) { e in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(e.label).bold()
                                if let r = e.resume, !r.isEmpty { Text("Resumes at \(r)").foregroundStyle(look.sub) }
                                HStack {
                                    BigButton(e.canResume ? "Resume" : "Play", main: true, look: look) { playItem(e, resume: e.canResume) }
                                        .accessibilityLabel((e.canResume ? "Resume " : "Play ") + e.label)
                                    BigButton("Together", look: look) { model.play(e, resume: e.canResume, together: true) }
                                        .accessibilityLabel("Play \(e.label) together")
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14).fill(look.card))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(look.low ? look.line : .clear, lineWidth: look.lineWidth))
                        }
                    }
                    if !cast.isEmpty { castRow(look) }
                }
                .padding(.horizontal)
            }
        }
        .background(look.bg.ignoresSafeArea())
        .foregroundStyle(look.fg)
        .navigationTitle("")          // the names are on the page itself (not again at the top)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    /// The cast (those the PC can list titles for).
    private var cast: [CastPerson] { CastPerson.list(info) }

    /// The cast, along a row: choosing someone shows everything they're in.
    @ViewBuilder private func castRow(_ look: Look) -> some View {
        Text("Cast").font(.title2.bold()).accessibilityAddTraits(.isHeader)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(cast) { p in
                    NavigationLink {
                        ItemListView(kind: "person", parent: p.id, title: "With \(p.name)")
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Circle().fill(look.card)
                                Image(systemName: "person.fill").font(.title).foregroundStyle(look.sub)
                                if !p.image.isEmpty, model.opts.posters != false || !look.low {
                                    AsyncImage(url: model.api?.media(p.image)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                                }
                            }
                            .frame(width: look.low ? 110 : 84, height: look.low ? 110 : 84).clipShape(Circle())
                            Text(p.name).font(.subheadline.bold()).lineLimit(2)
                            if !p.role.isEmpty { Text(p.role).font(.footnote).foregroundStyle(look.sub).lineLimit(2) }
                        }
                        .multilineTextAlignment(.center)
                        .frame(width: look.low ? 130 : 100)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(p.spoken)
                    .accessibilityHint("Shows everything they're in.")
                    .accessibilityAddTraits(.isButton)
                }
            }
        }
    }

    /// Which show or film play together partners are for here: ("series" | "movie", its id, its name).
    private var partnerKey: (String, String, String)? {
        guard let it = item else { return nil }
        let name = (info["name"] as? String) ?? title
        switch it.type {
        case "Series": return ("series", it.id, name)
        case "Movie": return ("movie", it.id, name)
        case "Episode":
            guard let sid = info["series_id"] as? String, !sid.isEmpty else { return nil }
            return ("series", sid, (info["series_name"] as? String) ?? name)
        default: return nil
        }
    }

    /// The big picture: an episode's own picture from the episode; a show's or movie's background.
    private var bigPicture: String? {
        if info.isEmpty { return nil }                       // (not yet known whether it's an episode: no wrong picture first)
        if item?.type == "Episode" { return nz(info["thumb"] as? String) ?? nz(info["series_backdrop"] as? String) ?? "/api/play/img/\(id)/Primary" }
        return nz(info["backdrop"] as? String) ?? nz(info["series_backdrop"] as? String) ?? "/api/play/img/\(id)/Backdrop"
    }

    private var metaLine: String {
        var parts: [String] = []
        if let y = info["years"] as? String, !y.isEmpty { parts.append(y) }
        else if let y = info["year"] as? Int { parts.append(String(y)) }
        else if let y = info["year"] as? String, !y.isEmpty { parts.append(y) }
        if let l = info["length"] as? String, !l.isEmpty { parts.append(l) }
        if let r = info["rating"] as? String, !r.isEmpty { parts.append(r) }
        return parts.joined(separator: " · ")
    }

    /// The video on this phone when she watches here; otherwise what she chose under Play on (a TV, or just the audio).
    private func playItem(_ it: Item, resume: Bool) {
        if model.isPhone && model.videoOK && model.preferVideo { model.video.start(it, resume: resume) }
        else { model.play(it, resume: resume) }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let d = try? await api.raw("api/play/info", ["id": id]) {
            info = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
            item = try? JSONDecoder().decode(Item.self, from: d)
            if let ss = info["seasons"], let sd = try? JSONSerialization.data(withJSONObject: ss) {
                seasons = (try? JSONDecoder().decode([Item].self, from: sd)) ?? []
            }
        }
        if item?.type == "Series" && seasons.isEmpty {
            seasons = (try? await api.get("api/play/list", ["kind": "seasons", "parent": id], as: ItemsResponse.self).items) ?? []
        }
        if season.isEmpty, let first = seasons.first { season = first.id; await loadEpisodes() }
    }

    private func loadEpisodes() async {
        guard let api = model.api, !season.isEmpty else { return }
        episodes = (try? await api.get("api/play/list", ["kind": "episodes", "parent": season], as: ItemsResponse.self).items) ?? []
    }
}

struct BigButton: View {
    let text: String
    var main = false
    let look: Look
    let action: () -> Void
    init(_ text: String, main: Bool = false, look: Look, action: @escaping () -> Void) {
        self.text = text; self.main = main; self.look = look; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(text).bold().frame(maxWidth: .infinity, minHeight: look.low ? 64 : 48)
                .background(RoundedRectangle(cornerRadius: 14).fill(main ? look.btn : look.card))
                .foregroundStyle(main ? look.btnFg : look.fg)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(main ? .clear : look.line, lineWidth: look.lineWidth))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Books

struct BooksTab: View {
    var body: some View {
        List {
            NavigationLink("Continue listening") { BookListView(kind: "books_continue", parent: nil, title: "Continue listening") }
            NavigationLink("All books") { BookListView(kind: "books_all", parent: nil, title: "All audiobooks") }
            NavigationLink("Series") { BookListView(kind: "books_series", parent: nil, title: "Audiobook series") }
            NavigationLink("Authors") { BookListView(kind: "books_authors", parent: nil, title: "Audiobook authors") }
        }
        .navigationTitle("Audiobooks")
    }
}

// MARK: - You

struct YouPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section { Text("Signed in as \(model.me?.name ?? "")") ; SignOutButton() } header: { Heading("Account") }
            if model.sightKnown { Section {
                SightChoices(current: model.sight).listRowBackground(Color.clear)
                if model.low {
                    Picker("Text size", selection: Binding(get: { model.opts.size ?? "large" }, set: { model.sightSave(["size": $0], said: "Text size: \($0).") })) {
                        Text("Normal").tag("normal"); Text("Large").tag("large"); Text("Larger").tag("larger"); Text("Largest").tag("largest")
                    }
                    Picker("Screen", selection: Binding(get: { model.opts.screen ?? "dark" }, set: { model.sightSave(["screen": $0], said: "Screen: \($0).") })) {
                        Text("Dark").tag("dark"); Text("Light").tag("light"); Text("Yellow on black").tag("yellow")
                    }
                    if model.me?.role != "listen" {
                        Toggle("Show the video when playing", isOn: Binding(get: { model.opts.video != false }, set: { model.sightSave(["video": $0 ? "1" : "0"], said: "Video: \($0 ? "on" : "off").") }))
                    }
                    Toggle("Turn off moving animations", isOn: Binding(get: { model.opts.still != false }, set: { model.sightSave(["still": $0 ? "1" : "0"], said: "Animations: \($0 ? "off" : "on").") }))
                    Toggle("Show posters and covers", isOn: Binding(get: { model.opts.posters != false }, set: { model.sightSave(["posters": $0 ? "1" : "0"], said: "Posters: \($0 ? "on" : "off").") }))
                }
            } header: { Heading("How you see the screen") } }
            Section {
                Picker("Play on", selection: $model.target) {
                    ForEach(model.playOnList, id: \.0) { d in Text(d.1).tag(d.0) }
                }
                .pickerStyle(.navigationLink)
                if model.isPhone && model.videoOK {
                    Toggle("Play the video on this phone", isOn: $model.preferVideo)
                }
                Button("Refresh the TV list") { Task { await model.refreshDevices(announce: true) } }
            } header: { Heading("Play on") }
            Section {
                NavigationLink("Sound") { SoundSettingsView() }
                NavigationLink("Video quality") { QualitySettingsView() }
                NavigationLink("Audio quality away from home") { AudioQualitySettingsView() }
                IntroToggle()
                NavigationLink("Who can control playing together") { TgAllowView() }
            } header: { Heading("Audio description and video") } footer: {
                Text((model.startAd ? "Start with audio description" : "Start with the usual sound track") + (model.soundLang.isEmpty ? "" : ", in \(model.soundLangName)") + ".")
            }
            Section {
                NavigationLink("History") { HistoryView() }
                NavigationLink("Stats") { StatsView() }
            } header: { Heading("What you played") } footer: {
                Text("History: day by day. Stats: your week, month or year - books, films and TV.")
            }
            Section {
                NavigationLink("Downloads") { DownloadsView() }
                NavigationLink("The PC and downloads") { SetupView(first: false, pushed: true) }
                if model.me?.admin == true {
                    NavigationLink("Server settings") { ServerSettingsView() }     // (whoever runs the server)
                }
                if model.me?.pcAdmin == true {
                    NavigationLink("Admin") { AdminView() }     // (an admin of the PC app: its status and queue)
                }
            }
        }
        .navigationTitle("Settings")
    }
}

/// The AirPlay button (plays the video on an Apple TV straight from the phone).
struct RoutePicker: UIViewRepresentable {
    var tint: UIColor = .white
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tint
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct VideoScreen: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var video: VideoModel
    @State private var tracks: [TrackList.Track] = []

    var body: some View {
        VStack(spacing: 0) {                       // (the buttons above the picture: AVKit's own stay free)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button { video.shown = false } label: {
                        Image(systemName: "chevron.down").font(.title2.bold()).frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Close the player - it keeps playing")
                    Text(video.title).font(.headline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Menu {
                        ForEach(tracks, id: \.self) { t in
                            Button((t.index == video.aidx ? "✓ " : "") + t.label) { if let i = t.index { video.switchAudio(i) } }
                        }
                    } label: {
                        Image(systemName: "captions.bubble").font(.title2).frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Sound track")
                    Button { video.stats.toggle(); model.say(video.stats ? "Stats for nerds on." : "Stats off.") } label: {
                        Image(systemName: "chart.bar").font(.title2).frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Stats for nerds")
                    .accessibilityAddTraits(video.stats ? .isSelected : [])
                    RoutePicker().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
                    Button { video.stop() } label: {
                        Image(systemName: "stop.fill").font(.title2).frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Stop")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
            }
            ZStack(alignment: .topLeading) {
                VideoPlayer(player: video.player).ignoresSafeArea(edges: .bottom)
                if video.stats { StatsPanel(video: video).padding(8) }
                // (above the video's own buttons, so both can be pressed)
                IntroButton(intro: model.intro, big: model.sight == "low")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 24).padding(.bottom, 110)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: video.item?.id) {
            guard let api = model.api, let it = video.item else { return }
            tracks = (try? await api.get("api/play/tracks", ["id": it.id], as: TrackList.self).audio) ?? []
        }
        .accessibilityAction(.escape) { video.shown = false }
        .accessibilityAction(.magicTap) { video.playPause() }
    }
}

/// Someone in the cast.
struct CastPerson: Identifiable {
    let id: String, name: String, role: String, image: String
    var spoken: String { name + (role.isEmpty ? "" : " as \(role)") }

    static func list(_ info: [String: Any]) -> [CastPerson] {
        var seen = Set<String>()
        return ((info["people"] as? [[String: Any]]) ?? []).compactMap { p in
            let id = (p["id"] as? String) ?? (p["id"] as? NSNumber)?.stringValue ?? ""
            guard let name = p["name"] as? String, !name.isEmpty, !id.isEmpty, seen.insert(id).inserted else { return nil }
            let r = (p["role"] as? String) ?? ""
            return CastPerson(id: id, name: name, role: r == "Actor" || r == "GuestStar" ? "" : r, image: (p["image"] as? String) ?? "")
        }
    }
}

/// "Skip intro", over the video while the opening theme plays.
struct IntroButton: View {
    @ObservedObject var intro: Intro
    var big = false
    var body: some View {
        if intro.on {
            Button { intro.skip() } label: {
                Text("Skip intro").font(big ? .title2.bold() : .headline).foregroundStyle(.black)
                    .padding(.horizontal, 26).frame(minHeight: big ? 72 : 50)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(.plain)
        }
    }
}

/// "Skip intro" as the first button of Now playing's lists while the opening theme plays.
struct IntroRow: View {
    @ObservedObject var intro: Intro
    var body: some View {
        if intro.on { Section { Button("Skip intro") { intro.skip() } } }
    }
}

/// Settings: skip openings by themselves (this iPhone only).
struct IntroToggle: View {
    @State private var on = Intro.auto
    var body: some View {
        Toggle("Skip openings by themselves", isOn: Binding(get: { on }, set: { on = $0; Intro.auto = $0 }))
            .accessibilityHint("A show's opening theme is skipped without pressing Skip intro. Not while playing together.")
    }
}
