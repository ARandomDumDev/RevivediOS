import Foundation
import Network

enum Fail: LocalizedError {
    case offline, signedOut, unreachable(String), server(String)
    var errorDescription: String? {
        switch self {
        case .offline: return "You are offline."
        case .signedOut: return "Please log in again."
        case .unreachable(let m), .server(let m): return m
        }
    }
}

struct Person: Decodable, Identifiable { let id: Int; let name, tagline, tag: String; let image: String? }
struct Message: Decodable, Identifiable { let id: Int; let role: String; let alts: [String]; let idx: Int
    var text: String { alts.indices.contains(idx) ? alts[idx] : "" } }
struct Job: Decodable { let none, done, regen: Bool?; let pos: Int?; let text, note, error: String? }

@MainActor final class API: ObservableObject {
    @Published var signedIn = UserDefaults.standard.bool(forKey: "signedIn") {
        didSet { UserDefaults.standard.set(signedIn, forKey: "signedIn") } }
    @Published var online = true
    @Published var server = UserDefaults.standard.string(forKey: "server")
        ?? Bundle.main.object(forInfoDictionaryKey: "ServerURL") as? String ?? "https://revived.nexusnet.party"
    private var csrf = ""
    private let monitor = NWPathMonitor()
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    init() {
        monitor.pathUpdateHandler = { [weak self] p in
            Task { @MainActor in self?.online = p.status == .satisfied } }
        monitor.start(queue: .global())
    }

    func url(_ path: String) -> URL? { URL(string: path, relativeTo: URL(string: server))?.absoluteURL }

    // Only reads are retried. Repeating a write could send a message twice.
    private func request(_ path: String, body: Data? = nil, type: String = "") async throws -> (Data, HTTPURLResponse) {
        guard let url = url(path), url.scheme == "https" else { throw Fail.unreachable("The server address must start with https://") }
        var r = URLRequest(url: url)
        if let body {
            r.httpMethod = "POST"; r.httpBody = body
            r.setValue(type, forHTTPHeaderField: "Content-Type")
            r.setValue(csrf, forHTTPHeaderField: "X-CSRF")
        }
        let tries = body == nil ? 3 : 1
        var last = Fail.unreachable("Could not reach the server.")
        for n in 1...tries {
            do {
                let (data, resp) = try await session.data(for: r)
                guard let http = resp as? HTTPURLResponse else { throw last }
                if http.statusCode < 500 { return (data, http) }
                last = .server("The server has a problem (\(http.statusCode)). Try again shortly.")
            } catch let e as URLError {
                if e.code == .cancelled { throw CancellationError() }
                last = e.code == .notConnectedToInternet ? .offline
                    : .unreachable("Could not reach the server. \(e.localizedDescription)")
            }
            if n < tries { try await Task.sleep(nanoseconds: UInt64(n) * 1_000_000_000) }
        }
        throw last
    }

    private func check(_ data: Data, _ http: HTTPURLResponse) throws {
        if http.url?.path == "/login" { signedIn = false; throw Fail.signedOut }
        if http.statusCode == 429 { throw Fail.server("Too many tries. Wait a minute.") }
        if http.statusCode == 404 { throw Fail.server("Not found. Is mobile_api.py installed on the server?") }
        if http.statusCode >= 400 {
            let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw Fail.server(j?["error"] as? String ?? "The request failed (\(http.statusCode)).")
        }
    }

    func get<T: Decodable>(_ path: String) async throws -> T {
        let (d, h) = try await request(path)
        try check(d, h)
        do { return try JSONDecoder().decode(T.self, from: d) }
        catch { throw Fail.server("The server sent an unexpected reply.") }
    }

    private struct Me: Decodable { let csrf: String }
    private func refreshToken() async throws { let me: Me = try await get("/api/m/me"); csrf = me.csrf }

    func post(_ path: String, _ json: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: json)
        if csrf.isEmpty { try await refreshToken() }
        var (d, h) = try await request(path, body: body, type: "application/json")
        if h.statusCode == 400, (try? JSONSerialization.jsonObject(with: d)) == nil {
            try await refreshToken() // a rejected token means nothing ran, so one retry is safe
            (d, h) = try await request(path, body: body, type: "application/json")
        }
        try check(d, h)
    }

    private func form(_ path: String, _ fields: [String: String]) async throws -> (Data, HTTPURLResponse) {
        let s = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&")
        return try await request(path, body: Data(s.utf8), type: "application/x-www-form-urlencoded")
    }

    func login(name: String, password: String, signup: Bool) async throws {
        let (page, _) = try await request("/login")
        let html = String(decoding: page, as: UTF8.self)
        guard let m = html.range(of: #"name=csrf value="[0-9a-f]+"#, options: .regularExpression),
              let token = html[m].split(separator: "\"").last else { throw Fail.server("This is not a Revived AI server.") }
        csrf = String(token)
        var f = ["csrf": csrf, "name": name, "password": password, "do": signup ? "signup" : "login"]
        if signup { f["adult"] = "on"; f["agree"] = "on" }
        let (_, h) = try await form("/login", f)
        if h.statusCode == 429 { throw Fail.server("Too many tries. Wait a few minutes.") }
        if h.url?.path == "/login" || h.statusCode >= 400 {
            throw Fail.server(signup ? "Pick a free username and a password of 8+ characters." : "Wrong username or password.")
        }
        csrf = ""
        try await refreshToken()
        signedIn = true
    }

    func newChat(_ id: Int) async throws {
        try await refreshToken()
        let (d, h) = try await form("/chat/\(id)", ["csrf": csrf, "do": "reset"])
        try check(d, h)
    }

    func logout() async {
        _ = try? await form("/logout", ["csrf": csrf])
        session.configuration.httpCookieStorage?.removeCookies(since: .distantPast)
        csrf = ""; signedIn = false
    }

    func setServer(_ s: String) {
        server = s.trimmingCharacters(in: .whitespaces)
        UserDefaults.standard.set(server, forKey: "server")
    }
}
