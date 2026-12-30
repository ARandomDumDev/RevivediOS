import SwiftUI

@main struct RevivedApp: App {
    @StateObject private var api = API()
    var body: some Scene {
        WindowGroup {
            Group { if api.signedIn { HomeView() } else { LoginView() } }
                .environmentObject(api)
                .safeAreaInset(edge: .top) {
                    if !api.online {
                        Label("No internet connection", systemImage: "wifi.slash")
                            .frame(maxWidth: .infinity).padding(6).background(.yellow).foregroundColor(.black)
                    }
                }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var api: API
    @State private var name = ""
    @State private var password = ""
    @State private var server = ""
    @State private var error = ""
    @State private var signup = false
    @State private var adult = false
    @State private var agree = false
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                    Toggle("Create a new account", isOn: $signup)
                    if signup {
                        Toggle("I am 18 or older", isOn: $adult)
                        Toggle("I agree to the Terms and Privacy Policy", isOn: $agree)
                        if let u = api.url("/terms") { Link("Terms", destination: u) }
                        if let u = api.url("/privacy") { Link("Privacy Policy", destination: u) }
                    }
                }
                Section("Server") { TextField("https://…", text: $server).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                if !error.isEmpty { Text(error).foregroundColor(.red) }
                Button(busy ? "Connecting…" : signup ? "Sign up" : "Log in") {
                    busy = true; error = ""; api.setServer(server)
                    Task {
                        do { try await api.login(name: name, password: password, signup: signup) }
                        catch let e { error = e.localizedDescription }
                        busy = false
                    }
                }.disabled(busy || name.isEmpty || password.isEmpty || (signup && !(adult && agree)))
            }.navigationTitle("Revived AI")
        }.onAppear { server = api.server }
    }
}

struct HomeView: View {
    @EnvironmentObject var api: API
    @State private var people: [Person] = []
    @State private var search = ""
    @State private var error = ""
    @State private var loading = true
    var body: some View {
        NavigationStack {
            List {
                if !error.isEmpty {
                    Text(error).foregroundColor(.red)
                    Button("Try again") { Task { await load() } }
                }
                if loading && people.isEmpty { ProgressView() }
                else if people.isEmpty && error.isEmpty { Text("No characters found.") }
                ForEach(people) { p in
                    NavigationLink { ChatView(person: p) } label: {
                        HStack {
                            Avatar(person: p)
                            VStack(alignment: .leading) {
                                Text(p.name).font(.headline)
                                Text(p.tagline).font(.subheadline).foregroundColor(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Characters")
            .searchable(text: $search)
            .refreshable { await load() }
            .task(id: search) {
                if !search.isEmpty { try? await Task.sleep(nanoseconds: 300_000_000) }
                if !Task.isCancelled { await load() }
            }
            .onChange(of: api.online) { up in if up { Task { await load() } } }
            .toolbar {
                Menu {
                    if let u = api.url("/") { Link("Open website", destination: u) }
                    Button("Log out") { Task { await api.logout() } }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
    func load() async {
        loading = true
        do { people = try await api.characters(search); error = "" }
        catch is CancellationError {}
        catch let e { error = e.localizedDescription }
        loading = false
    }
}

struct Avatar: View {
    @EnvironmentObject var api: API
    let person: Person
    var body: some View {
        AsyncImage(url: person.image.flatMap { api.url("/uploads/\($0)") }) { $0.resizable().scaledToFill() }
            placeholder: { Text(person.name.prefix(1)).font(.title2.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(.yellow).foregroundColor(.black) }
            .frame(width: 48, height: 48).clipShape(Circle())
    }
}
