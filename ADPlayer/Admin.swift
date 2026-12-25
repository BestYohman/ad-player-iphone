#if os(iOS)
import SwiftUI

/// The PC app's admin as the app's own screens. The PC describes each section (/api/admin/screen: headings, lines,
/// cards with buttons, switches and choices, links to other sections) and this draws it with the app's own controls;
/// the buttons do what the admin page's do. Only for an admin (Settings on the PC, AD Player: Admins - "pc_admin" in
/// /api/play/me); the PC checks it again on every call.
struct AdminView: View {
    var body: some View { AdminScreenView(target: "admin") }
}

typealias AdminJSON = [String: Any]

private func str(_ o: AdminJSON, _ k: String) -> String { (o[k] as? String) ?? "" }
private func objs(_ o: AdminJSON, _ k: String) -> [AdminJSON] { (o[k] as? [AdminJSON]) ?? [] }
private func pairs(_ o: AdminJSON, _ k: String) -> [(String, String)] {
    ((o[k] as? [[Any]]) ?? []).compactMap { a in a.count >= 2 ? ("\(a[0])", "\(a[1])") : nil }
}

/// "history?status=failed" with param=value set (or taken out when value is empty).
private func withParam(_ target: String, _ param: String, _ value: String) -> String {
    let parts = target.split(separator: "?", maxSplits: 1).map(String.init)
    var args = (parts.count > 1 ? parts[1] : "").split(separator: "&").map(String.init).filter { !$0.isEmpty && $0.split(separator: "=").first.map(String.init) != param }
    if !value.isEmpty { args.append(param + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value)) }
    return args.isEmpty ? parts[0] : parts[0] + "?" + args.joined(separator: "&")
}

struct AdminScreenView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var target: String
    @State private var s: AdminJSON?
    @State private var problem = ""
    @State private var ask: AdminAsk?
    @State private var poke = 0
    @State private var search = ""

    struct AdminAsk: Identifiable {
        let id = UUID()
        let action: AdminJSON
        let extra: [String: String]
    }

    var body: some View {
        List {
            if let s = s {
                if !problem.isEmpty { Text(problem).foregroundColor(.orange) }
                if let sr = s["search"] as? AdminJSON {
                    HStack {
                        TextField(str(sr, "label"), text: $search).submitLabel(.search).onSubmit { go(str(sr, "param")) }
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Search") { go(str(sr, "param")) }
                    }
                }
                ForEach(Array(objs(s, "blocks").enumerated()), id: \.offset) { _, b in block(b) }
            } else {
                Text(problem.isEmpty ? "Loading…" : problem)
            }
        }
        .navigationTitle(s.map { str($0, "title") } ?? "Admin")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(target)#\(poke)") {
            while !Task.isCancelled {
                await load()
                let r = (s?["refresh"] as? NSNumber)?.intValue ?? 0
                if r <= 0 { break }
                try? await Task.sleep(nanoseconds: UInt64(r) * 1_000_000_000)
            }
        }
        .alert(item: $ask) { a in
            Alert(title: Text(str(a.action, "label")), message: Text(str(a.action, "confirm")),
                  primaryButton: .destructive(Text("Yes")) { send(a.action) }, secondaryButton: .cancel(Text("No")))
        }
    }

    private func go(_ param: String) { target = withParam(withParam(target, param, search.trimmingCharacters(in: .whitespaces)), "limit", "") }

    // MARK: talking to the PC

    private func load() async {
        guard let api = model.api else { problem = "There's no PC set up."; return }
        let parts = target.split(separator: "?", maxSplits: 1).map(String.init)
        var q: [String: String?] = ["id": parts[0]]
        if parts.count > 1 {
            for kv in parts[1].split(separator: "&") {
                let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
                if let k = p.first { q[k] = p.count > 1 ? (p[1].removingPercentEncoding ?? p[1]) : "" }
            }
        }
        do {
            let data = try await api.raw("api/admin/screen", q)
            let o = (try? JSONSerialization.jsonObject(with: data)) as? AdminJSON
            if let e = o?["error"] as? String, !e.isEmpty { problem = e }
            else if let o = o {
                problem = ""; s = o
                if let sr = o["search"] as? AdminJSON, search.isEmpty { search = str(sr, "value") }
            }
            else { problem = "The PC's app doesn't offer this yet (it needs the new version of the app on the PC)." }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// value: a field's new value (true/false, text, or a list for "checks"); nil for a button.
    private func send(_ a: AdminJSON, _ value: Any? = nil) {
        let path = String(str(a, "post").drop(while: { $0 == "/" }))
        let back = str(a, "after") == "back"
        Task {
            guard let api = model.api else { return }
            let r: (String, Bool)
            if let body = a["body"] as? AdminJSON {
                // JSON: "$value" in it is the field's value
                func fill(_ x: Any) -> Any {
                    if let t = x as? String, t == "$value" { return value ?? NSNull() }
                    if let o = x as? AdminJSON { return o.mapValues { fill($0) } }
                    if let l = x as? [Any] { return l.map { fill($0) } }
                    return x
                }
                r = await api.adminPost(path, json: fill(body))
            } else {
                var form: [String: String] = [:]
                for (k, v) in (a["form"] as? AdminJSON) ?? [:] { form[k] = "\(v)" }
                if let v = value, !str(a, "name").isEmpty {
                    if let b = v as? Bool { form[str(a, "name")] = b ? "1" : "0" }
                    else if let l = v as? [String] { form[str(a, "name")] = l.joined(separator: ",") }
                    else { form[str(a, "name")] = "\(v)" }
                }
                r = await api.adminPostForm(path, form)
            }
            model.say(r.0)
            if r.1 && back { dismiss() } else { poke += 1 }       // (this screen again straight away)
        }
    }

    private func press(_ a: AdminJSON) {
        if !str(a, "confirm").isEmpty { ask = AdminAsk(action: a, extra: [:]) } else { send(a) }
    }

    // MARK: the parts

    @ViewBuilder private func button(_ a: AdminJSON) -> some View {
        let scr = str(a, "screen")
        if !scr.isEmpty {
            NavigationLink(str(a, "label")) { AdminScreenView(target: scr) }
        } else {
            Button(role: str(a, "style") == "danger" ? .destructive : nil) { press(a) } label: {
                Text(str(a, "label")).fontWeight(str(a, "style") == "main" ? .semibold : .regular)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(str(a, "a11y").isEmpty ? str(a, "label") : str(a, "a11y"))
        }
    }

    private func color(_ style: String) -> Color {
        switch style {
        case "sub", "mono": return .secondary
        case "warn": return .orange
        case "bad": return .red
        case "ok": return .green
        default: return .primary
        }
    }

    @ViewBuilder private func field(_ f: AdminJSON) -> some View {
        switch str(f, "kind") {
        case "bool":
            Toggle(str(f, "label"), isOn: Binding(get: { (f["value"] as? Bool) ?? false }, set: { send(f, $0) }))
        case "choice":
            Picker(str(f, "label"), selection: Binding(get: { "\(f["value"] ?? "")" }, set: { send(f, $0) })) {
                ForEach(pairs(f, "options"), id: \.0) { o in Text(o.1).tag(o.0) }
            }
        case "text":
            AdminTextField(label: str(f, "label"), value: str(f, "value"), secret: (f["secret"] as? Bool) ?? false,
                           number: (f["number"] as? Bool) ?? false) { send(f, $0) }
        case "checks":
            let cur = (f["value"] as? [String]) ?? []
            VStack(alignment: .leading) {
                Text(str(f, "label")).font(.subheadline).foregroundColor(.secondary)
                ForEach(pairs(f, "options"), id: \.0) { o in
                    let on = cur.contains { $0.caseInsensitiveCompare(o.0) == .orderedSame }
                    Toggle(o.1, isOn: Binding(get: { on }, set: { now in
                        send(f, now ? cur + [o.0] : cur.filter { $0.caseInsensitiveCompare(o.0) != .orderedSame })
                    }))
                }
            }
        default:
            EmptyView()
        }
        if !str(f, "help").isEmpty { Text(str(f, "help")).font(.footnote).foregroundColor(.secondary) }
    }

    @ViewBuilder private func block(_ b: AdminJSON) -> some View {
        switch str(b, "t") {
        case "h":
            Text(str(b, "text")).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
        case "p":
            Text(str(b, "text"))
                .font(str(b, "style") == "mono" ? .system(.footnote, design: .monospaced) : .body)
                .foregroundColor(color(str(b, "style")))
        case "progress":
            ProgressView(value: (b["value"] as? NSNumber)?.doubleValue ?? 0).accessibilityLabel(str(b, "label"))
        case "nav":
            NavigationLink { AdminScreenView(target: str(b, "screen")) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(str(b, "title")).font(.headline)
                    if !str(b, "sub").isEmpty { Text(str(b, "sub")).font(.subheadline).foregroundColor(.secondary) }
                }
            }
        case "item":
            VStack(alignment: .leading, spacing: 6) {
                Text(str(b, "title")).font(.headline)
                ForEach(Array(((b["lines"] as? [String]) ?? []).enumerated()), id: \.offset) { _, l in
                    Text(l).font(.subheadline).foregroundColor(.secondary)
                }
                if !str(b, "status").isEmpty { Text(str(b, "status")).foregroundColor(color(str(b, "style").isEmpty ? "ok" : str(b, "style"))) }
                ForEach(Array(objs(b, "fields").enumerated()), id: \.offset) { _, f in field(f) }
                let acts = objs(b, "actions")
                if !acts.isEmpty {
                    ButtonRow { ForEach(Array(acts.enumerated()), id: \.offset) { _, a in button(a) } }
                }
            }
            .padding(.vertical, 4)
        case "actions":
            ButtonRow { ForEach(Array(objs(b, "actions").enumerated()), id: \.offset) { _, a in button(a) } }
        case "field":
            field(b)
        case "upload":
            AdminUploadView(label: str(b, "label"), post: str(b, "post"),
                            form: ((b["form"] as? AdminJSON) ?? [:]).mapValues { "\($0)" },
                            one: (b["one"] as? Bool) ?? false) { poke += 1 }
        case "chips":
            Picker(str(b, "label"), selection: Binding(get: { str(b, "value") },
                                                       set: { target = withParam(withParam(target, str(b, "param"), $0), "limit", "") })) {
                ForEach(pairs(b, "options"), id: \.0) { o in Text(o.1).tag(o.0) }
            }
        case "more":
            Button(str(b, "label")) { target = withParam(target, str(b, "param"), str(b, "value")) }
        default:
            EmptyView()
        }
    }
}
/// A text box in an admin screen, saved with its own button.
struct AdminTextField: View {
    let label: String
    let value: String
    let secret: Bool
    let number: Bool
    let save: (String) -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading) {
            if secret { SecureField(label, text: $text) } else {
                TextField(label, text: $text).keyboardType(number ? .decimalPad : .default)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button("Save") { save(text.trimmingCharacters(in: .whitespaces)) }.buttonStyle(.bordered)
                .accessibilityLabel("Save \(label)")
        }
        .onAppear { text = value }
    }
}
#endif
