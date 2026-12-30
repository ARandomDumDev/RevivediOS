import Foundation
import Network
import Security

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

struct Person: Identifiable { let id: Int; let name, tagline, tag: String; let image: String? }
struct Message: Decodable, Identifiable { let id: Int; let role: String; let alts: [String]; let idx, stars: Int
    var text: String { alts.indices.contains(idx) ? alts[idx] : "" } }
struct Job: Decodable { let none, done, regen: Bool?; let pos: Int?; let text, note, error: String? }

@MainActor final class API: ObservableObject {
    @Published var signedIn = UserDefaults.standard.bool(forKey: "signedIn") {
        didSet { UserDefaults.standard.set(signedIn, forKey: "signedIn") } }
    @Published var online = true
    @Published var waitingRoom = false
    @Published var serverStatusCode = 0
    @Published var server = UserDefaults.standard.string(forKey: "server")
        ?? Bundle.main.object(forInfoDictionaryKey: "ServerURL") as? String ?? "https://revived.nexusnet.party"
    var csrf = ""
    private let monitor = NWPathMonitor()
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 420
        return URLSession(configuration: c)
    }()

    init() {
        restoreCookie()
        monitor.pathUpdateHandler = { [weak self] p in
            Task { @MainActor in self?.online = p.status == .satisfied } }
        monitor.start(queue: .global())
    }

    func url(_ path: String) -> URL? { URL(string: path, relativeTo: URL(string: server))?.absoluteURL }

    // Only reads are retried. Repeating a write could send a message twice.
    func request(_ path: String, body: Data? = nil, type: String = "", timeout: TimeInterval = 20) async throws -> (Data, HTTPURLResponse) {
        guard let url = url(path), url.scheme == "https" else { throw Fail.unreachable("The server address must start with https://") }
        var r = URLRequest(url: url)
        r.timeoutInterval = timeout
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
                if http.statusCode == 502 {
                    waitingRoom = true
                    serverStatusCode = 502
                } else if http.statusCode < 500 {
                    waitingRoom = false
                    serverStatusCode = 0
                }
                if http.statusCode < 500 { saveCookie(); return (data, http) }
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

    // The waiting room checks gently in the background instead of making users
    // repeatedly tap Retry while the gateway is still unavailable.
    func retryServer() async {
        do {
            let (_, response) = try await request("/", timeout: 12)
            if response.statusCode < 500 {
                waitingRoom = false
                serverStatusCode = 0
            }
        } catch {
            // Keep the waiting room visible until a healthy response arrives.
        }
    }

    func check(_ data: Data, _ http: HTTPURLResponse) throws {
        if http.url?.path == "/login" { signedIn = false; throw Fail.signedOut }
        if http.statusCode == 429 { throw Fail.server("Too many tries. Wait a minute.") }
        if http.statusCode == 404 { throw Fail.server("Not found. It may have been deleted or hidden.") }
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

    // The login page and home page both carry the CSRF token the site expects.
    func readToken(_ data: Data) throws {
        let html = String(decoding: data, as: UTF8.self)
        guard let m = html.range(of: #"name=csrf value="[0-9a-f]+"#, options: .regularExpression),
              let token = html[m].split(separator: "\"").last else { throw Fail.server("This is not a Revived AI server.") }
        csrf = String(token)
    }

    func page(_ path: String) async throws -> String {
        let (d, h) = try await request(path)
        try check(d, h)
        try readToken(d)
        return String(decoding: d, as: UTF8.self)
    }

    private func refreshToken() async throws { _ = try await page("/") }

    // The site has no JSON list of characters, so read them from its home page.
    func home(_ search: String, _ tag: String) async throws -> (all: [Person], recent: [Person]) {
        let q = search.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let html = try await page("/?s=\(q)&tag=\(tag)")
        guard let start = html.range(of: "<h2>All characters</h2>") else {
            throw Fail.server("The website's layout changed, so the app cannot read the character list.")
        }
        let picture = #"(?:<img class=av src="/uploads/([^"]+)" alt="">|<span class=av>.*?</span>)"#
        let cards = try people(String(html[start.upperBound...]), #"<a href="/chat/(\d+)">"# + picture + #"<span><b class=name>(.*?)</b><span>(.*?)</span><span>([^<]*)"#)
        var recent: [Person] = []
        if let a = html.range(of: "<h2>Recent chats</h2>"), let b = html.range(of: "action=/logout", range: a.upperBound..<html.endIndex) {
            recent = try people(String(html[a.upperBound..<b.lowerBound]), #"<a href="/chat/(\d+)" class="[^"]*">"# + picture + #"(.*?)</a>"#)
        }
        return (cards, recent)
    }

    private func people(_ text: String, _ pattern: String) throws -> [Person] {
        let list = text as NSString
        let card = try NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators)
        return card.matches(in: text, range: NSRange(location: 0, length: list.length)).compactMap { m in
            func part(_ i: Int) -> String? {
                i >= m.numberOfRanges || m.range(at: i).location == NSNotFound ? nil : list.substring(with: m.range(at: i))
            }
            func plain(_ t: String?) -> String {
                [("&lt;", "<"), ("&gt;", ">"), ("&#34;", "\""), ("&#39;", "'"), ("&amp;", "&")]
                    .reduce((t ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            }
            guard let id = part(1).flatMap({ Int($0) }) else { return nil }
            return Person(id: id, name: plain(part(3)), tagline: plain(part(4)), tag: plain(part(5)), image: part(2))
        }
    }

    // The site's login cookie ends when an app closes, so keep a copy in the Keychain.
    private var keychain: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "revived.session",
         kSecAttrAccount as String: server]
    }

    private func saveCookie() {
        guard let u = url("/"), let c = HTTPCookieStorage.shared.cookies(for: u)?.first(where: { $0.name == "session" }) else { return }
        SecItemDelete(keychain as CFDictionary)
        var item = keychain
        item[kSecValueData as String] = Data(c.value.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }

    private func restoreCookie() {
        var query = keychain
        query[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let host = url("/")?.host,
              let c = HTTPCookie(properties: [.name: "session", .value: String(decoding: data, as: UTF8.self),
                                              .domain: host, .path: "/", .secure: "TRUE"]) else { return }
        HTTPCookieStorage.shared.setCookie(c)
    }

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

    func form(_ path: String, _ fields: [String: String]) async throws -> (Data, HTTPURLResponse) {
        let s = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&")
        return try await request(path, body: Data(s.utf8), type: "application/x-www-form-urlencoded")
    }

    func login(name: String, password: String, signup: Bool) async throws {
        let (first, _) = try await request("/login")
        try readToken(first)
        var f = ["csrf": csrf, "name": name, "password": password, "do": signup ? "signup" : "login"]
        if signup { f["adult"] = "on"; f["agree"] = "on" }
        let (d, h) = try await form("/login", f)
        if h.statusCode == 429 { throw Fail.server("Too many tries. Wait a few minutes.") }
        if h.url?.path == "/login" || h.statusCode >= 400 {
            throw Fail.server(signup ? "Pick a free username and a password of 8+ characters." : "Wrong username or password.")
        }
        try readToken(d)
        signedIn = true
    }

    func newChat(_ id: Int) async throws {
        try await refreshToken()
        let (d, h) = try await form("/chat/\(id)", ["csrf": csrf, "do": "reset"])
        try check(d, h)
    }

    func logout() async {
        _ = try? await form("/logout", ["csrf": csrf])
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        SecItemDelete(keychain as CFDictionary)
        csrf = ""; signedIn = false
    }

    func setServer(_ s: String) {
        server = s.trimmingCharacters(in: .whitespaces)
        UserDefaults.standard.set(server, forKey: "server")
    }
}
