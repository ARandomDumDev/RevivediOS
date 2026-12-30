import SwiftUI

@main struct RevivedApp: App {
    @StateObject private var api = API()
    init() { setUpFonts() }
    var body: some Scene {
        WindowGroup {
            Group { if api.signedIn { RootView() } else { LoginView() } }
                .environmentObject(api)
                .tint(Color.cobalt)
                .font(.site()).dynamicTypeSize(.large)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !api.online {
                        Label("No internet connection", systemImage: "wifi.slash")
                            .frame(maxWidth: .infinity).padding(6).background(Color.sun).foregroundColor(.black)
                    }
                }
                .overlay {
                    if api.waitingRoom {
                        ServerWaitingRoom()
                            .environmentObject(api)
                            .transition(.opacity)
                            .zIndex(10)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: api.waitingRoom)
        }
    }
}


struct ServerWaitingRoom: View {
    @EnvironmentObject private var api: API
    @State private var checking = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "server.rack")
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(Color.cobalt)
            Text("da servers r down")
                .font(.head(30))
                .multilineTextAlignment(.center)
            Text("The server gateway returned a 502 error. You're in the waiting room while we check whether it has recovered.")
                .font(.site(16))
                .foregroundStyle(Color.soft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ProgressView()
                .padding(.top, 4)
            Text("Checking automatically every 15 seconds")
                .font(.site(13))
                .foregroundStyle(Color.soft)
            Button {
                Task { await checkNow() }
            } label: {
                Text(checking ? "Checking…" : "Check again")
                    .font(.site(16, bold: true))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(checking)
        }
        .padding(28)
        .frame(maxWidth: 420)
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.line, lineWidth: 1))
        .shadow(radius: 24)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.58).ignoresSafeArea())
        .task {
            while api.waitingRoom && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if api.waitingRoom && !Task.isCancelled { await api.retryServer() }
            }
        }
    }

    @MainActor private func checkNow() async {
        checking = true
        await api.retryServer()
        checking = false
    }
}

struct LoginView: View {
    @EnvironmentObject var api: API
    @State private var name = ""
    @State private var password = ""
    @State private var error = ""
    @State private var adult = false
    @State private var agree = false
    @State private var signup = false
    @State private var busy = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Bring your characters back").font(.head(40))
                TextField("Username", text: $name).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled().field()
                SecureField("Password", text: $password).textContentType(.password).field()
                if signup {
                    Toggle("I am 18 or older", isOn: $adult)
                    Toggle("I agree to the Terms and Privacy Policy", isOn: $agree)
                    HStack {
                        if let u = api.url("/terms") { Link("Terms", destination: u) }
                        if let u = api.url("/privacy") { Link("Privacy", destination: u) }
                    }
                }
                if !error.isEmpty { Text(error).foregroundColor(.red) }
                Button { submit() } label: {
                    Text(busy ? "Connecting…" : signup ? "Sign up" : "Log in").font(.site(17, bold: true)).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .disabled(busy || name.isEmpty || password.isEmpty || (signup && !(adult && agree)))
                Button(signup ? "I already have an account" : "Create an account") { signup.toggle(); error = "" }
                Text("18+ only. Replies are made up by AI and can be wrong.").font(.site(13)).foregroundColor(Color.soft)
            }.frame(maxWidth: 460).padding(24).frame(maxWidth: .infinity)
        }.background(Color.paper).foregroundColor(Color.ink)
    }
    private func submit() {
        busy = true; error = ""
        Task {
            do { try await api.login(name: name, password: password, signup: signup) }
            catch let e { error = e.localizedDescription }
            busy = false
        }
    }
}

extension View {
    func field() -> some View { padding(14).background(Color.wash).cornerRadius(10) }
}

struct RootView: View {
    @EnvironmentObject var api: API
    @Environment(\.horizontalSizeClass) var width
    @State private var recent: [Person] = []
    @State private var open: Person?
    @State private var creating = false
    @State private var universes = false
    var body: some View {
        layout.sheet(isPresented: $creating) { CharacterForm(id: nil) }
    }
    @ViewBuilder private var layout: some View {
        if width == .regular {
            NavigationSplitView { sidebar } detail: {
                NavigationStack {
                    if universes { UniversesView() }
                    else if let p = open { ChatView(person: p).id(p.id) } else { DiscoverView(recent: $recent) }
                }
            }
        } else {
            NavigationStack { DiscoverView(recent: $recent) }
        }
    }
    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Button { open = nil; universes = false } label: { Label("Discover", systemImage: "safari").row(open == nil && !universes) }
                Button { universes = true } label: { Label("Universes", systemImage: "globe").row(universes) }
                Button { creating = true } label: { Label("Create a character", systemImage: "plus").row(false) }
                if let u = api.url("/profile") { Link(destination: u) { Label("Profile", systemImage: "person").row(false) } }
                if !recent.isEmpty { Text("Recent chats").font(.head(18)).padding(.top, 20).padding(.leading, 10) }
                ForEach(recent) { p in
                    Button { open = p; universes = false } label: {
                        HStack { Avatar(person: p, size: 30); Text(p.name).lineLimit(1) }.row(open?.id == p.id)
                    }
                }
                Button { Task { await api.logout() } } label: { Label("Log out", systemImage: "rectangle.portrait.and.arrow.right").row(false) }
                    .padding(.top, 24)
            }.padding(12)
        }
        .foregroundColor(.white).tint(.white)
        .background(Color.side.ignoresSafeArea())
        .navigationTitle("Revived AI")
        .toolbarBackground(Color.side, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

extension View {
    func row(_ here: Bool) -> some View {
        frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 10)
            .background(Color.white.opacity(here ? 0.16 : 0)).cornerRadius(8).contentShape(Rectangle())
    }
}

struct DiscoverView: View {
    @EnvironmentObject var api: API
    @Binding var recent: [Person]
    @State private var people: [Person] = []
    @State private var search = ""
    @State private var tag = ""
    @State private var error = ""
    @State private var loading = true
    @State private var creating = false
    @State private var favorites = Set(UserDefaults.standard.array(forKey: "fav") as? [Int] ?? [])
    private let tags = ["", "Adventure", "Comedy", "Mystery", "Romance", "Sci-fi", "Study", "Other"]
    private var sorted: [Person] { people.filter { favorites.contains($0.id) } + people.filter { !favorites.contains($0.id) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Who do you want to talk to?").font(.head(38))
                chips
                if !error.isEmpty { Text(error).foregroundColor(.red); Button("Try again") { Task { await load() } } }
                if loading && people.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                else if people.isEmpty && error.isEmpty { Text("No characters found.") }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], spacing: 24) {
                    ForEach(sorted) { card($0) }
                }
            }.padding(20)
        }
        .background(Color.paper).foregroundColor(Color.ink)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search characters")
        .refreshable { await load() }
        .task(id: search + "|" + tag) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { await load() }
        }
        .onChange(of: api.online) { up in if up { Task { await load() } } }
        .sheet(isPresented: $creating, onDismiss: { Task { await load() } }) { CharacterForm(id: nil) }
        .toolbar {
            NavigationLink { UniversesView() } label: { Image(systemName: "globe") }.accessibilityLabel("Universes")
            Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel("Create a character")
            Menu {
                if let u = api.url("/") { Link("Open website", destination: u) }
                Button("Log out") { Task { await api.logout() } }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(tags, id: \.self) { t in
                    Button(t.isEmpty ? "All" : t) { tag = t }
                        .font(.site(15, bold: true)).padding(.horizontal, 16).padding(.vertical, 9)
                        .background(tag == t ? Color.ink : Color.clear)
                        .foregroundColor(tag == t ? Color.paper : Color.ink)
                        .overlay(Capsule().stroke(Color.line, lineWidth: 2))
                        .clipShape(Capsule())
                }
            }.padding(2)
        }
    }
    private func card(_ p: Person) -> some View {
        NavigationLink { ChatView(person: p) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.tints[p.id % 5].aspectRatio(0.8, contentMode: .fit)
                    .overlay(Portrait(person: p, size: 64)).clipShape(RoundedRectangle(cornerRadius: 20))
                Text(p.name).font(.head(18))
                Text(p.tagline).font(.site(15)).foregroundColor(Color.soft).lineLimit(2)
                Text(p.tag).font(.site(12)).foregroundColor(Color.soft)
            }.multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button {
                if favorites.remove(p.id) == nil { favorites.insert(p.id) }
                UserDefaults.standard.set(Array(favorites), forKey: "fav")
            } label: {
                Image(systemName: favorites.contains(p.id) ? "heart.fill" : "heart")
                    .foregroundColor(.red).frame(width: 40, height: 40).background(Circle().fill(Color.white))
            }.padding(8).accessibilityLabel("Favorite \(p.name)")
        }
    }
    private func load() async {
        loading = true
        do {
            let r = try await api.home(search, tag)
            people = r.all; recent = r.recent; error = ""
        }
        catch is CancellationError {}
        catch let e { error = e.localizedDescription }
        loading = false
    }
}

struct Portrait: View {
    @EnvironmentObject var api: API
    let person: Person
    let size: CGFloat
    var body: some View {
        AsyncImage(url: person.image.flatMap { api.url("/uploads/\($0)") }) { $0.resizable().scaledToFill() }
            placeholder: { Text(person.name.prefix(1)).font(.head(size)).foregroundColor(.black) }
    }
}

struct Avatar: View {
    let person: Person
    let size: CGFloat
    var body: some View {
        Color.tints[person.id % 5].frame(width: size, height: size)
            .overlay(Portrait(person: person, size: size * 0.45)).clipShape(Circle())
    }
}
