import SwiftUI

// MARK: - History and Stats (from the PC 2.80.0)

struct HistoryResponse: Decodable {
    let days: [HDay]
    let more: Bool?
    let before: String?
}

struct HDay: Decodable, Identifiable {
    let day: String
    let label: String
    let total: String?
    let items: [HItem]
    var id: String { day }
}

struct HItem: Decodable {
    let title: String
    let what: String?
    let line: String?
    let sessions: [HSess]?
}

struct HSess: Decodable {
    let text: String
}

struct StatsResponse: Decodable {
    let range: String?
    let label: String
    let total: String?
    let prev: String?
    let next: String?
    let books: SPart?
    let films: SPart?
    let tv: SPart?
    let together: [STog]?
    let chart: [SBar]?
    let highlights: [String]?
}

struct SPart: Decodable {
    let line: String?
    let top: [STop]?
}

struct STop: Decodable {
    let title: String
    let line: String?
}

struct STog: Decodable {
    let with: String
    let line: String?
}

struct SBar: Decodable {
    let label: String
    let books: Double
    let films: Double
    let tv: Double
}

/// What you played, a day at a time (newest first): each title once with its time that day; open it for when, how
/// long, on which device and who with.
struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var days: [HDay] = []
    @State private var before = ""
    @State private var more = false
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        List {
            if !error.isEmpty { Text(error) }
            if loading && days.isEmpty { Text("Loading…") }
            if !loading && days.isEmpty && error.isEmpty { Text("Nothing played yet.") }
            ForEach(days) { day in
                Section {
                    ForEach(Array(day.items.enumerated()), id: \.offset) { _, it in
                        DisclosureGroup {
                            ForEach(Array((it.sessions ?? []).enumerated()), id: \.offset) { _, s in
                                Text(s.text)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.title).bold()
                                Text("\(it.what ?? ""): \(it.line ?? "")").foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Heading(day.label + ((day.total ?? "").isEmpty ? "" : " - \(day.total!)"))
                }
            }
            if more {
                Button(loading ? "Loading…" : "Earlier days") { Task { await load(fresh: false) } }
                    .disabled(loading)
            }
        }
        .navigationTitle("History")
        .task { await load(fresh: true) }
        .refreshable { await load(fresh: true) }
    }

    private func load(fresh: Bool) async {
        guard let api = model.api else { return }
        loading = true
        var q: [String: String?] = ["days": "14"]
        if !fresh && !before.isEmpty { q["before"] = before }
        do {
            let d = try await api.get("api/play/history", q, as: HistoryResponse.self)
            days = fresh ? d.days : days + d.days
            before = d.before ?? ""
            more = d.more ?? false
            error = ""
        } catch {
            self.error = "Couldn't get the history."
        }
        loading = false
    }
}

/// A week, a month or a year (and the ones before): the time played with a chart, books, films and TV with the most
/// played, played together, and highlights.
struct StatsView: View {
    @EnvironmentObject var model: AppModel
    @State private var range = "month"
    @State private var at = ""
    @State private var d: StatsResponse?
    @State private var error = ""

    var body: some View {
        List {
            Section {
                Picker("Stats for", selection: $range) {
                    Text("Week").tag("week")
                    Text("Month").tag("month")
                    Text("Year").tag("year")
                }
                .pickerStyle(.segmented)
                .onChange(of: range) { _, _ in at = ""; Task { await load() } }
                if let x = d {
                    HStack {
                        Button("‹ Before") { at = x.prev ?? ""; Task { await load() } }
                            .accessibilityLabel("Before")
                            .buttonStyle(.bordered)
                        Spacer()
                        if !(x.next ?? "").isEmpty {
                            Button("After ›") { at = x.next ?? ""; Task { await load() } }
                                .accessibilityLabel("After")
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            if !error.isEmpty { Text(error) }
            if let x = d {
                Section {
                    StatsChart(bars: x.chart ?? [], range: range)
                } header: {
                    Heading("\(x.label) - \(x.total ?? "") played")
                }
                part("Books", x.books)
                part("Films", x.films)
                part("TV shows", x.tv)
                if let t = x.together, !t.isEmpty {
                    Section {
                        ForEach(Array(t.enumerated()), id: \.offset) { _, y in Text("With \(y.with): \(y.line ?? "")") }
                    } header: { Heading("Played together") }
                }
                if let h = x.highlights, !h.isEmpty {
                    Section {
                        ForEach(Array(h.enumerated()), id: \.offset) { _, y in Text(y) }
                    } header: { Heading("Highlights") }
                }
            } else if error.isEmpty {
                Text("Loading…")
            }
        }
        .navigationTitle("Stats")
        .task { await load() }
    }

    @ViewBuilder private func part(_ name: String, _ p: SPart?) -> some View {
        Section {
            ForEach(Array((p?.top ?? []).enumerated()), id: \.offset) { i, t in
                Text("\(i + 1). \(t.title) - \(t.line ?? "")")
            }
        } header: {
            Heading("\(name): \((p?.line ?? "").isEmpty ? "None" : p!.line!)")
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        var q: [String: String?] = ["range": range]
        if !at.isEmpty { q["at"] = at }
        do {
            d = try await api.get("api/play/stats", q, as: StatsResponse.self)
            error = ""
        } catch {
            self.error = "Couldn't get the stats."
        }
    }
}

/// Bars for each day (each month in a year): books, films and TV in their colours; each read out as its times.
struct StatsChart: View {
    let bars: [SBar]
    let range: String

    private func fm(_ m: Double) -> String {
        let t = Int(m.rounded())
        return t >= 60 ? "\(t / 60) h" + (t % 60 > 0 ? " \(t % 60) m" : "") : "\(t) m"
    }

    var body: some View {
        let mx = max(1, bars.map { $0.books + $0.films + $0.tv }.max() ?? 1)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, b in
                    let parts = [b.books > 0 ? "books \(fm(b.books))" : nil, b.films > 0 ? "films \(fm(b.films))" : nil, b.tv > 0 ? "TV \(fm(b.tv))" : nil].compactMap { $0 }
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        if b.tv > 0 { Rectangle().fill(Color.green).frame(height: 140 * b.tv / mx) }
                        if b.films > 0 { Rectangle().fill(Color.orange).frame(height: 140 * b.films / mx) }
                        if b.books > 0 { Rectangle().fill(Color.cyan).frame(height: 140 * b.books / mx) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: 140)
                    .accessibilityElement()
                    .accessibilityLabel("\(b.label): " + (parts.isEmpty ? "nothing" : parts.joined(separator: ", ")))
                }
            }
            .frame(height: 140)
            HStack(spacing: 2) {
                ForEach(Array(bars.enumerated()), id: \.offset) { i, b in
                    Text(range != "month" || i % 5 == 0 ? b.label : "").font(.system(size: 9)).lineLimit(1).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                Label("Books", systemImage: "square.fill").foregroundStyle(Color.cyan)
                Label("Films", systemImage: "square.fill").foregroundStyle(Color.orange)
                Label("TV", systemImage: "square.fill").foregroundStyle(Color.green)
            }
            .font(.footnote)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
    }
}
