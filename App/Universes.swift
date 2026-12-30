import SwiftUI

struct World: Identifiable { let id: Int; let name, about, info: String }
struct Post: Identifiable {
    let id, tint, likes, reposts: Int
    let name, ago, text: String
    let image: String?
    let top, ai, liked, reposted, canDelete: Bool
}
struct Member: Identifiable { let id: String; let name, followers: String }
struct Choice: Identifiable { let id: String; let name: String }
struct Universe {
    var name = "", goal = "", progress = 0, posters = "me", names = ""
    var posts: [Post] = [], members: [Member] = [], others: [Choice] = [], cast: [Choice] = []
    var canPost = false, mine = false, canDelete = false, views = false
}
struct Live: Decodable {
    struct Ghost: Decodable { let name, text: String; let parent: Int? }
    let n: Int; let typing: Ghost?; let done: Bool; let error: String?
}

func every(_ text: String, _ pattern: String) -> [[String]] {
    guard let r = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators) else { return [] }
    return r.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
        (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }
}

// The website has no JSON for universes, so its pages are read.
extension API {
    func worlds() async throws -> [World] {
        let h = try await page("/socials")
        return every(h, #"<a class=s-world href="/socials/(\d+)"><b class=name>(.*?)</b><span>(.*?)</span>\s*<small>.*?</svg>(.*?)</small>"#)
            .compactMap { m in Int(m[1]).map { World(id: $0, name: unescape(m[2]), about: unescape(m[3]), info: unescape(m[4]).trimmingCharacters(in: .whitespacesAndNewlines)) } }
    }
    func universe(_ id: Int, top: Bool) async throws -> Universe {
        let h = try await page("/socials/\(id)\(top ? "?tab=top" : "")")
        guard h.contains("<div id=feed>") else { throw Fail.server("This universe could not be read.") }
        var u = Universe()
        u.name = find(h, #"<header class=s-head><div><h1>(.*?)</h1>"#) ?? ""
        u.goal = find(h, #"<h2>Story goal</h2><p>(.*?)</p>"#) ?? ""
        u.progress = Int(find(h, #"aria-valuenow="(\d+)""#) ?? "") ?? 0
        u.canPost = h.contains("s-compose s-send")
        u.mine = h.contains("name=do value=access")
        u.canDelete = h.contains("name=do value=delete")
        u.posters = find(h, #"<option value=(me|some|all) selected>"#) ?? "me"
        u.names = find(h, #"name=names maxlength=600 value="(.*?)""#) ?? ""
        u.views = h.contains("name=view checked")
        u.others = every(find(h, #"<select name=ch>(.*?)</select>"#) == nil ? "" : h, #"<option value="(\d+)">(.*?)</option>"#).map { Choice(id: $0[1], name: unescape($0[2])) }
        u.cast = every(h, #"name=key value="([^"]+)"><button name=do value=kick>Remove (.*?)</button>"#).map { Choice(id: $0[1], name: unescape($0[2])) }
        u.members = every(h, #"<a class="s-who t\d" href="\?who=([^"]+)">.*?<b>(.*?)</b><small>(\d+) followers"#).map { Member(id: $0[1], name: unescape($0[2]), followers: $0[3]) }
        let feed = h.components(separatedBy: "<div id=feed>").last?.components(separatedBy: "id=s-side>").first ?? ""
        u.posts = every(feed, #"(<article class=s-post |<div )data-id="(\d+)">(.*?)(?=<article class=s-post data-id=|<div data-id=|\z)"#).compactMap { m -> Post? in
            let c = m[3]
            guard let pid = Int(m[2]) else { return nil }
            let counts = every(c, #"<span><svg[^>]*>(?:(?!</svg>).)*</svg> (\d+)</span>"#).map { Int($0[1]) ?? 0 }
            func count(_ kind: String, _ i: Int) -> Int {
                Int(find(c, "data-n=\"\(kind)\">(\\d+)<") ?? "") ?? (counts.indices.contains(i) ? counts[i] : 0)
            }
            return Post(id: pid, tint: Int(find(c, #"s-row t(\d)"#) ?? "") ?? 0, likes: count("like", 1), reposts: count("repost", 0),
                        name: find(c, #"<div class=s-meta>(?:<a href="[^"]*">)?<b>(.*?)</b>"#) ?? "",
                        ago: find(c, #"· ([^<]*)</span>"#) ?? "", text: find(c, #"</div><p>(.*?)</p>"#) ?? "",
                        image: find(c, #"src="/uploads/([^"]+)""#), top: m[1].hasPrefix("<article"), ai: c.contains("<span class=tag>AI</span>"),
                        liked: c.contains(#"aria-label="Like" aria-pressed="true""#), reposted: c.contains(#"aria-label="Repost" aria-pressed="true""#),
                        canDelete: c.contains("Delete post"))
        }
        return u
    }
}

struct UniversesView: View {
    @EnvironmentObject var api: API
    @State private var worlds: [World] = []
    @State private var error = ""
    @State private var creating = false
    @State private var name = ""
    @State private var about = ""
    @State private var open = false
    init() {}
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
                ForEach(worlds) { w in
                    NavigationLink { UniverseView(id: w.id) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(w.name).font(.head(20))
                            Text(w.about).lineLimit(3)
                            Text(w.info).font(.site(13)).foregroundColor(Color.soft)
                        }
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(18)
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.line, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }.padding(20)
            if !error.isEmpty { Text(error).foregroundColor(.red).padding() }
            else if worlds.isEmpty { Text("No universes yet. Tap + to make one.").padding() }
        }
        .background(Color.paper).foregroundColor(Color.ink).navigationTitle("Universes")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel("New universe") }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $creating) {
            NavigationStack {
                Form {
                    TextField("Name", text: $name)
                    TextField("What is this world?", text: $about, axis: .vertical).lineLimit(3...8)
                    Toggle("Let others view it", isOn: $open)
                    if !error.isEmpty { Text(error).foregroundColor(.red) }
                    Button("Create universe") { create() }.disabled(name.isEmpty || about.isEmpty)
                }.navigationTitle("New universe").toolbar { Button("Cancel") { creating = false } }
            }.font(.site())
        }
    }
    private func load() async {
        do { worlds = try await api.worlds(); error = "" }
        catch is CancellationError {}
        catch let e { error = e.localizedDescription }
    }
    private func create() {
        Task {
            var f = ["name": String(name.prefix(40)), "about": String(about.prefix(500))]
            if open { f["public"] = "on" }
            do { _ = try await api.send("/socials", f); creating = false; name = ""; about = ""; await load() }
            catch let e { error = e.localizedDescription }
        }
    }
}

struct UniverseView: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    let id: Int
    @StateObject private var typer = Typer()
    @State private var u = Universe()
    @State private var ghost: Live.Ghost?
    @State private var draft = ""
    @State private var replyTo: Post?
    @State private var status = ""
    @State private var top = false
    @State private var only = ""
    @State private var turn = 0
    @State private var managing = false
    init(id: Int) { self.id = id }
    private var shown: [Post] { only.isEmpty ? u.posts : u.posts.filter { $0.name == only } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("Feed", selection: $top) { Text("For you").tag(false); Text("Top").tag(true) }.pickerStyle(.segmented)
                if !u.goal.isEmpty {
                    VStack(alignment: .leading) {
                        Text("Story goal").font(.head(17))
                        Text(u.goal)
                        ProgressView(value: Double(u.progress), total: 100)
                        Text("\(u.progress)% · moves only when you post").font(.site(13)).foregroundColor(Color.soft)
                    }.padding(14).background(Color.wash).cornerRadius(16)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        if !only.isEmpty { Button("Show everyone") { only = "" } }
                        ForEach(u.members) { m in Button("\(m.name) · \(m.followers)") { only = m.name } }
                    }.font(.site(13)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
                if let g = ghost, g.parent == nil { typing(g) }
                ForEach(shown) { p in
                    row(p).padding(.leading, p.top ? 0 : 40)
                    if let g = ghost, g.parent == p.id { typing(g).padding(.leading, 40) }
                    Divider()
                }
                if u.posts.isEmpty { Text("Accounts for this story are on the way. Say something any time.") }
            }.padding().frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.paper).foregroundColor(Color.ink)
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle(u.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { if u.mine || u.canDelete { Button("Manage") { managing = true } } }
        .sheet(isPresented: $managing, onDismiss: { turn += 1 }) { ManageUniverse(id: id, u: u, deleted: { dismiss() }) }
        .task(id: "\(turn)\(top)") { await watch() }
    }

    private func row(_ p: Post) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Color.tints[p.tint % 5].frame(width: 40, height: 40)
                .overlay {
                    AsyncImage(url: p.image.flatMap { api.url("/uploads/\($0)") }) { $0.resizable().scaledToFill() }
                        placeholder: { Text(p.name.prefix(1)).font(.head(18)).foregroundColor(.black) }
                }.clipShape(Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text("\(p.name)\(p.ai ? " · AI" : "")\(p.ago.isEmpty ? "" : " · \(p.ago)")").font(.site(14, bold: true))
                Text(p.text).textSelection(.enabled)
                HStack(spacing: 24) {
                    if u.canPost { Button { replyTo = p } label: { Image(systemName: "bubble.left") }.accessibilityLabel("Reply") }
                    Button { act(["do": "repost", "post": "\(p.id)"]) } label: { Label("\(p.reposts)", systemImage: "repeat") }
                        .foregroundColor(p.reposted ? .green : Color.soft).disabled(!u.mine)
                    Button { act(["do": "like", "post": "\(p.id)"]) } label: { Label("\(p.likes)", systemImage: p.liked ? "heart.fill" : "heart") }
                        .foregroundColor(p.liked ? .pink : Color.soft).disabled(!u.mine)
                    if p.canDelete { Button(role: .destructive) { act(["do": "del", "post": "\(p.id)"]) } label: { Image(systemName: "trash") } }
                }.font(.site(13)).buttonStyle(.borderless)
            }
        }
    }
    private func typing(_ g: Live.Ghost) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(g.name).font(.site(14, bold: true))
            if typer.text.isEmpty { Dots() } else { RichText(text: typer.text, mine: false, shown: typer.shown) }
        }
    }
    @ViewBuilder private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !status.isEmpty { Text(status).font(.site(13)).foregroundColor(Color.soft) }
            if u.canPost {
                if let r = replyTo { Button("Replying to \(r.name) ✕") { replyTo = nil }.font(.site(13)) }
                HStack(alignment: .bottom) {
                    TextField("What is happening?!", text: $draft, axis: .vertical).lineLimit(1...5).padding(12).background(Color.wash).cornerRadius(22)
                    Button("Post") {
                        act(["do": "turn", "text": String(draft.prefix(500)), "reply": replyTo.map { "\($0.id)" } ?? ""], clear: true)
                    }.buttonStyle(.borderedProminent).disabled(draft.isEmpty)
                }
            }
        }.padding(.horizontal).padding(.vertical, 8).frame(maxWidth: 640).frame(maxWidth: .infinity).background(Color.paper)
    }

    private func load() async throws { u = try await api.universe(id, top: top) }
    private func act(_ fields: [String: String], clear: Bool = false) {
        Task {
            do {
                _ = try await api.send("/socials/\(id)", fields)
                if clear { draft = ""; replyTo = nil; turn += 1 } else { try await load() }
                status = ""
            } catch let e { status = e.localizedDescription }
        }
    }
    // Follow replies as they are written; for your own universe, ask for new posts now and then.
    private func watch() async {
        var seen = -1
        defer { ghost = nil; typer.reset() }
        while !Task.isCancelled {
            do {
                if seen == -1 { try await load() }
                let live: Live = try await api.get("/socials/\(id)/live")
                if live.n != seen { seen = live.n; try await load() }
                if let g = live.typing {
                    if g.name != ghost?.name { typer.reset() }
                    ghost = g
                    if !g.text.isEmpty { typer.set(g.text) }
                } else { ghost = nil; typer.reset() }
                if live.done {
                    status = live.error ?? ""
                    if !u.mine { return }
                    try await Task.sleep(nanoseconds: u.posts.isEmpty ? 1_000_000_000 : 45_000_000_000)
                    if draft.isEmpty && !managing {
                        let (answer, _) = try await api.send("/socials/\(id)", ["do": "ambient"])
                        if answer.contains("\"idle\":true") || answer.contains("\"idle\": true") { return }
                        seen = -1
                    }
                } else { try await Task.sleep(nanoseconds: 350_000_000) }
            } catch is CancellationError { return }
            catch Fail.signedOut { return }
            catch let e {
                if Task.isCancelled { return }
                status = e.localizedDescription
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }
}

struct ManageUniverse: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    let id: Int
    let u: Universe
    let deleted: () -> Void
    @State private var who = "me"
    @State private var names = ""
    @State private var views = false
    @State private var name = ""
    @State private var about = ""
    @State private var minor: Bool?
    @State private var error = ""
    @State private var confirm = false
    init(id: Int, u: Universe, deleted: @escaping () -> Void) { self.id = id; self.u = u; self.deleted = deleted }

    var body: some View {
        NavigationStack {
            Form {
                if !error.isEmpty { Text(error).foregroundColor(.red) }
                if u.mine {
                    Section("Who can post") {
                        Picker("Who can post", selection: $who) { Text("Only me").tag("me"); Text("People I choose").tag("some"); Text("Everyone").tag("all") }
                        if who == "some" { TextField("Usernames, separated by commas", text: $names).textInputAutocapitalization(.never) }
                        Toggle("Everyone can view", isOn: $views)
                        Button("Save") {
                            var f = ["do": "access", "who": who, "names": names]
                            if views { f["view"] = "on" }
                            act(f)
                        }
                    }
                    Section("Add one of your characters") { ForEach(u.others) { c in Button(c.name) { act(["do": "add", "ch": c.id]) } } }
                    Section("New universe-only character") {
                        TextField("Name", text: $name)
                        TextField("Personality", text: $about, axis: .vertical).lineLimit(3...6)
                        Picker("Age", selection: $minor) { Text("Adult").tag(Bool?.some(false)); Text("Child").tag(Bool?.some(true)) }.pickerStyle(.segmented)
                        Button("Create and add") { act(["do": "new", "name": name, "description": about, "minor": minor == true ? "1" : "0"]) }
                            .disabled(name.isEmpty || about.isEmpty || minor == nil)
                    }
                    Section("Remove from this universe") { ForEach(u.cast) { c in Button(c.name, role: .destructive) { act(["do": "kick", "key": c.id]) } } }
                }
                if u.canDelete { Button("Delete universe", role: .destructive) { confirm = true } }
            }
            .navigationTitle("Manage universe")
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Delete this universe?", isPresented: $confirm) {
                Button("Delete", role: .destructive) { act(["do": "delete"], then: deleted) }
            }
            .onAppear { who = u.posters; names = u.names; views = u.views }
        }.font(.site())
    }
    private func act(_ fields: [String: String], then: (() -> Void)? = nil) {
        Task {
            do { _ = try await api.send("/socials/\(id)", fields); dismiss(); then?() }
            catch let e { error = e.localizedDescription }
        }
    }
}
