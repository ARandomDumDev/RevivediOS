import SwiftUI

struct ChatView: View {
    @EnvironmentObject var api: API
    @Environment(\.scenePhase) private var phase
    let person: Person
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var status = ""
    @State private var live = ""
    @State private var busy = false
    @State private var loaded = false
    @State private var confirmReset = false
    @State private var follower: Task<Void, Never>?
    init(person: Person) { self.person = person }
    private var chat: String { "/api/chat/\(person.id)" }
    private var job: String { "/api/job/\(person.id)" }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if messages.count >= 30 { Button("Load earlier") { Task { await older() } } }
                    ForEach(messages) { bubble($0.text, mine: $0.role == "user") }
                    if !live.isEmpty { bubble(live, mine: false) }
                    Color.clear.frame(height: 1).id("end")
                }.padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.last?.id) { _ in scroll.scrollTo("end") }
            .onChange(of: live) { _ in scroll.scrollTo("end") }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle(person.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("New chat") { confirmReset = true }.disabled(busy)
        }
        .confirmationDialog("Erase this chat and start again?", isPresented: $confirmReset) {
            Button("Erase chat", role: .destructive) {
                Task {
                    do { try await api.newChat(person.id); await load() }
                    catch let e { status = e.localizedDescription }
                }
            }
        }
        .onAppear { resume() }
        .onDisappear { follower?.cancel() }
        .onChange(of: phase) { if $0 == .active { resume() } }
        .onChange(of: api.online) { if $0 { resume() } }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
            HStack {
                if !loaded { Button("Try again") { resume() } }
                else if busy && status.contains("line") { Button("Push forward") { Task { try? await api.post(job, ["action": "push"]) } } }
                else if !busy && messages.count > 1 && messages.last?.role == "assistant" { Button("Regenerate") { run("regen", "") } }
            }.font(.footnote)
            HStack(alignment: .bottom) {
                TextField("Message", text: $draft, axis: .vertical).lineLimit(1...6).textFieldStyle(.roundedBorder)
                Button {
                    if busy { Task { try? await api.post(job, ["action": "stop"]) } }
                    else { run("send", draft.trimmingCharacters(in: .whitespacesAndNewlines)) }
                } label: {
                    Image(systemName: busy ? "stop.circle.fill" : draft.isEmpty ? "forward.circle.fill" : "arrow.up.circle.fill").font(.title)
                }.disabled(!loaded)
                 .accessibilityLabel(busy ? "Stop" : draft.isEmpty ? "Continue" : "Send")
            }
        }.padding(8).background(.bar)
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        let md = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(md ?? AttributedString(text))
            .textSelection(.enabled).padding(12)
            .background(mine ? Color.blue : Color(.secondarySystemBackground))
            .foregroundColor(mine ? .white : .primary)
            .cornerRadius(16)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    // Reload history and pick up any reply the server is still writing.
    private func resume() {
        follower?.cancel()
        follower = Task {
            await load()
            if !Task.isCancelled && loaded { await follow() }
        }
    }

    @discardableResult private func load() async -> Bool {
        do { messages = try await api.get(chat); loaded = true; status = ""; return true }
        catch is CancellationError { return false }
        catch let e { status = e.localizedDescription; return false }
    }

    private func older() async {
        guard let first = messages.first else { return }
        do { let more: [Message] = try await api.get("\(chat)?before=\(first.id)"); messages = more + messages }
        catch let e { status = e.localizedDescription }
    }

    private func run(_ action: String, _ text: String) {
        follower?.cancel()
        busy = true; draft = ""; status = "Sending…"
        let before = messages.last?.id ?? 0
        follower = Task {
            var problem = ""
            do { try await api.post(chat, ["action": action, "text": text]) }
            catch let e { problem = e.localizedDescription }
            let fresh = await load()
            // The connection can drop after the server got the message, so look before restoring it.
            let arrived = fresh && messages.contains { $0.id > before && $0.role == "user" && $0.text == text }
            if !problem.isEmpty && !arrived { draft = text }
            await follow()
            if !problem.isEmpty && !arrived { status = problem + " Check the chat before sending again." }
        }
    }

    private func follow() async {
        var fails: UInt64 = 0
        defer { if !Task.isCancelled { busy = false; live = "" } }
        while !Task.isCancelled {
            do {
                let s: Job = try await api.get(job)
                fails = 0
                if s.none == true { if busy { await load() }; return }
                busy = true
                live = s.text ?? ""
                let pos = s.pos ?? 0
                status = pos > 0 ? "You are number \(pos) in line" : live.isEmpty ? "\(person.name) is typing…" : ""
                if s.done == true {
                    await load()
                    let note = [s.note, s.error].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
                    if !note.isEmpty { status = note }
                    return
                }
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch is CancellationError { return }
            catch Fail.signedOut { return }
            catch let e {
                if !busy { status = e.localizedDescription; return }
                fails += 1
                status = "Reconnecting… the reply continues on the server."
                try? await Task.sleep(nanoseconds: min(fails, 5) * 1_000_000_000)
            }
        }
    }
}
