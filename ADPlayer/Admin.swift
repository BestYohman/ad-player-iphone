#if os(iOS)
import SwiftUI

/// The PC app's admin, as the app's own screen (status and the queue; more to come). Only for an admin (Settings on
/// the PC, AD Player: Admins - "pc_admin" in /api/play/me); the PC checks it again on every call.
struct AdminView: View {
    @EnvironmentObject var model: AppModel
    @State private var s: [String: Any]?
    @State private var problem = ""
    @State private var ask: AdminAsk?
    @State private var poke = 0

    struct AdminAsk: Identifiable {
        let id = UUID()
        let title: String
        let text: String
        let yes: () -> Void
    }

    var body: some View {
        List {
            if let s = s {
                statusSection(s)
                buttonsSection(s)
                queueSection(s)
            } else {
                Text(problem.isEmpty ? "Loading…" : problem)
            }
        }
        .navigationTitle("Admin")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: poke) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .alert(item: $ask) { a in
            Alert(title: Text(a.title), message: Text(a.text), primaryButton: .destructive(Text("Yes"), action: a.yes), secondaryButton: .cancel(Text("No")))
        }
    }

    // MARK: talking to the PC

    private func load() async {
        guard let api = model.api else { problem = "There's no PC set up."; return }
        do {
            let data = try await api.raw("api/admin/summary")
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if let e = o?["error"] as? String, !e.isEmpty { problem = e; s = nil }
            else if let o = o { problem = ""; s = o }
            else { problem = "The PC's app doesn't offer this yet (it needs the new version of the app on the PC)." }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func act(_ path: String, _ form: [String: String] = [:]) {
        Task {
            if let api = model.api { model.say(await api.adminPost(path, form)) }
            poke += 1                       // the status again straight away
        }
    }

    // MARK: the parts

    private func str(_ o: [String: Any], _ k: String) -> String { (o[k] as? String) ?? "" }
    private func num(_ o: [String: Any], _ k: String) -> Int { (o[k] as? NSNumber)?.intValue ?? 0 }

    @ViewBuilder private func statusSection(_ s: [String: Any]) -> some View {
        Section {
            let warn = str(s, "backup_warn")
            if !warn.isEmpty { Text("⚠ " + warn).foregroundColor(.orange) }
            Text(str(s, "status").isEmpty ? "?" : str(s, "status")).font(.headline)
            let pr = (s["progress"] as? NSNumber)?.doubleValue ?? 0
            if pr > 0 { ProgressView(value: min(1, pr / 100)).accessibilityLabel("Progress").accessibilityValue("\(Int(pr)) percent") }
            let cur = str(s, "current_file")
            if !cur.isEmpty { Text("Current: " + cur).foregroundColor(.secondary) }
            else if !str(s, "upgrade_51").isEmpty { Text(str(s, "upgrade_51")).foregroundColor(.secondary) }
            Text("Scanner: " + (str(s, "auto_scan_status").isEmpty ? "?" : str(s, "auto_scan_status"))).foregroundColor(.secondary)
            if let a = s["av_today"] as? [String: Any] {
                Text("AudioVault today: \(num(a, "used")) of \(num(a, "limit")) (automatic \(num(a, "auto_used")) of \(num(a, "auto_limit")); \(num(a, "mine_left")) left for Download now)")
                    .foregroundColor(.secondary)
            }
            let sa = ["stop": "Will stop after the current file.", "close": "Will close the app after the current file.",
                      "stopped": "Stopped - safe to close the app.", "restart": "Will restart the app after the current file."][str(s, "stop_after")]
            let rs = str(s, "restart")
            if !rs.isEmpty || sa != nil { Text(rs.isEmpty ? (sa ?? "") : rs).foregroundColor(.orange) }
            Text("Version \(str(s, "version")) · up \(str(s, "uptime"))").font(.footnote).foregroundColor(.secondary)
        } header: { Heading("Status") }
    }

    @ViewBuilder private func buttonsSection(_ s: [String: Any]) -> some View {
        Section {
            Button("Start processing") { act("api/start") }
            Button("Stop") { ask = AdminAsk(title: "Stop processing?", text: "The file being processed stops part-way and goes back in the queue.") { act("api/stop") } }
            let sa = str(s, "stop_after")
            Button(sa.isEmpty ? "Stop after the current file" : "Keep going") { act("api/stop_after", ["mode": sa.isEmpty ? "stop" : "keep"]) }
            Button("Switch auto-scan") { act("api/toggle_auto_scan") }
            if !str(s, "restart").isEmpty {
                Button("Restart now") { ask = AdminAsk(title: "Restart right now?", text: "A file being processed stops part-way and goes back in the queue, and anything playing through the player stops.") { act("api/restart", ["mode": "now"]) } }
                Button("Don't restart") { act("api/restart", ["mode": "cancel"]) }
            } else {
                Button("Restart the app") { ask = AdminAsk(title: "Restart the app on the PC?", text: "It waits until nothing is being processed or playing through the player, then closes and starts again by itself. Anything waiting in the queue carries on.") { act("api/restart", ["mode": "idle"]) } }
            }
        } header: { Heading("Buttons") }
    }

    private func isDone(_ st: String) -> Bool { ["Complete", "Failed", "Cancelled", "Skipped"].contains { st.hasPrefix($0) } }
    private func isAgain(_ st: String) -> Bool { ["Skipped", "Failed", "Cancelled"].contains { st.hasPrefix($0) } }
    private func isWaiting(_ st: String) -> Bool { st == "Pending" || st.hasPrefix("Waiting - ") }

    @ViewBuilder private func queueSection(_ s: [String: Any]) -> some View {
        let q = (s["queue_items"] as? [[String: Any]]) ?? []
        let n = q.filter { !isDone(str($0, "status")) }.count
        Section {
            if q.isEmpty { Text("The queue is empty.").foregroundColor(.secondary) }
            ForEach(Array(q.enumerated()), id: \.offset) { _, it in
                let st = str(it, "status"), id = str(it, "id"), name = str(it, "video")
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.headline)
                    if !str(it, "audio").isEmpty { Text(str(it, "audio")).font(.subheadline).foregroundColor(.secondary) }
                    Text(st).foregroundColor(st.hasPrefix("Failed") ? .orange : .accentColor)
                }
                .accessibilityElement(children: .combine)
                .accessibilityActions {
                    if isAgain(st) { Button("Run again") { act("api/queue/requeue", ["id": id]) } }
                    if isWaiting(st) || isAgain(st) {
                        Button("Move to the top") { act("api/queue/move", ["id": id, "where": "top"]) }
                        Button("Move up") { act("api/queue/move", ["id": id, "where": "up"]) }
                        Button("Move down") { act("api/queue/move", ["id": id, "where": "down"]) }
                    }
                    if !st.hasPrefix("Cancelling") {
                        if isDone(st) { Button("Remove from the list") { act("api/queue/cancel", ["id": id]) } }
                        else { Button("Cancel") { cancel(id, name, st) } }
                    }
                }
                .contextMenu {
                    if isAgain(st) { Button("Run again") { act("api/queue/requeue", ["id": id]) } }
                    if isWaiting(st) || isAgain(st) {
                        Button("Move to the top") { act("api/queue/move", ["id": id, "where": "top"]) }
                        Button("Move up") { act("api/queue/move", ["id": id, "where": "up"]) }
                        Button("Move down") { act("api/queue/move", ["id": id, "where": "down"]) }
                    }
                    if !st.hasPrefix("Cancelling") {
                        if isDone(st) { Button("Remove from the list") { act("api/queue/cancel", ["id": id]) } }
                        else { Button("Cancel", role: .destructive) { cancel(id, name, st) } }
                    }
                }
                .swipeActions(edge: .trailing) {
                    if !st.hasPrefix("Cancelling") {
                        if isDone(st) { Button("Remove") { act("api/queue/cancel", ["id": id]) } }
                        else { Button("Cancel", role: .destructive) { cancel(id, name, st) } }
                    }
                }
            }
        } header: { Heading(n > 0 ? "Queue · \(n) waiting or working" : "Queue") }
        footer: { if !q.isEmpty { Text("Touch and hold a file (or use the VoiceOver actions) to cancel, run again or move it.") } }
    }

    private func cancel(_ id: String, _ name: String, _ st: String) {
        ask = AdminAsk(title: "Cancel \(name)?", text: isWaiting(st) ? "It's taken out of the queue." : "It stops part-way.") { act("api/queue/cancel", ["id": id]) }
    }
}

#endif
