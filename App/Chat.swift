import SwiftUI

struct ChatView: View {
    @EnvironmentObject var api: API
    @Environment(\.scenePhase) private var phase
    let person: Person
    @StateObject private var typer = Typer()
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var status = ""
    @State private var busy = false
    @State private var loaded = false
    @State private var skip = false
    @State private var redoing = false
    @State private var confirmReset = false
    @State private var settings = false
    @State private var pinned = true
    @State private var height: CGFloat = 0
    @State private var editing: Message?
    @State private var edited = ""
    @State private var follower: Task<Void, Never>?
    init(person: Person) { self.person = person }
    private var chat: String { "/api/chat/\(person.id)" }
    private var job: String { "/api/job/\(person.id)" }
    private var visible: [Message] { redoing && messages.last?.role == "assistant" ? Array(messages.dropLast()) : messages }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 18) {
                    if messages.count >= 30 { Button("Load earlier") { Task { await older() } } }
                    ForEach(visible) { row($0) }
                    if busy { liveRow }
                    else if messages.count > 1, let last = messages.last, last.role == "assistant" { tools(last) }
                    Color.clear.frame(height: 1).id("end").onAppear { pinned = true }
                }.padding().frame(maxWidth: 820).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.last?.id) { _ in withAnimation(.easeOut(duration: 0.35)) { scroll.scrollTo("end", anchor: .bottom) } }
            .simultaneousGesture(DragGesture().onChanged { if $0.translation.height > 10 { pinned = false } })
            .onChange(of: height) { _ in
                if pinned { withAnimation(.easeOut(duration: 0.45)) { scroll.scrollTo("end", anchor: .bottom) } }
            }
        }
        .background(Color.paper).foregroundColor(Color.ink)
        .safeAreaInset(edge: .bottom) { composer }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack { Avatar(person: person, size: 34); Text(person.name).font(.head(18)) }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("Undo my last message") { change(["action": "rewind"]) }
                    Button("New chat", role: .destructive) { confirmReset = true }
                    Button("Memory and character") { settings = true }
                } label: { Image(systemName: "ellipsis.circle") }.disabled(busy)
            }
        }
        .confirmationDialog("Erase this chat and start again?", isPresented: $confirmReset) {
            Button("Erase chat", role: .destructive) { reset() }
        }
        .alert("Edit message", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Message", text: $edited)
            Button("Save") { if let m = editing { change(["action": "edit", "id": m.id, "text": edited]) } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $settings, onDismiss: { resume() }) { ChatSettings(id: person.id) }
        .onAppear { resume() }
        .onDisappear { follower?.cancel(); typer.reset() }
        .onChange(of: phase) { if $0 == .active { resume() } }
        .onChange(of: api.online) { if $0 { resume() } }
    }

    private func row(_ m: Message) -> some View {
        let mine = m.role == "user"
        return HStack(alignment: .top, spacing: 10) {
            if mine { Spacer(minLength: 48) } else { Avatar(person: person, size: 36) }
            bubble(mine) { RichText(text: m.text, mine: mine) }
                .contextMenu {
                    Button("Copy") { UIPasteboard.general.string = m.text }
                    Button("Edit") { edited = m.text; editing = m }
                    Button("Delete", role: .destructive) { change(["action": "remove", "id": m.id]) }
                }
            if !mine { Spacer(minLength: 24) }
        }
    }

    private func bubble<C: View>(_ mine: Bool, @ViewBuilder content: () -> C) -> some View {
        let fill = LinearGradient(colors: mine ? [Color.cobalt, Color(0x6a3be8, 0x7b4cf5)] : [Color.wash, Color.wash], startPoint: .topLeading, endPoint: .bottomTrailing)
        return content()
            .padding(.horizontal, 16).padding(.vertical, 10)
            .foregroundColor(mine ? Color.white : Color.ink)
            .background(BubbleShape(mine: mine).fill(fill))
            .overlay(BubbleShape(mine: mine).stroke(mine ? Color.clear : Color.line))
    }

    private var liveRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(person: person, size: 36)
            bubble(false) {
                if typer.text.isEmpty { Dots() }
                else { RichText(text: typer.text, mine: false, shown: typer.shown).frame(maxWidth: .infinity, alignment: .leading) }
            }
            Spacer(minLength: 24)
        }
        .background(GeometryReader { g in Color.clear.onChange(of: g.size.height) { height = $0 } })
    }

    private func tools(_ m: Message) -> some View {
        HStack(spacing: 14) {
            Button { pick(m, m.idx - 1, 0) } label: { Image(systemName: "chevron.left") }.disabled(m.idx == 0)
            Text("\(m.idx + 1) / \(m.alts.count)")
            Button { if m.idx < m.alts.count - 1 { pick(m, m.idx + 1, 0) } else { run("regen", "") } } label: { Image(systemName: "chevron.right") }
            Button { run("regen", "") } label: { Label("Retry", systemImage: "arrow.clockwise") }
            ForEach(1..<5, id: \.self) { s in
                Button { pick(m, m.idx, s) } label: { Image(systemName: s <= m.stars ? "star.fill" : "star") }
                    .accessibilityLabel("Rate \(s) of 4 stars")
            }
            Spacer()
        }.font(.site(15)).foregroundColor(Color.soft).padding(.leading, 46)
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if !status.isEmpty { Text(status).font(.site(13)).foregroundColor(Color.soft) }
            if !loaded { Button("Try again") { resume() } }
            else if busy && status.contains("line") { Button("Push forward") { Task { try? await api.post(job, ["action": "push"]) } }.buttonStyle(.bordered) }
            else if !busy { moves }
            HStack(alignment: .bottom) {
                TextField("Message \(person.name)", text: $draft, axis: .vertical).lineLimit(1...6).padding(.leading, 14).padding(.vertical, 12)
                Button {
                    if busy { skip = true; Task { try? await api.post(job, ["action": "stop"]) } }
                    else { run("send", draft.trimmingCharacters(in: .whitespacesAndNewlines)) }
                } label: {
                    Image(systemName: busy ? "stop.fill" : draft.isEmpty ? "arrow.right" : "arrow.up")
                        .font(.title3.bold()).foregroundColor(.white).frame(width: 46, height: 46).background(Circle().fill(Color.cobalt))
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!loaded).accessibilityLabel(busy ? "Stop" : draft.isEmpty ? "Continue" : "Send")
            }
            .padding(5).background(Color.wash).cornerRadius(28)
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(Color.line, lineWidth: 2))
        }.padding(.horizontal).padding(.vertical, 8).frame(maxWidth: 820).frame(maxWidth: .infinity).background(Color.paper)
    }

    private var moves: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                move("Plot twist", "*suddenly, something unexpected happens*")
                move("Look around", "*looks around carefully*")
                move("Wait and see", "*stays quiet and waits to see what you do*")
            }
        }
    }
    private func move(_ title: String, _ say: String) -> some View {
        Button(title) { run("send", say) }.font(.site(13, bold: true)).buttonStyle(.bordered).buttonBorderShape(.capsule)
    }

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
    private func change(_ body: [String: Any]) {
        Task {
            do { try await api.post(chat, body); await load() }
            catch let e { status = e.localizedDescription }
        }
    }
    private func pick(_ m: Message, _ idx: Int, _ stars: Int) { change(["action": "pick", "idx": idx, "stars": stars]) }
    private func reset() {
        Task {
            do { try await api.newChat(person.id); await load() }
            catch let e { status = e.localizedDescription }
        }
    }
    private func run(_ action: String, _ text: String) {
        follower?.cancel()
        typer.reset()
        pinned = true
        busy = true; skip = false; draft = ""; status = ""
        redoing = action == "regen"
        let before = messages.last?.id ?? 0
        follower = Task {
            var problem = ""
            do { try await api.post(chat, ["action": action, "text": text]) }
            catch let e { problem = e.localizedDescription }
            var arrived = false
            if action == "send" {
                let fresh = await load()
                arrived = fresh && messages.contains { $0.id > before && $0.role == "user" && $0.text == text }
            }
            if !problem.isEmpty && !arrived { draft = text }
            await follow()
            if !problem.isEmpty && !arrived { status = problem + " Check the chat before sending again." }
        }
    }
    private func follow() async {
        var fails: UInt64 = 0
        defer { if !Task.isCancelled { busy = false; redoing = false; typer.reset() } }
        while !Task.isCancelled {
            do {
                let s: Job = try await api.get(job)
                fails = 0
                if s.none == true { if busy { await load() }; return }
                busy = true
                redoing = s.regen == true
                let text = s.text ?? ""
                if !text.isEmpty { typer.set(text) }
                let pos = s.pos ?? 0
                status = pos > 0 ? "You are number \(pos) in line" : ""
                if s.done == true {
                    while !typer.done && !skip && !Task.isCancelled { try await Task.sleep(nanoseconds: 50_000_000) }
                    if !skip { try await Task.sleep(nanoseconds: 800_000_000) }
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

struct Dots: View {
    @State private var up = false
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Color.soft).frame(width: 7, height: 7).offset(y: up ? -5 : 0)
                    .animation(.easeInOut(duration: 0.45).repeatForever().delay(Double(i) * 0.15), value: up)
            }
        }.padding(.vertical, 6).onAppear { up = true }.accessibilityLabel("Typing")
    }
}
