#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

/// Files sent from the phone to an admin screen ("upload" in what the PC sends), in pieces: one that doesn't arrive is
/// sent again, so a described video of many GB gets there over a poor connection too.
@MainActor final class AdminUpload: ObservableObject {
    static let shared = AdminUpload()
    @Published private(set) var text = ""
    @Published private(set) var part = 0.0
    @Published private(set) var busy = false
    private var job: Task<Void, Never>?
    private let piece = 6 * 1024 * 1024

    func stop() { job?.cancel() }

    func start(_ files: [URL], api: API, post: String, form: [String: String], done: @escaping (String) -> Void) {
        if busy || files.isEmpty { return }
        busy = true
        UIApplication.shared.isIdleTimerDisabled = true                  // (the screen going dark would stop it)
        job = Task {
            var bad: [String] = []
            for (n, f) in files.enumerated() where !Task.isCancelled {
                let e = await one(f, api, post, form, files.count > 1 ? ", \(n + 1) of \(files.count)" : "")
                if !e.isEmpty { bad.append(e) }
            }
            text = Task.isCancelled ? "Stopped." : (bad.count < files.count ? "Sent. " : "") + bad.joined(separator: " ")
            busy = false
            UIApplication.shared.isIdleTimerDisabled = false
            done(text)
        }
    }

    /// "" when it arrived, else what went wrong.
    private func one(_ f: URL, _ api: API, _ post: String, _ form: [String: String], _ which: String) async -> String {
        let name = f.lastPathComponent
        text = "Sending \(name)\(which)."; part = 0
        let mine = f.startAccessingSecurityScopedResource()
        defer { if mine { f.stopAccessingSecurityScopedResource() } }
        guard let h = try? FileHandle(forReadingFrom: f), let size = try? h.seekToEnd() else { return "\(name) couldn't be read." }
        defer { try? h.close() }
        let up = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let path = String(post.drop(while: { $0 == "/" }))
        var at: UInt64 = 0, tries = 0
        while !Task.isCancelled {
            let from = at, count = piece
            let body: Data? = await Task.detached(priority: .utility) {
                guard (try? h.seek(toOffset: from)) != nil else { return nil }
                return from >= size ? Data() : try? h.read(upToCount: count)
            }.value
            guard let body else { return "\(name) couldn't be read." }
            let last = at + UInt64(body.count) >= size
            let args = form.map { ($0.key, $0.value) } + [("up", up), ("name", name), ("size", "\(size)"), ("at", "\(at)")] + (last ? [("last", "1")] : [])
            guard let d = await api.adminPiece(path, args, body) else {
                tries += 1
                if tries > 6 { return "\(name) couldn't be sent: the PC couldn't be reached." }
                try? await Task.sleep(nanoseconds: UInt64(tries) * 2_000_000_000)
                continue
            }
            if let e = d["error"] as? String, !e.isEmpty { return "\(name): \(e)" }
            if d["ok"] as? Bool == true { return "" }
            guard let have = (d["have"] as? NSNumber)?.uint64Value else { return "\(name) couldn't be sent." }
            // (not what was just sent: a piece whose answer was lost, or the PC started again - on from what it has)
            tries = have == at + UInt64(body.count) ? 0 : tries + 1
            if tries > 6 { return "\(name) couldn't be sent." }
            at = have
            part = size > 0 ? min(1, Double(at) / Double(size)) : 0
        }
        return ""
    }
}

/// The "upload" part of an admin screen.
struct AdminUploadView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var up = AdminUpload.shared
    let label: String
    let post: String
    let form: [String: String]
    let one: Bool
    let after: () -> Void
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if up.busy {
                Text(up.text + " Keep the app open until it is sent.")
                ProgressView(value: up.part).accessibilityLabel("Sent")
                Button("Stop sending") { up.stop() }.buttonStyle(.bordered)
            } else {
                Button(label) { picking = true }.buttonStyle(.borderedProminent)
                if !up.text.isEmpty { Text(up.text).font(.subheadline).foregroundColor(.secondary) }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio, .movie, .zip, .item], allowsMultipleSelection: !one) { r in
            guard case .success(let l) = r, let api = model.api else { return }
            up.start(l, api: api, post: post, form: form) { said in
                model.say(said)
                after()
            }
        }
    }
}
#endif
