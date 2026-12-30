import SwiftUI
import PhotosUI

struct Draft {
    var name = "", tagline = "", about = "", greeting = "", tag = "Other"
    var minor: Bool?
    var isPublic = false
}

private func unescape(_ t: String) -> String {
    [("&lt;", "<"), ("&gt;", ">"), ("&#34;", "\""), ("&#39;", "'"), ("&amp;", "&"), ("\r\n", "\n")]
        .reduce(t) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
}
private func find(_ html: String, _ pattern: String) -> String? {
    guard let r = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators),
          let m = r.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
          let g = Range(m.range(at: 1), in: html) else { return nil }
    return unescape(String(html[g]))
}
private func draftIn(_ h: String) -> Draft {
    Draft(name: find(h, #"name=name maxlength=40 required value="(.*?)""#) ?? "",
          tagline: find(h, #"name=tagline maxlength=100 required value="(.*?)""#) ?? "",
          about: find(h, #"<textarea name=description[^>]*>(.*?)</textarea>"#) ?? "",
          greeting: find(h, #"<textarea name=greeting[^>]*>(.*?)</textarea>"#) ?? "",
          tag: find(h, #"<option selected>(.*?)</option>"#) ?? "Other",
          minor: h.contains("name=minor value=1 checked") ? true : h.contains("name=minor value=0 required checked") ? false : nil,
          isPublic: h.contains("name=public checked"))
}

extension API {
    // Sends one of the website's own forms and returns the page it answers with.
    private func send(_ path: String, _ fields: [String: String], image: Data? = nil, timeout: TimeInterval = 40) async throws -> (String, String) {
        _ = try await page("/")
        let edge = UUID().uuidString
        var body = Data()
        for (k, v) in fields.merging(["csrf": csrf], uniquingKeysWith: { a, _ in a }) {
            body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        if let image {
            body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"p.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
            body.append(image); body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(edge)--\r\n".utf8))
        let (d, h) = try await request(path, body: body, type: "multipart/form-data; boundary=\(edge)", timeout: timeout)
        try check(d, h)
        let html = String(decoding: d, as: UTF8.self)
        if let e = find(html, #"<p class=err role=alert>(.*?)</p>"#) { throw Fail.server(e) }
        return (html, h.url?.path ?? "")
    }
    func draft(_ id: Int) async throws -> Draft { draftIn(try await page("/edit/\(id)")) }
    func save(_ id: Int?, _ d: Draft, image: Data?) async throws {
        var f = ["name": d.name, "tagline": d.tagline, "description": d.about, "greeting": d.greeting, "tag": d.tag, "minor": d.minor == true ? "1" : "0"]
        if d.isPublic { f["public"] = "on" }
        let (_, path) = try await send(id.map { "/edit/\($0)" } ?? "/create", f, image: image)
        if !(id == nil ? path.hasPrefix("/chat/") : path == "/") { throw Fail.server("The server did not save the character.") }
    }
    func importDraft(url: String, text: String) async throws -> Draft {
        let (html, _) = try await send("/import", ["url": url, "text": text], timeout: 420)
        return draftIn(html)
    }
    func delete(_ id: Int) async throws { _ = try await send("/delete/\(id)", [:]) }
    func settings(_ id: Int) async throws -> (memory: String, scene: String, canEdit: Bool) {
        let h = try await page("/chat/\(id)")
        return (find(h, #"<textarea name=memory[^>]*>(.*?)</textarea>"#) ?? "",
                find(h, #"<textarea name=scene[^>]*>(.*?)</textarea>"#) ?? "",
                h.contains("href=\"/edit/\(id)\""))
    }
    func saveMemory(_ id: Int, memory: String, scene: String?) async throws {
        var f = ["do": "memory", "memory": memory]
        if let scene { f["scene"] = scene }
        _ = try await send("/chat/\(id)", f)
    }
    func report(_ id: Int, _ reason: String) async throws { _ = try await send("/chat/\(id)", ["do": "report", "reason": reason]) }
    func export(_ id: Int) async throws -> URL {
        let (d, h) = try await request("/export/\(id)")
        try check(d, h)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("chat.md")
        try d.write(to: file)
        return file
    }
}

struct CharacterForm: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    let id: Int?
    @State private var d = Draft()
    @State private var photo: PhotosPickerItem?
    @State private var image: Data?
    @State private var link = ""
    @State private var source = ""
    @State private var error = ""
    @State private var busy = false
    @State private var ready = false
    @State private var confirmDelete = false
    init(id: Int?) { self.id = id }
    private var complete: Bool {
        d.minor != nil && ![d.name, d.tagline, d.about, d.greeting].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !error.isEmpty { Text(error).foregroundColor(.red) }
                if busy { HStack { ProgressView(); Text("Working…") } }
                if id == nil {
                    Section("Start from a web page (can take a few minutes)") {
                        TextField("Paste a link", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Or paste the page text", text: $source, axis: .vertical).lineLimit(1...4)
                        Button("Draft with AI") {
                            work { let keep = d.minor; d = try await api.importDraft(url: link, text: source); d.minor = keep }
                        }.disabled(busy || (link.isEmpty && source.isEmpty))
                    }
                }
                Section("Name") { TextField("Name", text: $d.name) }
                Section("Tagline") { TextField("Tagline", text: $d.tagline) }
                Section("Personality and backstory") { TextEditor(text: $d.about).frame(minHeight: 180) }
                Section("Greeting") { TextEditor(text: $d.greeting).frame(minHeight: 90) }
                Section {
                    Picker("Category", selection: $d.tag) {
                        ForEach(["Adventure", "Comedy", "Mystery", "Romance", "Sci-fi", "Study", "Other"], id: \.self) { Text($0) }
                    }
                    PhotosPicker(image == nil ? "Choose a picture" : "Picture chosen", selection: $photo, matching: .images)
                }
                Section("Who is this character?") {
                    Picker("Age", selection: $d.minor) {
                        Text("Adult (18 or older)").tag(Bool?.some(false))
                        Text("Child (under 18)").tag(Bool?.some(true))
                    }.pickerStyle(.segmented)
                    Text("Child turns on the sexual and romance filter. Sexual content involving anyone under 18 is always blocked.")
                        .font(.site(13)).foregroundColor(Color.soft)
                    Toggle("Let others chat with this character", isOn: $d.isPublic)
                }
                if id != nil { Button("Delete character", role: .destructive) { confirmDelete = true } }
            }
            .navigationTitle(id == nil ? "Create a character" : "Edit character")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { work { try await api.save(id, d, image: image); dismiss() } }.disabled(busy || !ready || !complete)
                }
            }
            .confirmationDialog("Delete this character and its chats for everyone?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { work { if let id { try await api.delete(id) }; dismiss() } }
            }
            .task {
                if let id, !ready { work { d = try await api.draft(id); ready = true } } else { ready = true }
            }
            .onChange(of: photo) { item in
                Task {
                    guard let raw = try? await item?.loadTransferable(type: Data.self), let picture = UIImage(data: raw) else { return }
                    let scale = min(1, 1024 / max(picture.size.width, picture.size.height))
                    let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1
                    image = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
                        picture.draw(in: CGRect(origin: .zero, size: size))
                    }
                }
            }
        }.font(.site())
    }
    private func work(_ job: @escaping () async throws -> Void) {
        busy = true; error = ""
        Task {
            do { try await job() } catch let e { error = e.localizedDescription }
            busy = false
        }
    }
}

struct ChatSettings: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    let id: Int
    @State private var memory = ""
    @State private var scene = ""
    @State private var original = ""
    @State private var reason = ""
    @State private var note = ""
    @State private var canEdit = false
    @State private var ready = false
    @State private var editing = false
    @State private var file: URL?
    init(id: Int) { self.id = id }

    var body: some View {
        NavigationStack {
            Form {
                if !note.isEmpty { Text(note) }
                Section("Memory") { TextEditor(text: $memory).frame(minHeight: 100) }
                Section("Story so far") { TextEditor(text: $scene).frame(minHeight: 130) }
                Section {
                    if canEdit { Button("Edit or delete character") { editing = true } }
                    if let file { ShareLink("Share downloaded chat", item: file) }
                    else { Button("Download chat") { work { file = try await api.export(id) } } }
                }
                Section("Report this character") {
                    TextField("What is wrong?", text: $reason)
                    Button("Send report") { work { try await api.report(id, reason); reason = ""; note = "Report sent." } }.disabled(reason.isEmpty)
                }
            }
            .navigationTitle("Memory and character")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { work { try await api.saveMemory(id, memory: String(memory.prefix(1000)), scene: scene == original ? nil : scene); dismiss() } }.disabled(!ready)
                }
            }
            .sheet(isPresented: $editing) { CharacterForm(id: id) }
            .task {
                if !ready { work { let s = try await api.settings(id); memory = s.memory; scene = s.scene; original = s.scene; canEdit = s.canEdit; ready = true } }
            }
        }.font(.site())
    }
    private func work(_ job: @escaping () async throws -> Void) {
        Task { do { try await job() } catch let e { note = e.localizedDescription } }
    }
}
