import SwiftUI

/// Delete, for those allowed to (shows and movies: Emby's own right; books: Audiobookshelf's). Two steps, so it can't
/// happen by accident: what to delete (this one / the season / the show, or the book / the series / everything by the
/// author, each with how many), then a confirm that names it.
struct DeleteFlow: ViewModifier {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// video, book, book_series or book_author
    let kind: String
    let id: String
    @Binding var go: Bool
    /// leave this screen once it's deleted (it's gone)
    var leaveAfter = true
    /// done just before deleting (a book that's playing is stopped first)
    var before: (() -> Void)? = nil
    @State private var choices: [DeleteChoice] = []
    @State private var asking = false
    @State private var pick: DeleteChoice?
    @State private var confirming = false

    func body(content: Content) -> some View {
        content
            .onChange(of: go) { on in if on { go = false; Task { await open() } } }
            .confirmationDialog("Delete - what?", isPresented: $asking, titleVisibility: .visible) {
                ForEach(choices) { c in
                    Button("\(c.label) - \(c.detail)") {
                        pick = c
                        // (the confirm opens once the choices have gone)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { confirming = true }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete?", isPresented: $confirming, presenting: pick) { c in
                Button(c.count > 1 ? "Delete all \(c.count)" : "Delete it", role: .destructive) { Task { await delete(c) } }
                Button("Cancel", role: .cancel) {}
            } message: { c in
                Text("Delete \(c.label.prefix(1).lowercased() + c.label.dropFirst()): \(c.detail)? It's deleted from \(kind == "video" ? "Emby" : "Audiobookshelf") and the files are removed from the drive. This can't be undone.")
            }
    }

    private func open() async {
        guard let api = model.api else { return }
        do {
            let w = try await api.get("api/play/delete/what", ["kind": kind, "id": id], as: DeleteWhat.self)
            choices = w.choices ?? []
            if choices.isEmpty { model.say("Nothing here can be deleted."); return }
            asking = true
        } catch {
            model.say(error.localizedDescription)
        }
    }

    private func delete(_ c: DeleteChoice) async {
        guard let api = model.api else { return }
        before?()
        model.say("Deleting…")
        do {
            let r = try await api.post("api/play/delete", ["kind": kind, "id": id, "scope": c.scope, "target": c.id, "count": String(c.count)], as: MessageResponse.self)
            model.say(r.message)
            model.deletedGen += 1
            if leaveAfter { dismiss() }
        } catch {
            model.say(error.localizedDescription)
        }
    }
}

/// The Delete… button (where something is opened): only for those allowed to.
struct DeleteButton: View {
    @EnvironmentObject var model: AppModel
    let kind: String
    let id: String
    var look: Look? = nil
    var leaveAfter = true
    var before: (() -> Void)? = nil
    @State private var go = false

    var body: some View {
        if model.mayDelete(kind) {
            Group {
                if let look = look {
                    BigButton("Delete…", look: look) { go = true }
                } else {
                    Button("Delete…") { go = true }
                }
            }
            .modifier(DeleteFlow(kind: kind, id: id, go: $go, leaveAfter: leaveAfter, before: before))
        }
    }
}
