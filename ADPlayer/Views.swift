import SwiftUI
import UIKit

// Plain lists and buttons only - the standard iPhone controls, which VoiceOver reads best.

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase

    #if DEBUG
    /// The test pictures (GitHub's simulator only): opens straight on a title's page.
    private let shot = ProcessInfo.processInfo.environment["SHOT_ITEM"]
    #else
    private let shot: String? = nil
    #endif

    var body: some View {
        Group {
            if let s = shot, model.api != nil {
                NavigationStack {
                    if s == "movies" { PosterGrid(kind: "movies", title: "Movies") }
                    else if s == "nv_movies" { ItemListView(kind: "movies", parent: nil, title: "Movies with audio description") }
                    else { DetailPage(id: s, title: "") }
                }
                .fullScreenCover(isPresented: Binding(get: { model.video.shown }, set: { model.video.shown = $0 })) { VideoScreen(video: model.video).environmentObject(model) }
            } else if model.api == nil {
                SetupView(first: true)
            } else if model.needSignIn {
                SignInView()
            } else if !model.sightChosen {
                SightChooser()
            } else if model.sight == "none" {
                HomeView()
            } else {
                WatchRoot(video: model.video)
            }
        }
        .alert("Pair \(model.pairing?.name ?? "the Apple TV")", isPresented: Binding(get: { model.pairing != nil }, set: { if !$0 { model.pairing = nil } })) {
            TextField("Code", text: $model.pairCode).keyboardType(.numberPad)
            Button("Pair") { model.pairFinish() }
            Button("Cancel", role: .cancel) { model.pairing = nil }
        } message: {
            Text("Type the code the TV shows.")
        }
        .onChange(of: phase) { newPhase in
            model.scene(active: newPhase == .active)
        }
        // adplayer://join - from a "play together" notification: show the Join button straight away
        .onOpenURL { _ in Task { await model.together.pollInvites() } }
        .onAppear { model.scene(active: true) }
        // two-finger double tap: play or pause, here or on the TV
        .accessibilityAction(.magicTap) { model.playPause() }
    }
}

/// A section's name, read by VoiceOver as a heading (so the rotor's Headings jumps between the parts).
struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).accessibilityAddTraits(.isHeader)
    }
}

/// The buttons under a row: side by side, or one under the other when large text doesn't fit across.
struct ButtonRow<Content: View>: View {
    let content: () -> Content
    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { content() }
            VStack(alignment: .leading) { content() }
        }
    }
}

extension View {
    /// A VoiceOver action (swipe up or down on the row), only when it applies.
    @ViewBuilder func voiceOverAction(_ name: String, if on: Bool = true, _ run: @escaping () -> Void) -> some View {
        if on { accessibilityAction(named: Text(name), run) } else { self }
    }
}

/// "12 minutes of 45 minutes"
func placeText(_ pos: Double, _ total: Double) -> String {
    total > 0 ? "\(Speak.position(pos)) of \(Speak.duration(total))" : Speak.position(pos)
}

// MARK: - Address of the PC

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var offline = Offline.shared
    @Environment(\.dismiss) private var dismiss
    let first: Bool
    /// Opened from Settings in the watch layout (already inside its navigation): no second one around it.
    var pushed = false
    @State private var text = ""
    @State private var busy = false
    @State private var note = ""

    var body: some View {
        if pushed { content } else { NavigationStack { content } }
    }

    @ViewBuilder private var content: some View {
            Form {
                Section {
                    TextField("For example 192.168.1.20:5021", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { connect() }
                        .accessibilityLabel("Address of the PC")
                } header: {
                    Text("Address of the PC")
                } footer: {
                    Text("The same address as the AD Player web page: the PC's address and port 5021, or your web address for away from home. At home the app finds the PC by itself. The first time, iPhone asks to find devices on your local network - choose Allow.")
                }
                Section {
                    Button(busy ? "Connecting…" : "Connect") { connect() }
                        .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !note.isEmpty {
                    Section { Text(note) }
                }
                if !first && !pushed && model.sightKnown {
                    // the audio-only layout's way to the watch layouts (low or full vision)
                    Section {
                        SightChoices(current: model.sight).listRowBackground(Color.clear)
                    } header: {
                        Text("How you see the screen")
                    }
                }
                if !first {
                    Section {
                        NavigationLink("History - what you played, day by day") { HistoryView() }
                        NavigationLink("Stats - a week, a month or a year") { StatsView() }
                    } header: {
                        Text("What you played")
                    }
                    Section {
                        NavigationLink("Titles in lists") { ListsSettingsView() }
                        if !OnlySound.on {
                            NavigationLink("Sound") { SoundSettingsView() }
                            NavigationLink("Video quality") { QualitySettingsView() }
                        }
                        NavigationLink("Audio quality away from home") { AudioQualitySettingsView() }
                        IntroToggle()
                        NavigationLink("Who can control playing together") { TgAllowView() }
                    } footer: {
                        Text("Titles in lists: what a book, show or movie in a list has when swiping up or down, and whether choosing it starts it or opens its About page. Sound: whether shows and movies start with audio description, and in which language.")
                    }
                    Section {
                        DelayPicker(together: model.together)
                    } footer: {
                        Text("Auto asks iPhone how late the headphones are (AirPods are about 0.2 seconds), so both of you hear it at the same moment.")
                    }
                    Section {
                        // (without sight: the list from Settings too - Full vision has it beside "The PC and downloads")
                        if !pushed {
                            NavigationLink("What's on this phone - play or remove downloads") { DownloadsView() }
                        }
                        Toggle("Download on Wi-Fi only", isOn: $offline.wifiOnly)
                    } header: {
                        Text("Downloads")
                    } footer: {
                        Text(offline.wifiWait ? "Downloads are waiting for Wi-Fi." : "When off, downloads use mobile data too.")
                    }
                    Section {
                        Text(model.atHome ? "Connected at home, straight to the PC." : "Connected through the address above.")
                        if let name = model.me?.name, !name.isEmpty, !model.needSignIn {
                            Text("Signed in as \(name).")
                            SignOutButton { dismiss() }
                        }
                    }
                }
            }
            .accessibilityAction(.escape) { dismiss() }
            .navigationTitle(first ? "Set up AD Player" : pushed ? "The PC and downloads" : "Settings")
            .toolbar {
                if !first && !pushed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .onAppear { if text.isEmpty { text = model.server } }
    }

    private func connect() {
        guard !busy else { return }
        busy = true
        note = ""
        let entered = text
        Task {
            let problem = await model.connect(entered)
            busy = false
            if let problem = problem {
                note = problem
                model.announce(problem)
            } else {
                model.announce("Connected.")
                if !first && !pushed { dismiss() }
            }
        }
    }
}

struct DelayPicker: View {
    @ObservedObject var together: Together

    var body: some View {
        Picker("Headphone delay when playing together", selection: $together.delayChoice) {
            ForEach(Together.delays, id: \.0) { d in
                Text(d.1).tag(d.0)
            }
        }
    }
}

/// Sign out, asked first: she'd have to type the password again.
struct SignOutButton: View {
    @EnvironmentObject var model: AppModel
    var done: () -> Void = {}
    @State private var ask = false

    var body: some View {
        Button("Sign out") { ask = true }
            .confirmationDialog("Sign out?", isPresented: $ask, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { model.signOut(); done() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You'll need the password to sign in again.")
            }
    }
}

// MARK: - Signing in

struct SignInView: View {
    @EnvironmentObject var model: AppModel
    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    @State private var note = ""
    @State private var showSetup = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("User name", text: $user)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit { go() }
                } header: {
                    Text("Your Emby user name and password")
                } footer: {
                    Text("The same as for Emby. The phone stays signed in.")
                }
                Section {
                    Button(busy ? "Signing in…" : "Sign in") { go() }
                        .disabled(busy || user.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !note.isEmpty {
                    Section { Text(note) }
                }
                Section {
                    Button("Change the address of the PC") { showSetup = true }
                }
            }
            .navigationTitle("Sign in")
            .sheet(isPresented: $showSetup) {
                SetupView(first: false).environmentObject(model)
            }
        }
    }

    private func go() {
        guard !busy else { return }
        let u = user.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty else { return }
        busy = true
        note = ""
        Task {
            let problem = await model.signIn(user: u, password: password)
            busy = false
            if let problem = problem {
                note = problem
                model.announce(problem)
            }
        }
    }
}

// MARK: - Home: the same order as the AD Player web page - where to play, what to play, then that kind's lists

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSettings = false
    @AppStorage("ad_what") private var what = "shows"          // books / shows / movies, like the web page's Play buttons
    @State private var query = ""
    @State private var searchFor: String?
    @State private var progress: [Item] = []
    @State private var progressLoading = false
    @State private var progressProblem: String?
    @State private var progressAt: Date?
    @State private var progressKind = ""

    private var kinds: [(String, String)] {
        (model.booksSetUp ? [("books", "Audiobooks")] : []) + [("shows", "Shows"), ("movies", "Movies")]
    }
    private var shown: String { model.booksSetUp || what != "books" ? what : "shows" }
    private var movies: Bool { shown == "movies" }

    var body: some View {
        NavigationStack {
            List {
                InvitesSection(together: model.together)
                PartnerAsksSection(together: model.together)
                NowPlayingRow(phone: model.phone, book: model.book, together: model.together, tv: model.tvState)

                Section {
                    Picker("Play on", selection: $model.target) {
                        ForEach(model.playOnList, id: \.0) { d in
                            Text(d.1).tag(d.0)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Button("Refresh the TV list") {
                        Task { await model.refreshDevices(announce: true) }
                    }

                    Picker("Play", selection: Binding(get: { shown }, set: { what = $0; query = "" })) {
                        ForEach(kinds, id: \.0) { k in Text(k.1).tag(k.0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Play")
                } header: {
                    Heading("TV")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if !model.otherDevices.isEmpty {
                            Text("Connected but can't be controlled from here: \(model.otherDevices.joined(separator: ", ")). Use the Emby app on that TV instead.")
                        }
                    }
                }

                if shown == "books" {
                    Section {
                        TextField("Search audiobooks", text: $query)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { search() }
                        Button("Search") { search() }
                            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                        NavigationLink("All books") { BookListView(kind: "books_all", parent: nil, title: "All audiobooks") }
                        NavigationLink("Series") { BookListView(kind: "books_series", parent: nil, title: "Audiobook series") }
                        NavigationLink("Authors") { BookListView(kind: "books_authors", parent: nil, title: "Audiobook authors") }
                    } header: {
                        Heading("Audiobooks")
                    } footer: {
                        Text("A title, author, narrator or series.")
                    }
                    Section {
                        if model.continueBooks.isEmpty {
                            Text(model.booksNote.isEmpty ? "Nothing in progress." : model.booksNote)
                        }
                        ForEach(model.continueBooks) { item in BookRow(item: item) }
                    } header: {
                        Heading("Continue listening")
                    }
                } else {
                    Section {
                        TextField(movies ? "Search movies" : "Search shows", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { search() }
                        Button("Search") { search() }
                            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                        let every = OnlySound.on ? (movies ? "All movies" : "All shows") : (movies ? "Movies with description" : "Shows with description")
                        NavigationLink(every) {
                            ItemListView(kind: shown, parent: nil, title: every)
                        }
                        NavigationLink("Favorites") {
                            ItemListView(kind: "favorites_\(shown)", parent: nil, title: movies ? "Favorite movies" : "Favorite shows",
                                         empty: "No favorites yet. Use Add to favorites on a show or movie.")
                        }
                        if !OnlySound.on {
                        NavigationLink(movies ? "Movies without description" : "Shows without description") {
                            ItemListView(kind: "noad_\(shown)", parent: nil,
                                         title: movies ? "Movies without description" : "Shows without description")
                        }
                        NavigationLink("Requests for audio description") {
                            ItemListView(kind: "requests", parent: nil, title: "Requests for audio description",
                                         empty: "Nothing asked for yet. Shows and movies without description have an Ask for audio description button.")
                        }
                        }
                    } header: {
                        Heading(movies ? "Movies" : "Shows")
                    } footer: {
                        if !movies { Text("For one episode, type the show, season and episode, like: friends 4 2") }
                    }
                    Section {
                        if progress.isEmpty {
                            Text(progressLoading ? "Loading…" : (progressProblem ?? "Nothing in progress."))
                        } else if let problem = progressProblem {
                            Text(problem)
                        }
                        ForEach(progress) { item in ItemRow(item: item) }
                    } header: {
                        Heading(movies ? "Movies in progress" : "Shows in progress")
                    }
                }

                Section {
                    NavigationLink { DownloadsView() } label: { DownloadsLabel(offline: Offline.shared) }
                        .accessibilityAddTraits(.isHeader)
                } footer: {
                    Text("Episodes, movies and audiobooks kept on this phone, to play with no connection.")
                }

                if !model.message.isEmpty {
                    Section {
                        Text(model.message)
                    } header: {
                        Heading("Last message")
                    }
                }

                Section {
                    if let name = model.me?.name, !name.isEmpty {
                        Text("Signed in as \(name).")
                    }
                    Button("Settings") { showSettings = true }
                    if model.me?.admin == true {
                        NavigationLink("Server settings") { ServerSettingsView() }     // (whoever runs the server)
                    }
                    if model.me?.pcAdmin == true {
                        NavigationLink("Admin") { AdminView() }     // (an admin of the PC app: its status and queue)
                    }
                    if let name = model.me?.name, !name.isEmpty, !model.needSignIn {
                        SignOutButton()
                    }
                } header: {
                    Heading("You")
                }
            }
            .navigationTitle("AD Player")
            .navigationDestination(isPresented: Binding(get: { model.seasonWant != nil }, set: { if !$0 { model.seasonWant = nil } })) {
                if let e = model.seasonWant {
                    ItemListView(kind: "episodes", parent: e.seasonID, title: e.listTitle, focus: e.id)
                }
            }
            .navigationDestination(isPresented: Binding(get: { searchFor != nil }, set: { if !$0 { searchFor = nil } })) {
                if let q = searchFor {
                    if shown == "books" { BookSearchView(initial: q) } else { SearchView(kind: "search_\(shown)", initial: q) }
                }
            }
            // once when it opens or the kind changes; coming back from a list it's only fetched again after 5 minutes
            .task(id: shown) { await loadProgress(ifOld: true) }
            .onChange(of: model.continueItems) { _ in Task { await loadProgress() } }   // after Stop, a TV finishing…
            .refreshable {
                let before = progressProblem
                await model.refreshAll()
                await loadProgress()
                if let p = progressProblem, before != nil { model.announce(p) }     // (a new problem is said already)
            }
            .sheet(isPresented: $showSettings) {
                SetupView(first: false).environmentObject(model)
            }
            .fullScreenCover(isPresented: $model.showPlayer) {
                NowPlayingView(phone: model.phone, book: model.book, together: model.together, tv: model.tvState)
                    .environmentObject(model)
            }
        }
        .id(model.homeToken)
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { model.announce("Type something to search for."); return }
        searchFor = q
    }

    /// ifOld: only when it hasn't been fetched in the last 5 minutes.
    private func loadProgress(ifOld: Bool = false) async {
        guard shown != "books" else { return }
        let kind = shown
        if ifOld, progressKind == kind, let at = progressAt, Date().timeIntervalSince(at) < 300 { return }
        if progressKind != kind { progress = []; progressProblem = nil }
        progressLoading = true
        defer { progressLoading = false }
        do {
            let items = try await model.list(kind: "continue_\(kind)")
            guard kind == shown else { return }
            progress = items
            progressProblem = nil
            progressAt = Date()
            progressKind = kind
        } catch {
            guard !Task.isCancelled, kind == shown else { return }
            // the real reason, not "Nothing in progress" (said once, when it starts going wrong)
            let was = progressProblem
            progressProblem = error.localizedDescription
            progressKind = kind
            progressAt = nil
            if was == nil { model.announce(error.localizedDescription) }
        }
    }
}

/// "Bob wants to play … together" with a Join button, at the top of Home.
struct InvitesSection: View {
    @ObservedObject var together: Together

    var body: some View {
        if !together.active && !together.invites.isEmpty {
            Section {
                ForEach(together.invites) { inv in
                    Text(inv.line)
                    Button("Join \(inv.invitedBy ?? inv.by): \(inv.title)") { together.join(inv) }
                    // (they may control it: from here, without joining to listen)
                    if inv.control == true { Button("Control only: \(inv.title)") { together.remoteOpen(inv) } }
                    Button("Not now") { together.decline(inv) }
                        .accessibilityLabel("Not now: \(inv.by), \(inv.title)")
                }
            } header: {
                Heading("Play together")
            }
        }
    }
}

/// "Now playing: …" at the top of Home, to get back to the controls.
struct NowPlayingRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var phone: PhonePlayer
    @ObservedObject var book: BookPlayer
    @ObservedObject var together: Together
    @ObservedObject var tv: TVState

    var body: some View {
        if let title = nowTitle {
            Section {
                Button("Now playing: \(title)") { model.showPlayer = true }
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private var nowTitle: String? {
        if together.active { return together.room?.title ?? "playing together" }
        if let r = together.remote { return (r.title ?? "") + " on " + (r.on ?? "the other device") }
        if model.isPhone {
            if book.active { return book.title }
            return phone.active ? phone.title : nil
        }
        if let s = tv.status, s.playing {
            // the TV playing what there's a Join for (someone else's, or a partner's): just the Join
            if together.invites.contains(where: { ($0.item != nil && $0.item == s.itemID) || $0.title == s.title }) { return nil }
            return s.title ?? s.text
        }
        return nil
    }
}

// MARK: - Lists

struct ItemRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var offline = Offline.shared
    let item: Item
    var focusMe = false
    @State private var favorite: Bool?
    @State private var requested: Bool?
    @State private var playedNow: Bool?
    @State private var showAbout = false
    @State private var delGo = false
    @AccessibilityFocusState private var voHere: Bool

    private var isPlayed: Bool { playedNow ?? (item.played ?? false) }
    private var canWatch: Bool { item.type == "Episode" || item.type == "Movie" || item.type == "Season" }
    private var watchName: String { OnlySound.words(isPlayed ? "Mark as not watched" : "Mark as watched", item.audioOnly) }

    private func toggleWatched() {
        let on = !isPlayed
        Task { if let m = await model.setPlayed(item, on: on) { playedNow = on; model.announce(OnlySound.words(m, item.audioOnly)) } }
    }

    private var fav: Bool { favorite ?? (item.favorite ?? false) }
    private var asked: Bool { requested ?? (item.requested ?? false) }
    private var canFavorite: Bool { item.type == "Series" || item.type == "Movie" }
    private var canAsk: Bool { item.hasAD == false }
    private var downloadable: Bool { item.type == "Episode" || item.type == "Movie" || item.type == "Video" }

    /// What VoiceOver reads for the row: its name, and whether it's on the phone.
    private var rowLabel: String {
        guard downloadable, let s = offline.find(item.id, "audio") else { return item.spoken }
        let state: String
        switch s.state {
        case "done": state = "downloaded"
        case "failed": state = "didn't download"
        default: state = "downloading"
        }
        return item.spoken + ", " + state
    }

    private var isVideo: Bool { item.type == "Episode" || item.type == "Movie" || item.type == "Video" }

    /// The row's actions: only those chosen in Settings (Titles in lists), in that order.
    private var acts: [RowAct] {
        model.listActs("video").compactMap { a -> RowAct? in
            switch a {
            case "about": return ["Movie", "Episode", "Series"].contains(item.type ?? "") ? RowAct(id: a, label: "About it") { showAbout = true } : nil
            case "together": return isVideo ? RowAct(id: a, label: "Play together") { model.play(item, resume: true, together: true) } : nil
            case "over": return isVideo && item.canResume ? RowAct(id: a, label: "Start over") { model.play(item, resume: false) } : nil
            case "watched": return canWatch ? RowAct(id: a, label: watchName + (item.type == "Season" ? ", every episode" : "")) { toggleWatched() } : nil
            case "download": return downloadable ? RowAct(id: a, label: DownloadButton.text(offline, offline.find(item.id, "audio"))) { download() } : nil
            case "fav": return canFavorite ? RowAct(id: a, label: favoriteName) { toggleFavorite() } : nil
            case "ask_ad": return canAsk ? RowAct(id: a, label: askName) { ask() } : nil
            case "delete": return model.mayDelete("video") && ["Movie", "Episode", "Series", "Season"].contains(item.type ?? "") ? RowAct(id: a, label: "Delete…") { delGo = true } : nil
            default: return nil
            }
        }
    }

    var body: some View {
        rowBody
            .sheet(isPresented: $showAbout) {
                AboutSheet(shown: $showAbout) { VideoAboutView(id: item.id, title: item.label) }
            }
            .modifier(DeleteFlow(kind: "video", id: item.id, go: $delGo, leaveAfter: false))
    }

    @ViewBuilder private var rowBody: some View {
        switch item.type ?? "" {
        case "Request":
            Text("\(item.label): \(item.text ?? ""). Asked for on \(item.date ?? "").")
        case "Series":
            // one VoiceOver stop: the show; its chosen actions are VoiceOver actions (swipe up or down)
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if model.opensAbout("video") {
                        Button(item.spoken) { showAbout = true }
                    } else {
                        NavigationLink(item.spoken) {
                            ItemListView(kind: "seasons", parent: item.id, title: "\(item.label) seasons")
                        }
                    }
                }
                .accessibilityFocused($voHere)
                .task(id: focusMe) { if focusMe { try? await Task.sleep(nanoseconds: 600_000_000); voHere = true } }
                .rowActs(acts)
                RowActButtons(acts: acts)
            }
        case "Season":
            VStack(alignment: .leading, spacing: 6) {
                NavigationLink(item.spoken + (playedNow == true && item.played != true ? OnlySound.words(", watched", item.audioOnly) : "")) {
                    ItemListView(kind: "episodes", parent: item.id, title: item.label)
                }
                .rowActs(acts)
                RowActButtons(acts: acts)
            }
        default:
            // one VoiceOver stop: the row plays it (or opens its About page); its chosen actions are VoiceOver actions
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    if isVideo && model.opensAbout("video") { showAbout = true } else { model.play(item, resume: true) }
                } label: {
                    Text(item.spoken)
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(rowLabel + (playedNow == nil ? "" : OnlySound.words(isPlayed ? ", watched" : ", not watched", item.audioOnly)))
                .accessibilityHint(isVideo && model.opensAbout("video") ? "Opens what it's about." : item.canResume ? "Plays from where you left off." : "Plays it.")
                .accessibilityFocused($voHere)
                .task(id: focusMe) { if focusMe { try? await Task.sleep(nanoseconds: 600_000_000); voHere = true } }
                .rowActs(acts)
                RowActButtons(acts: acts)
            }
        }
    }

    private var favoriteName: String { fav ? "Remove from favorites" : "Add to favorites" }
    private var askName: String { asked ? "Asked for audio description" : "Ask for audio description" }

    private func download() {
        DownloadButton.press(offline, id: item.id, kind: "audio", label: item.label) { offline.download(item) }
    }

    private func toggleFavorite() {
        let on = !fav
        Task {
            if let m = await model.setFavorite(item, on: on) { favorite = on; model.announce(m) }
        }
    }

    private func ask() {
        Task {
            if let m = await model.requestAD(item) { requested = true; model.announce(m) }
        }
    }

}

struct ItemListView: View {
    @EnvironmentObject var model: AppModel
    let kind: String
    let parent: String?
    let title: String
    let empty: String
    @State private var items: [Item] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var view: ListView
    @State private var loadedAt: Date?
    @State private var showSort = false
    /// The row VoiceOver starts on (the episode that was playing).
    let focus: String?
    /// The list's q (a show's new episodes: from when they're counted).
    let query: String?

    init(kind: String, parent: String?, title: String, empty: String = "Nothing here.", focus: String? = nil, query: String? = nil) {
        self.kind = kind
        self.parent = parent
        self.title = title
        self.empty = empty
        self.focus = focus
        self.query = query
        // the saved sort and filters are there before the first load (so it loads once, and says nothing)
        _view = State(initialValue: ListView.applies(kind) ? ListView.load(kind) : ListView())
    }

    private var sortable: Bool { ListView.applies(kind) }
    @State private var jump: String?                // the title a letter went to (VoiceOver goes on from it)
    private var az: Az? { sortable && view.sort == "title" ? Az(items.map { $0.az }) : nil }

    var body: some View {
        ScrollViewReader { proxy in list(proxy) }
    }

    private func go(_ c: String, _ az: Az, _ proxy: ScrollViewProxy) {
        guard let i = az.first[c], i < items.count else { return }
        let id = items[i].id
        jump = nil
        proxy.scrollTo(id, anchor: .top)
        Task { try? await Task.sleep(nanoseconds: 300_000_000); proxy.scrollTo(id, anchor: .top); jump = id }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        List {
            if sortable {
                Section {
                    Button(view.summary) { showSort = true }
                        .accessibilityHint("Opens sort by and the filters.")
                    if let az = az {
                        Menu("Jump to a letter") {
                            ForEach(az.letters, id: \.self) { c in
                                Button(az.said(c)) { go(c, az, proxy) }
                            }
                        }
                    }
                }
            }
            // an opened show (its seasons) or season (its episodes): Delete is here, not on the lists
            if (kind == "seasons" || kind == "episodes"), let p = parent, model.mayDelete("video") {
                Section { DeleteButton(kind: "video", id: p) }
            }
            Section {
                if loading && items.isEmpty {
                    Text("Loading…")
                } else if let problem = problem {
                    Text(problem)
                } else if items.isEmpty {
                    Text(sortable && view.filtersOn > 0 ? "Nothing matches these filters." : empty)
                }
                ForEach(items) { item in
                    ItemRow(item: item, focusMe: item.id == focus || item.id == jump)
                }
            }
        }
        .navigationTitle(items.isEmpty ? title : "\(title) (\(items.count))")
        #if DEBUG
        // (the test pictures: a letter pressed by itself)
        .onChange(of: items) { _ in if let c = ProcessInfo.processInfo.environment["SHOT_LETTER"], let az = az { Task { try? await Task.sleep(nanoseconds: 2_000_000_000); go(c, az, proxy) } } }
        #endif
        .homeBar()
        // once when it opens; back from a deeper list it's only fetched again after 5 minutes (or pull to refresh)
        .task { if loadedAt.map({ Date().timeIntervalSince($0) > 300 }) ?? true { await load() } }
        .refreshable { await load() }
        .onChange(of: model.deletedGen) { _ in Task { await load() } }
        .sheet(isPresented: $showSort) {
            SortFilterView(kind: kind, view: $view).environmentObject(model)
        }
        .onChange(of: view) { v in
            v.save(kind)
            Task { await load(announce: true) }
        }
    }

    private func load(announce: Bool = false) async {
        loading = true
        do {
            items = try await model.list(kind: kind, parent: parent, query: query, view: sortable ? view : nil)
            problem = nil
            loadedAt = Date()
            if announce {
                model.announce(items.isEmpty ? (view.filtersOn > 0 ? "Nothing matches these filters." : "Nothing here.")
                                             : "\(items.count) item\(items.count == 1 ? "" : "s").")
            }
        } catch {
            if Task.isCancelled { loading = false; return }      // (left the screen before it came)
            problem = error.localizedDescription
            loadedAt = nil
            if announce { model.announce(error.localizedDescription) }
        }
        loading = false
    }
}

/// Sort by and the filters for a shows or movies list (as on the web page).
struct SortFilterView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let kind: String
    @Binding var view: ListView
    @State private var choices: FilterChoices?

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort") {
                    Picker("Sort by", selection: Binding(get: { view.sort }, set: { k in
                        view.sort = k
                        view.desc = ListView.sorts.first { $0.0 == k }?.2 ?? false
                    })) {
                        ForEach(ListView.sorts, id: \.0) { s in Text(s.1).tag(s.0) }
                    }
                    if view.sort != "random" {
                        let w = ListView.ways(view.sort)
                        Picker("Order", selection: $view.desc) {
                            Text(w.0).tag(false)
                            Text(w.1).tag(true)
                        }
                    }
                }
                Section {
                    Picker(OnlySound.words("Watched"), selection: $view.state) {
                        ForEach(ListView.states, id: \.0) { s in Text(s.1).tag(s.0) }
                    }
                    if !kind.hasPrefix("favorites") {
                        Toggle("Favorites only", isOn: $view.fav)
                    }
                    Picker("Genre", selection: $view.genre) {
                        Text("Any").tag("")
                        ForEach(options(choices?.genres, view.genre), id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Parental rating", selection: $view.rating) {
                        Text("Any").tag("")
                        ForEach(options(choices?.ratings, view.rating), id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Year", selection: $view.year) {
                        Text("Any").tag("")
                        ForEach(options(choices?.years, view.year), id: \.self) { Text($0).tag($0) }
                    }
                    if view.filtersOn > 0 {
                        Button("Clear filters") {
                            view = ListView(sort: view.sort, desc: view.desc)
                            model.announce("Filters cleared.")
                        }
                    }
                } header: {
                    Text("Filters")
                } footer: {
                    if choices == nil { Text("Getting the genres, ratings and years…") }
                }
            }
            .accessibilityAction(.escape) { dismiss() }
            .navigationTitle("Sort and filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { choices = await model.filterChoices(kind: kind) ?? FilterChoices.empty }
        }
    }

    /// The list's choices, plus the one chosen before (so it still shows if it's no longer there).
    private func options(_ list: [String]?, _ chosen: String) -> [String] {
        let l = list ?? []
        return chosen.isEmpty || l.contains(chosen) ? l : [chosen] + l
    }
}

/// Home at the bottom of the screen: back to the start from any list.
struct HomeBar: ViewModifier {
    @EnvironmentObject var model: AppModel

    func body(content: Content) -> some View {
        content
            .accessibilityAction(.magicTap) { model.playPause() }
            .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    model.goHome()
                } label: {
                    Label("Home", systemImage: "house")
                        .labelStyle(.titleAndIcon)
                }
                .accessibilityHint("Goes back to the start.")
            }
        }
    }
}

extension View {
    func homeBar() -> some View { modifier(HomeBar()) }
}

/// Search's filters (kept for next time, but "only with audio description" - on each time the app opens).
struct SearchFilters: Equatable {
    var ad = true
    var type = UserDefaults.standard.string(forKey: "srch_type") ?? ""
    var state = UserDefaults.standard.string(forKey: "srch_state") ?? ""
    var genre = UserDefaults.standard.string(forKey: "srch_genre") ?? ""
    @MainActor static var now = SearchFilters()
    var query: [String: String] {
        var q: [String: String] = [:]
        if ad { q["ad"] = "1" }
        if !state.isEmpty { q["state"] = state }
        if !genre.isEmpty { q["genre"] = genre }
        return q
    }
    @MainActor func save() {
        SearchFilters.now = self
        for (k, v) in [("srch_type", type), ("srch_state", state), ("srch_genre", genre)] { UserDefaults.standard.set(v, forKey: k) }
    }
}

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    var kind = "search"
    var initial = ""
    @State private var text = ""
    @State private var items: [Item] = []
    @State private var note = "Type a show, movie or episode - for example friends 4 2 - then press Search."
    @FocusState private var focused: Bool
    @State private var f = SearchFilters.now
    @State private var genres: [String] = []

    var body: some View {
        List {
            Section {
                TextField("Search", text: $text)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { run() }
                Button("Search") { run() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: {
                Text(note)
            }
            // (filters: only with audio description - on each time the app opens - what to look for, not watched, genre)
            Section {
                if !OnlySound.on { Toggle("Only with audio description", isOn: $f.ad) }
                if kind == "search" {
                    Picker("Look for", selection: $f.type) {
                        Text("Shows, movies and episodes").tag(""); Text("Shows").tag("shows"); Text("Movies").tag("movies"); Text("Episodes").tag("episodes")
                    }
                }
                Picker(OnlySound.words("Watched"), selection: $f.state) { Text("Any").tag(""); Text(OnlySound.words("Not watched")).tag("unplayed") }
                Picker("Genre", selection: $f.genre) {
                    Text("Any").tag("")
                    ForEach(Array(Set(genres + (f.genre.isEmpty ? [] : [f.genre]))).sorted(), id: \.self) { Text($0).tag($0) }
                }
            } header: {
                Heading("Filters")
            }
            .onChange(of: f) { _ in f.save(); if !items.isEmpty { run() } }
            if !items.isEmpty {
                Section {
                    ForEach(items) { item in
                        ItemRow(item: item)
                    }
                } header: {
                    Heading("Found")
                }
            }
        }
        .navigationTitle("Search")
        .homeBar()
        .onAppear { if !initial.isEmpty && text.isEmpty { text = initial; run() } else if initial.isEmpty { focused = true } }
        .task { if genres.isEmpty, let c = await model.filterChoices(kind: "search") { genres = c.genres } }
    }

    private func run() {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        focused = false
        note = "Searching…"
        Task {
            do {
                items = try await model.list(kind: kind + (kind == "search" && !f.type.isEmpty ? "_" + f.type : ""), query: q, extra: f.query)
                note = items.isEmpty ? "Nothing found for \(q)." : "\(items.count) found."
            } catch {
                items = []
                note = error.localizedDescription
            }
            model.announce(note)
        }
    }
}

// MARK: - Downloads

struct DownloadsLabel: View {
    @ObservedObject var offline: Offline

    var body: some View {
        let n = offline.items.count
        let going = offline.items.filter { $0.state == "preparing" || $0.state == "downloading" }.count
        Text("Downloads" + (n == 0 ? "" : ", \(n)") + (going > 0 ? ", \(going) on the way" : ""))
    }
}

/// Download beside Play: says how it's going, and does nothing more once it's on its way.
struct DownloadButton: View {
    @ObservedObject var offline: Offline
    let id: String
    let kind: String
    let label: String
    let start: () -> Void

    /// The button's words (also the row's VoiceOver action).
    static func text(_ offline: Offline, _ s: Offline.Saved?) -> String {
        guard let s = s else { return "Download" }
        switch s.state {
        case "done": return "Downloaded"
        case "failed": return "Download again"
        case "preparing": return "Getting ready" + (s.progress > 0 ? " \(s.progress)%" : "")
        default: return (offline.wifiWait ? "Waiting for Wi-Fi" : "Downloading") + (s.progress > 0 ? " \(s.progress)%" : "")
        }
    }

    /// Starts it, or (once it's on its way) says how it's going.
    static func press(_ offline: Offline, id: String, kind: String, label: String, start: () -> Void) {
        if let s = offline.find(id, kind), s.state != "failed" { offline.say("\(label): \(s.stateText).") } else { start() }
    }

    var body: some View {
        let s = offline.find(id, kind)
        Button(DownloadButton.text(offline, s)) {
            DownloadButton.press(offline, id: id, kind: kind, label: label, start: start)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(s == nil ? "Download \(label)" : "\(label): \(s!.stateText)")
        .accessibilityHint(s == nil ? "Keeps it on this phone, to play with no connection." : "")
    }
}

struct DownloadsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var offline = Offline.shared
    @State private var removing: Offline.Saved?

    var body: some View {
        List {
            if offline.items.isEmpty {
                Text("Nothing downloaded yet. Use Download beside an episode, a movie or an audiobook.")
            }
            ForEach(Array(offline.items.reversed())) { s in
                // one VoiceOver stop: the row plays it; Try again and Remove are actions (swipe up or down)
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        if s.done { model.playDownloaded(s) } else { offline.say("\(s.title): \(s.stateText).") }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).foregroundColor(.primary)
                            Text("\(s.kindText). \(s.stateText).").font(.footnote).foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(s.done ? "Plays it on this phone." : "")
                    .voiceOverAction("Try again", if: s.state == "failed") { offline.retry(s) }
                    .voiceOverAction(s.done ? "Remove" : "Stop downloading") { removing = s }
                    ButtonRow {
                        if s.state == "failed" {
                            Button("Try again") { offline.retry(s) }
                                .buttonStyle(.bordered)
                        }
                        Button(s.done ? "Remove" : "Stop", role: .destructive) { removing = s }
                            .buttonStyle(.bordered)
                    }
                    .accessibilityHidden(true)
                }
            }
            if !offline.items.isEmpty {
                let total = offline.items.filter { $0.done }.reduce(Int64(0)) { $0 + $1.bytes }
                if total > 0 {
                    Section { Text("On this phone: \(Offline.size(total)).") }
                }
            }
        }
        .navigationTitle("Downloads")
        .homeBar()
        .onAppear { offline.resume() }
        // asked first: it would have to be downloaded again
        .confirmationDialog(removing?.done == false ? "Stop this download?" : "Remove this download?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { s in
            Button(s.done ? "Remove" : "Stop", role: .destructive) { offline.remove(s); removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { s in
            Text(s.done ? "\(s.title) is taken off this phone." : "\(s.title) stops downloading.")
        }
    }
}

// MARK: - Now playing: only the controls

struct NowPlayingView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var phone: PhonePlayer
    @ObservedObject var book: BookPlayer
    @ObservedObject var together: Together
    @ObservedObject var tv: TVState
    @State private var clock = Date()                  // (a clock of its own: the place read again every second)

    var body: some View {
        NavigationStack {
            List {
                // read top to bottom: what it is, the chapter, where it is, the time left - then the buttons
                if together.active {
                    TogetherControls(together: together, book: book, phone: phone)
                } else if together.remote != nil {
                    RemoteControls(together: together)
                } else {
                    soloControls
                }
                Section {
                    if model.isPhone && !together.active && together.remote == nil && (phone.active || book.active) {
                        Button("Play together") { model.playTogetherNow() }
                    }
                    // the book that's open here: Delete (it stops first)
                    if book.active && !together.active && !book.bookID.isEmpty {
                        DeleteButton(kind: "book", id: book.bookID, leaveAfter: false, before: { book.stop(saving: false, quiet: true, notify: false); model.showPlayer = false })
                    }
                    if model.sight == "none", let e = model.npEp {      // (the list layout: the season's list opens under it)
                        Button(e.backLabel) { model.seasonGo(e) }
                    }
                    Button("Find something else") { model.showPlayer = false }
                }
            }
            .task(id: "\(phone.currentItemID ?? "")|\(tv.status?.itemID ?? "")") { model.npEpSync() }
            .sheet(isPresented: Binding(get: { together.inviting != nil }, set: { if !$0 { together.inviting = nil } })) {
                InvitePicker(together: together)
            }
            // VoiceOver's escape (two-finger scrub) closes it, like Find something else
            .accessibilityAction(.escape) { if model.sight == "none", let e = model.npEp { model.seasonGo(e) } else { model.showPlayer = false } }
            .navigationTitle("Now playing")
            .navigationBarTitleDisplayMode(.inline)
            .homeBar()
            .onReceive(PlayHeader.everySecond) { clock = $0 }
        }
    }

    @ViewBuilder private var soloControls: some View {
                let _ = clock                          // (read again every second)
                if model.isPhone && book.active {
                    let bp = book.preparing ? book.position : book.currentTime()
                    PlayHeader(title: book.title + (book.author.isEmpty ? "" : ", by \(book.author)"),
                               chapter: book.preparing ? nil : book.chapterSentence(bp),
                               status: book.preparing ? "Getting it ready…" : PlayHeader.status((book.paused ? "Paused" : "Playing") + " on this phone.", bp, book.duration)
                                   + (book.speed != 1 ? " Speed \(BookPlayer.number(book.speed)) times." : "") + (book.sleepText.map { " " + $0 } ?? ""),
                               left: book.preparing ? nil : PlayHeader.left(bp, book.duration, paused: book.paused),
                               value: place.map { placeText($0.0, $0.1) } ?? "", move: move)
                } else if model.isPhone && phone.active {
                    let pp = phone.preparing ? phone.position : phone.currentTime()
                    PlayHeader(title: phone.title,
                               chapter: nil,
                               status: phone.preparing || phone.reconnecting ? phone.statusText : PlayHeader.status((phone.paused ? "Paused" : "Playing") + " on this phone.", pp, phone.duration)
                                   + (phone.hasAD ? "" : " This one has no audio description."),
                               left: phone.preparing ? nil : PlayHeader.left(pp, phone.duration, paused: phone.paused),
                               value: place.map { placeText($0.0, $0.1) } ?? "", move: move)
                } else {
                Section {
                    // swipe up or down: forward or back 30 seconds
                    Text(statusText)
                        .accessibilityAddTraits(.updatesFrequently)
                        .accessibilityValue(place.map { placeText($0.0, $0.1) } ?? "")
                        .accessibilityAdjustableAction { d in
                            switch d {
                            case .increment: move(30)
                            case .decrement: move(-30)
                            @unknown default: break
                            }
                        }
                }
                }
                if model.isPhone && book.active {
                    bookControls
                } else if model.isPhone {
                    phoneControls
                } else if model.isAirPlay {
                    AirPlayControls(video: model.video, book: book)
                } else if tv.status?.book == true {
                    tvBookControls
                } else {
                    tvControls
                }
    }

    private var statusText: String {
        if model.isPhone { return book.active ? book.statusText : phone.statusText }
        if model.isAirPlay {
            if book.active { return book.statusText }
            return model.video.active ? "\(model.video.title), with AirPlay." : "Nothing is playing. Choose something to watch."
        }
        return tv.status?.text ?? "Checking the TV…"
    }

    /// Where it is and how long it is, in seconds.
    private var place: (Double, Double)? {
        if model.isPhone && book.active { return book.preparing ? nil : (book.position, book.duration) }
        if model.isPhone { return phone.active && !phone.preparing ? (phone.position, phone.duration) : nil }
        if model.isAirPlay {
            if book.active { return book.preparing ? nil : (book.position, book.duration) }
            return model.video.active ? (model.video.player.currentTime().seconds, model.video.runtime) : nil
        }
        guard let s = tv.status, s.playing, let pos = s.posTicks else { return nil }
        return (pos / 10_000_000, (s.runTicks ?? 0) / 10_000_000)
    }

    private func move(_ by: Double) {
        if model.isPhone && book.active { book.skip(by, quiet: true) }       // (VoiceOver reads the new place)
        else if model.isPhone { phone.skip(by, quiet: true) }
        else if model.isAirPlay { if book.active { book.skip(by, quiet: true) } else { model.video.skip(by) } }
        else { model.tv(by < 0 ? "back30" : "fwd30") }
    }

    @ViewBuilder private var phoneControls: some View {
        IntroRow(intro: model.intro)
        Section {
            Button(phone.paused ? "Play" : "Pause") { phone.togglePause() }
                .disabled(phone.preparing)
            Button("Back 30 seconds") { phone.skip(-30) }
                .disabled(phone.preparing)
            Button("Forward 30 seconds") { phone.skip(30) }
                .disabled(phone.preparing)
            if phone.hasNext {
                Button("Next episode") { phone.next() }
            }
            Button("Stop") { phone.stop() }
        }
        // (a movie's or episode's sound: another of its sound tracks; a downloaded one has only its own)
        if let id = phone.currentItemID, phone.active, Offline.shared.ready(id, "audio") == nil { TrackRows(id: id, subtitles: false) }
    }

    @ViewBuilder private var tvControls: some View {
        let s = tv.status
        Section {
            Button(tv.paused ? "Play" : "Pause") { model.tvPlayPause() }
            Button("Back 30 seconds") { model.tv("back30") }
            Button("Forward 30 seconds") { model.tv("fwd30") }
            if s?.hasNext == true {
                Button("Next episode") { model.tv("next") }
            }
            if s?.ad == false && s?.hasAD == true {
                Button("Turn on audio description") { model.tv("ad") }
            }
            Button("Stop") { model.tv("stop") }
        }
        if !model.isCast, s?.playing == true, let id = s?.itemID, !id.isEmpty { TrackRows(id: id) }
        Section {
            Button("Volume down") { model.tv("voldown") }
            Button("Volume up") { model.tv("volup") }
        } header: {
            Heading("TV volume")
        }
    }

    @ViewBuilder private var bookControls: some View {
        Section {
            Button(book.paused ? "Play" : "Pause") { book.togglePause() }
                .disabled(book.preparing)
            Button("Back 30 seconds") { book.skip(-30) }
                .disabled(book.preparing)
            Button("Forward 30 seconds") { book.skip(30) }
                .disabled(book.preparing)
            // (Stop just before the chapter buttons; the bookmarks right after them)
            Button("Stop") { book.stop() }
            if !book.chapters.isEmpty {
                Button("Previous chapter") { book.previousChapter() }
                    .disabled(book.preparing)
                Button("Next chapter") { book.nextChapter() }
                    .disabled(book.preparing)
            }
            Button("Add a bookmark here") { model.addBookmark(bookID: book.bookID, at: book.currentTime()) }
                .disabled(book.preparing)
            NavigationLink("Bookmarks") { BookmarkList(bookID: book.bookID, bookTitle: book.title) }
            if !book.chapters.isEmpty {
                NavigationLink("Chapters") { ChapterList(bookID: book.bookID, bookTitle: book.title) }
            }
        }
        Section {
            Picker("Speed", selection: Binding(get: { book.speed }, set: { book.setSpeed($0) })) {
                ForEach(BookPlayer.speeds, id: \.self) { v in
                    Text(BookPlayer.speedLabel(v)).tag(v)
                }
            }
            Picker("Sleep timer", selection: Binding(get: { book.sleepChoice }, set: { book.setSleep($0) })) {
                ForEach(BookPlayer.sleepChoices, id: \.value) { c in
                    Text(c.label).tag(c.value)
                }
            }
        } header: {
            Heading("Listening")
        }
    }

    @ViewBuilder private var tvBookControls: some View {
        let s = tv.status
        Section {
            Button(tv.paused ? "Play" : "Pause") { model.tvPlayPause() }
            Button("Back 30 seconds") { model.tv("back30") }
            Button("Forward 30 seconds") { model.tv("fwd30") }
            Button("Stop") { model.tv("stop") }
            if s?.hasPrev == true {
                Button("Previous chapter") { model.tv("prev") }
            }
            if s?.hasNext == true {
                Button("Next chapter") { model.tv("next") }
            }
            if let id = s?.bookID {
                Button("Add a bookmark here") { model.addBookmark(bookID: id, at: (s?.posTicks ?? 0) / 10_000_000) }
                NavigationLink("Bookmarks") { BookmarkList(bookID: id, bookTitle: s?.title ?? "") }
            }
            if let id = s?.bookID, s?.hasPrev == true {
                NavigationLink("Chapters") { ChapterList(bookID: id, bookTitle: s?.title ?? "") }
            }
        }
        if !model.isCast {
            Section {
                Picker("Sleep timer", selection: Binding(get: { s?.sleepVal ?? "off" }, set: { model.tv("sleep:" + $0) })) {
                    ForEach(BookPlayer.sleepChoices, id: \.value) { c in
                        Text(c.label).tag(c.value)
                    }
                }
            } header: {
                Heading("Listening")
            }
        }
        Section {
            Button("Volume down") { model.tv("voldown") }
            Button("Volume up") { model.tv("volup") }
        } header: {
            Heading("TV volume")
        }
    }
}

/// AirPlay: the video (or the book) plays from this phone and goes on to the Apple TV or AirPlay TV chosen here.
struct AirPlayControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var video: VideoModel
    @ObservedObject var book: BookPlayer

    var body: some View {
        Section {
            HStack {
                Text("Choose the Apple TV or AirPlay TV")
                    .accessibilityHidden(true)
                Spacer()
                RoutePicker(tint: .label).frame(width: 44, height: 44)
                    .accessibilityLabel("AirPlay: choose the Apple TV or AirPlay TV")
            }
        } header: {
            Heading("AirPlay")
        }
        if book.active {
            Section {
                Button(book.paused ? "Play" : "Pause") { book.togglePause() }.disabled(book.preparing)
                Button("Back 30 seconds") { book.skip(-30) }.disabled(book.preparing)
                Button("Forward 30 seconds") { book.skip(30) }.disabled(book.preparing)
                Button("Stop") { book.stop() }
                if !book.chapters.isEmpty {
                    Button("Previous chapter") { book.previousChapter() }.disabled(book.preparing)
                    Button("Next chapter") { book.nextChapter() }.disabled(book.preparing)
                    NavigationLink("Chapters") { ChapterList(bookID: book.bookID, bookTitle: book.title) }
                }
            }
        } else if video.active {
            IntroRow(intro: model.intro)
            Section {
                Button(video.paused ? "Play" : "Pause") { video.playPause() }
                Button("Back 30 seconds") { video.skip(-30); model.say("Back 30 seconds.") }
                Button("Forward 30 seconds") { video.skip(30); model.say("Forward 30 seconds.") }
                Button("Stop") { video.stop(); model.showPlayer = false; model.say("Stopped.") }
            }
        }
    }
}

/// The buttons while playing together: they work the shared clock, so both phones follow.
struct TogetherControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var together: Together
    @ObservedObject var book: BookPlayer
    @ObservedObject var phone: PhonePlayer          // (getting the audio ready shows how far it's got)
    @State private var askStop = false
    @State private var askTiming = false
    @State private var clock = Date()                  // (a clock of its own: the place read again every second)

    /// The others in it, once each (a person on two devices is one).
    private var tgOthers: [TogetherPerson] {
        var seen = Set<String>()
        return (together.room?.people ?? []).filter { p in
            guard p.me != true, p.owner != true, let w = p.who, !w.isEmpty, !seen.contains(w) else { return false }
            seen.insert(w); return true
        }
    }

    var body: some View {
        // read top to bottom: what it is, the chapter, where it is, the time left
        let _ = clock
        let pl = together.place
        PlayHeader(title: together.room?.title ?? "Playing together",
                   chapter: together.isBook ? book.chapterSentence(pl.pos) : nil,
                   status: PlayHeader.status(together.stateSentence, pl.pos, pl.total),
                   left: pl.total > 0 ? PlayHeader.left(pl.pos, pl.total, paused: together.paused) : nil,
                   value: placeText(pl.pos, pl.total),
                   move: { by in together.command(by < 0 ? "back30" : "fwd30") })
            .onReceive(PlayHeader.everySecond) { clock = $0 }
        // then the buttons
        IntroRow(intro: model.intro)
        Section {
            Button(together.paused ? "Play" : "Pause") { together.command("playpause") }
            Button("Back 30 seconds") { together.command("back30") }
            Button("Forward 30 seconds") { together.command("fwd30") }
            // Stop: whoever controls it is asked - just them, or everyone; anyone else stops just themselves (a book:
            // just before the chapter buttons, the bookmarks right after them)
            Button("Stop") { if together.canControl { askStop = true } else { together.leave(quiet: false) } }
                .confirmationDialog("Stop for just you, or for everyone?", isPresented: $askStop, titleVisibility: .visible) {
                    Button("Just me - the others carry on") { together.leave(quiet: false) }
                    Button("Everyone", role: .destructive) { together.stopAll() }
                    Button("Cancel", role: .cancel) {}
                }
            if together.isBook && !book.chapters.isEmpty {
                Button("Previous chapter") { together.command("prev") }
                Button("Next chapter") { together.command("next") }
            }
            if together.isBook && book.ready {
                Button("Add a bookmark here") { model.addBookmark(bookID: book.bookID, at: book.currentTime()) }
                NavigationLink("Bookmarks") { BookmarkList(bookID: book.bookID, bookTitle: book.title) }
            }
            if together.isBook && !book.chapters.isEmpty {
                NavigationLink("Chapters") { ChapterList(bookID: book.bookID, bookTitle: book.title) }
            }
            if together.hasNextEpisode {
                Button("Next episode") { together.command("next") }
            }
        }
        Section {
            // who's in it, and what each phone is doing
            ForEach(Array((together.room?.people ?? []).enumerated()), id: \.offset) { _, p in
                Text("\(p.me == true ? "You" : p.name)\(p.owner == true ? " (controls it)" : p.control == true ? " (can control it)" : ""): \(p.stateText ?? p.state ?? "")")
            }
            if !together.canControl, let o = together.room?.owner, !o.isEmpty {
                Text("\(o) controls it - your Pause pauses just you.")
            }
            Button("Invite people") { Task { await together.inviteOpen() } }
            // the one who controls it: let someone else control it too (this time, or always), or stop letting them
            if together.room?.isOwner == true {
                ForEach(tgOthers, id: \.self) { p in
                    if p.control == true {
                        Button("Stop letting \(p.name) control it") { together.allow(p.who ?? "", allow: false, always: false) }
                    } else {
                        Button("Let \(p.name) control it") { together.allow(p.who ?? "", allow: true, always: false) }
                        Button("Always let \(p.name) control it") { together.allow(p.who ?? "", allow: true, always: true) }
                    }
                }
            }
            // playing together with a TV: this phone a little earlier or later, by ear
            if let tv = together.tvName {
                Button("This phone's timing with \(tv): \(Together.offLabel(together.phoneOff(tv)))") { askTiming = true }
                    .confirmationDialog("This phone with \(tv)", isPresented: $askTiming, titleVisibility: .visible) {
                        Button("Earlier by half a second") { together.nudge(0.5) }
                        Button("Earlier by 0.1 s") { together.nudge(0.1) }
                        Button("Later by 0.1 s") { together.nudge(-0.1) }
                        Button("Later by half a second") { together.nudge(-0.5) }
                        Button("Back to as it was") { together.nudge(nil) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Now: \(Together.offLabel(together.phoneOff(tv))). Each choice is heard at once.")
                    }
            }
        } header: {
            Heading("Playing together")
        }
        if together.isBook {
            Section {
                Picker("Speed", selection: Binding(get: { together.room?.rate ?? 1 }, set: { together.setSpeed($0) })) {
                    ForEach(BookPlayer.speeds, id: \.self) { v in
                        Text(BookPlayer.speedLabel(v)).tag(v)
                    }
                }
            } header: {
                Heading("Listening")
            }
        }
    }
}

/// Control only: what a partner (or her own TV) plays - the same Now playing as if it played here, with the buttons going
/// to the other device.
struct RemoteControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var together: Together
    @State private var clock = Date()

    var body: some View {
        let _ = clock
        let r = together.remote
        let book = together.remoteIsBook
        let pos = together.remotePos, len = r?.runtime ?? 0
        let paused = r?.playing != true
        PlayHeader(title: (r?.title ?? "") + (together.remoteAuthor.isEmpty ? "" : ", by \(together.remoteAuthor)"),
                   chapter: book ? together.remoteChapter(pos) : nil,
                   status: PlayHeader.status(r?.status ?? "", pos, len) + " On \(r?.on ?? "the other device"), controlled from here.",
                   left: len > 0 ? PlayHeader.left(pos, len, paused: paused) : nil,
                   value: placeText(pos, len),
                   move: { by in together.remoteSkip(by, quiet: true) })
            .onReceive(PlayHeader.everySecond) { clock = $0 }
        Section {
            Button(paused ? "Play" : "Pause") { together.remotePlayPause() }
            Button("Back 30 seconds") { together.remoteSkip(-30) }
            Button("Forward 30 seconds") { together.remoteSkip(30) }
            Button("Stop") { together.remoteDo("stop") }
            if r?.hasPrev == true { Button("Previous chapter") { together.remoteDo("prev") } }
            if r?.hasNext == true { Button(book ? "Next chapter" : "Next episode") { together.remoteDo("next") } }
            if book, let id = r?.item {
                Button("Add a bookmark here") { model.addBookmark(bookID: id, at: together.remotePos) }
                NavigationLink("Bookmarks") { BookmarkList(bookID: id, bookTitle: r?.title ?? "") }
                if !together.remoteChapters.isEmpty { NavigationLink("Chapters") { ChapterList(bookID: id, bookTitle: r?.title ?? "") } }
            }
        }
        if book {
            Section {
                Picker("Speed", selection: Binding(get: { r?.rate ?? 1 }, set: { v in together.remoteDo("rate", ["rate": String(v)], done: v == 1 ? "Normal speed." : "Speed \(BookPlayer.number(v)) times.") })) {
                    ForEach(BookPlayer.speeds, id: \.self) { v in
                        Text(BookPlayer.speedLabel(v)).tag(v)
                    }
                }
            } header: {
                Heading("Listening")
            }
        }
        Section {
            Button(book ? "Join to listen" : "Join") { together.remoteJoin() }
            Button("Done controlling") { together.remoteClose() }
        }
    }
}

/// What's playing, read top to bottom: its name, the chapter, how it's going and where it is (swipe up or down: 30
/// seconds back or forward), and the time left.
struct PlayHeader: View {
    let title: String
    let chapter: String?
    let status: String
    let left: String?
    let value: String
    let move: (Double) -> Void

    var body: some View {
        Section {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let c = chapter, !c.isEmpty { Text(c) }
            Text(status)          // (to the second, not read out each time - Play, Pause and skips say where it is)
                .accessibilityValue(value)
                .accessibilityAdjustableAction { d in
                    switch d {
                    case .increment: move(30)
                    case .decrement: move(-30)
                    @unknown default: break
                    }
                }
            if let l = left, !l.isEmpty { Text(l) }
        }
    }

    /// one clock for the Now playing screens (not a new one each time a screen is drawn)
    static let everySecond = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// "Playing. 1 hour 5 minutes 12 seconds in, of 25 hours."
    static func status(_ state: String, _ pos: Double, _ total: Double) -> String {
        var s = state + " " + Speak.exact(pos) + " in"
        if total > 0 { s += ", of " + Speak.duration(total) }
        return s + "."
    }

    /// "Time left: 23 hours 55 minutes. Ends at 3:40 PM."
    static func left(_ pos: Double, _ total: Double, paused: Bool) -> String? {
        guard total > 0 else { return nil }
        let l = max(0, total - pos)
        return "Time left: \(Speak.exact(l))." + (paused ? "" : " Ends at \(Speak.clock(Date().addingTimeInterval(l))).")
    }
}

/// What happened while playing together, newest first.
struct TogetherEvents: View {
    @ObservedObject var together: Together
    var body: some View {
        List {
            ForEach(Array((together.room?.events ?? []).reversed().enumerated()), id: \.offset) { _, e in
                Text(e.text + " (" + TogetherEvents.ago(e.ago ?? 0) + ")")
            }
        }
        .navigationTitle("What happened")
    }
    static func ago(_ s: Int) -> String { s < 45 ? "just now" : s < 3600 ? "\(s / 60) min ago" : "\(s / 3600) h ago" }
}

/// Who to invite: only people who can sign in to the player.
struct InvitePicker: View {
    @ObservedObject var together: Together
    @State private var picked = Set<String>()
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(together.inviting ?? []) { p in
                        Button {
                            if picked.contains(p.name) { picked.remove(p.name) } else { picked.insert(p.name) }
                        } label: {
                            HStack {
                                Image(systemName: picked.contains(p.name) ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                                VStack(alignment: .leading) {
                                    Text(p.name).bold()
                                    Text((p.online == true ? "Using the app now" : "Not using the app right now") +
                                         (p.notify == true ? " - gets a phone notification" : "")).font(.footnote)
                                }
                            }
                        }
                        .accessibilityAddTraits(picked.contains(p.name) ? .isSelected : [])
                    }
                } footer: {
                    Text("They see an invitation in AD Player (and a phone notification when one is set up). Only people who can sign in to the player are listed.")
                }
            }
            .navigationTitle("Invite people")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { together.inviting = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Invite") { together.inviteSend(Array(picked)) }.disabled(picked.isEmpty) }
            }
        }
    }
}

// MARK: - Audiobooks

struct BookRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var offline = Offline.shared
    let item: BookItem
    @State private var showChapters = false
    @State private var showMarks = false
    @State private var showAbout = false
    @State private var delGo = false
    @State private var finishedNow: Bool?

    private var canStartOver: Bool { item.canResume || item.finished == true }
    private var hasChapters: Bool { (item.chapters ?? 0) > 1 }

    /// What VoiceOver reads for the row: the book, and whether it's on the phone.
    private var rowLabel: String {
        guard let s = offline.find(item.id, "book") else { return item.spoken }
        switch s.state {
        case "done": return item.spoken + ", downloaded"
        case "failed": return item.spoken + ", didn't download"
        default: return item.spoken + ", downloading"
        }
    }

    var body: some View {
        switch item.type {
        case "BookSeries":
            NavigationLink(item.spoken) {
                BookListView(kind: "books_inseries", parent: item.id, title: item.label)
            }
        case "BookAuthor":
            NavigationLink(item.spoken) {
                BookListView(kind: "books_byauthor", parent: item.id, title: item.label)
            }
        case "Chapter":
            Button(item.spoken) {
                model.playBook(id: item.book ?? "", label: item.bookTitle ?? "", resume: false, at: item.start ?? 0)
            }
        default:
            // one VoiceOver stop: the row plays it (or opens its About page); its chosen actions are VoiceOver actions
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    if model.opensAbout("books") { showAbout = true } else { model.playBook(id: item.id, label: item.label, resume: true) }
                } label: {
                    Text(item.spoken)
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(rowLabel)
                .accessibilityHint(model.opensAbout("books") ? "Opens what it's about." : item.canResume ? "Plays from where you left off." : "Plays it.")
                .rowActs(acts)
                RowActButtons(acts: acts)
            }
            .sheet(isPresented: $showChapters) {
                NavigationStack {
                    ChapterList(bookID: item.id, bookTitle: item.label)
                        .accessibilityAction(.escape) { showChapters = false }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showChapters = false }
                            }
                        }
                }
                .environmentObject(model)
            }
            .sheet(isPresented: $showMarks) {
                AboutSheet(shown: $showMarks) { BookmarkList(bookID: item.id, bookTitle: item.label) }
            }
            .sheet(isPresented: $showAbout) {
                AboutSheet(shown: $showAbout) { BookAboutView(item: item) }
            }
            .modifier(DeleteFlow(kind: "book", id: item.id, go: $delGo, leaveAfter: false))
        }
    }

    private var finished: Bool { finishedNow ?? (item.finished ?? false) }

    /// The row's actions: only those chosen in Settings (Titles in lists), in that order.
    private var acts: [RowAct] {
        model.listActs("books").compactMap { a -> RowAct? in
            switch a {
            case "about": return RowAct(id: a, label: "About it") { showAbout = true }
            case "together": return RowAct(id: a, label: "Play together") { playTogether() }
            case "over": return canStartOver ? RowAct(id: a, label: "Start over") { startOver() } : nil
            case "chapters": return hasChapters ? RowAct(id: a, label: "Chapters") { showChapters = true } : nil
            case "bookmarks": return RowAct(id: a, label: "Bookmarks") { showMarks = true }
            case "download": return RowAct(id: a, label: DownloadButton.text(offline, offline.find(item.id, "book"))) { download() }
            case "finished":
                guard let d = item.duration, d > 0 else { return nil }
                return RowAct(id: a, label: finished ? "Mark as not finished" : "Mark as finished") {
                    let now = !finished
                    Task { if await model.bookFinished(id: item.id, duration: d, now) { finishedNow = now } }
                }
            case "delete": return model.mayDelete("book") ? RowAct(id: a, label: "Delete…") { delGo = true } : nil
            default: return nil
            }
        }
    }

    private func playTogether() { model.playBook(id: item.id, label: item.label, resume: true, together: true) }
    private func startOver() { model.playBook(id: item.id, label: item.label, resume: false, at: 0) }
    private func download() {
        DownloadButton.press(offline, id: item.id, kind: "book", label: item.label) {
            offline.downloadBook(id: item.id, label: item.label)
        }
    }
}

struct BookListView: View {
    @EnvironmentObject var model: AppModel
    let kind: String
    let parent: String?
    let title: String
    @State private var items: [BookItem] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var loadedAt: Date?

    var body: some View {
        List {
            if loading && items.isEmpty {
                Text("Loading…")
            } else if let problem = problem {
                Text(problem)
            } else if items.isEmpty {
                Text("Nothing here.")
            }
            // an opened series or author: Delete (the whole of it) is here, not on the lists
            if (kind == "books_inseries" || kind == "books_byauthor"), let p = parent, model.mayDelete("book") {
                Section { DeleteButton(kind: kind == "books_inseries" ? "book_series" : "book_author", id: p) }
            }
            ForEach(items) { item in
                BookRow(item: item)
            }
        }
        .navigationTitle(title)
        .homeBar()
        // once when it opens; back from a deeper list it's only fetched again after 5 minutes (or pull to refresh)
        .task { if loadedAt.map({ Date().timeIntervalSince($0) > 300 }) ?? true { await load() } }
        .refreshable { await load() }
        .onChange(of: model.deletedGen) { _ in Task { await load() } }
    }

    private func load() async {
        loading = true
        do {
            items = try await model.bookList(kind: kind, parent: parent)
            problem = nil
            loadedAt = Date()
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
            loadedAt = nil
        }
        loading = false
    }
}

/// A book's chapters; choosing one plays the book from there and goes back.
/// Her bookmarks in a book: each one plays from there; Rename and Remove are VoiceOver actions (swipe up or down),
/// or a swipe left on the row.
struct BookmarkList: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: String
    let bookTitle: String
    @State private var items: [BookmarkEntry] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var renaming: BookmarkEntry?
    @State private var newName = ""

    var body: some View {
        List {
            if loading && items.isEmpty {
                Text("Loading…")
            } else if let problem = problem {
                Text(problem)
            } else if items.isEmpty {
                Text("No bookmarks in this book yet. While it plays, Add a bookmark here keeps the place.")
            }
            ForEach(items) { b in
                Button(b.spoken) {
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        model.playBook(id: bookID, label: bookTitle, resume: false, at: b.time)
                    }
                }
                .accessibilityAction(named: "Rename") { newName = b.title; renaming = b }
                .accessibilityAction(named: "Remove") { remove(b) }
                .swipeActions {
                    Button("Remove", role: .destructive) { remove(b) }
                    Button("Rename") { newName = b.title; renaming = b }
                }
            }
        }
        .navigationTitle(bookTitle.isEmpty ? "Bookmarks" : "\(bookTitle) bookmarks")
        .task { await load() }
        .alert("Rename the bookmark", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let b = renaming { change(b, "rename", newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func remove(_ b: BookmarkEntry) { change(b, "remove", "") }

    private func change(_ b: BookmarkEntry, _ action: String, _ title: String) {
        Task {
            do { items = try await model.changeBookmark(bookID, action, time: b.time, title: title) }
            catch { model.say(error.localizedDescription) }
        }
    }

    private func load() async {
        loading = true
        do {
            items = try await model.bookmarks(bookID)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        loading = false
    }
}

struct ChapterList: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: String
    let bookTitle: String
    @State private var items: [BookItem] = []
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        List {
            if loading && items.isEmpty {
                Text("Loading…")
            } else if let problem = problem {
                Text(problem)
            } else if items.isEmpty {
                Text("This book has no chapters.")
            }
            ForEach(items) { item in
                Button(item.spoken) {
                    let label = item.bookTitle ?? bookTitle
                    let at = item.start ?? 0
                    dismiss()
                    // after the list has closed, so the player screen can open
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        model.playBook(id: bookID, label: label, resume: false, at: at)
                    }
                }
            }
        }
        .navigationTitle(bookTitle.isEmpty ? "Chapters" : "\(bookTitle) chapters")
        .task { await load() }
    }

    private func load() async {
        loading = true
        do {
            items = try await model.bookList(kind: "books_chapters", parent: bookID)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        loading = false
    }
}

struct BookSearchView: View {
    @EnvironmentObject var model: AppModel
    var initial = ""
    @State private var text = ""
    @State private var items: [BookItem] = []
    @State private var note = "Type a title, author, narrator or series, then press Search."
    @FocusState private var focused: Bool

    var body: some View {
        List {
            Section {
                TextField("Search audiobooks", text: $text)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { run() }
                Button("Search") { run() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: {
                Text(note)
            }
            if !items.isEmpty {
                Section {
                    ForEach(items) { item in
                        BookRow(item: item)
                    }
                } header: {
                    Heading("Found")
                }
            }
        }
        .navigationTitle("Search audiobooks")
        .homeBar()
        .onAppear { if !initial.isEmpty && text.isEmpty { text = initial; run() } else if initial.isEmpty { focused = true } }
    }

    private func run() {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        focused = false
        note = "Searching…"
        Task {
            do {
                items = try await model.bookList(kind: "books_search", query: q)
                note = items.isEmpty ? "Nothing found for \(q)." : "\(items.count) found."
            } catch {
                items = []
                note = error.localizedDescription
            }
            model.announce(note)
        }
    }
}

// MARK: - Play together partners

/// "Ann asks you to be play together partners for …" with Say yes / No, at the top of Home.
struct PartnerAsksSection: View {
    @ObservedObject var together: Together

    var body: some View {
        if !together.partnerAsks.isEmpty {
            Section {
                ForEach(together.partnerAsks) { p in
                    Text("\(p.partner) asks you to be play together partners for \(p.title): whenever either of you plays it, the other can join.")
                    Button("Say yes to \(p.partner)") { Task { await together.partnerAnswer(p, yes: true) } }
                    Button("No") { Task { await together.partnerAnswer(p, yes: false) } }
                        .accessibilityLabel("No: \(p.partner), \(p.title)")
                }
            } header: {
                Heading("Play together partners")
            }
        }
    }
}

/// A show's, film's or book's play together partners: whenever either plays it, the other is told and can join, in step.
/// One asks, it starts when the other says yes; each chooses "Keep me updated" (their place follows the other's, whoever
/// is further on, playing together or not).
struct PartnerView: View {
    @EnvironmentObject var model: AppModel
    let kind: String
    let key: String
    let title: String
    @State private var partners: [Partner] = []
    @State private var people: [Person]?
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                Text("Whenever you or your partner plays \(title), the other is told and can join, in step.")
                if !loaded { Text("Loading…") }
            }
            ForEach(partners) { p in
                Section {
                    if p.askedMe == true {
                        Text("\(p.partner) asks you to be partners.")
                        Button("Say yes to \(p.partner)") { send("api/play/partners/answer", ["id": p.id, "yes": "1"]) }
                        Button("No") { send("api/play/partners/answer", ["id": p.id, "yes": "0"]) }
                    } else if p.on == true {
                        Text("\(p.partner) is your partner." + (p.partnerKeepsUpdated == true ? " \(p.partner)'s place follows yours." : ""))
                        Toggle(isOn: Binding(get: { p.keepUpdated == true },
                                             set: { v in send("api/play/partners/follow", ["id": p.id, "on": v ? "1" : "0"]) })) {
                            VStack(alignment: .leading) {
                                Text("Keep me updated")
                                Text("Your place follows \(p.partner)'s, whoever is further on.").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if kind == "book", p.keepUpdated == true, let saves = p.savePlace {
                            Toggle(isOn: Binding(get: { saves },
                                                 set: { v in send("api/play/partners/save_place", ["id": p.id, "on": v ? "1" : "0"]) })) {
                                VStack(alignment: .leading) {
                                    Text("Save my place first")
                                    Text("Before your place is moved up, where you were is kept as a bookmark.").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("Stop being partners") { send("api/play/partners/end", ["id": p.id]) }
                    } else {
                        Text("Asked \(p.partner) - waiting for them to say yes.")
                        Button("Cancel asking") { send("api/play/partners/end", ["id": p.id]) }
                    }
                } header: {
                    Heading(p.partner)
                }
            }
            Section {
                if let ps = people {
                    let have = Set(partners.map { $0.partner.lowercased() })
                    let left = ps.filter { !have.contains($0.name.lowercased()) }
                    if left.isEmpty { Text("There's nobody else to ask.") }
                    ForEach(left) { person in
                        Button("Ask \(person.name)") {
                            people = nil
                            send("api/play/partners/ask", ["kind": kind, "key": key, "title": title, "who": person.name])
                        }
                    }
                } else {
                    Button(partners.isEmpty ? "Ask someone to be your partner" : "Ask someone else") {
                        Task { people = (try? await model.api?.get("api/play/people", as: PeopleResponse.self))?.people ?? [] }
                    }
                }
            }
        }
        .navigationTitle("Play together partners")
        .task { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        if let r = try? await api.get("api/play/partners", ["kind": kind, "key": key], as: PartnersResponse.self) { partners = r.partners }
        loaded = true
    }

    private func send(_ path: String, _ form: [String: String]) {
        Task {
            guard let api = model.api else { return }
            do {
                let r = try await api.post(path, form, as: MessageResponse.self)
                model.announce(r.message)
            } catch {
                model.announce(error.localizedDescription)
            }
            await load()
            await model.together.pollPartnerAsks()
        }
    }
}
