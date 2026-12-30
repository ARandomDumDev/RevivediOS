import SwiftUI

extension Color {
    init(_ light: Int, _ dark: Int) {
        self.init(UIColor { t in
            let v = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let paper = Color(0xffffff, 0x0e1330)
    static let wash = Color(0xeef1fb, 0x181f47)
    static let ink = Color(0x101a3d, 0xeef0ff)
    static let soft = Color(0x56608a, 0xa7aed6)
    static let line = Color(0xd9def0, 0x2c356a)
    static let cobalt = Color(0x2340d9, 0x4a66f5)
    static let sun = Color(0xffd23f, 0xffd23f)
    static let side = Color(0x2340d9, 0x161e52)
    static let tints = [Color.sun, Color(0x9fe0c3, 0x9fe0c3), Color(0xffb4a2, 0xffb4a2), Color(0xc9bdff, 0xc9bdff), Color(0xa9d8ff, 0xa9d8ff)]
}

struct BubbleShape: Shape {
    var mine: Bool
    func path(in r: CGRect) -> Path {
        let big: CGFloat = 18
        let radii: [CGFloat] = [mine ? big : 4, big, mine ? 4 : big, big]
        let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        for i in [1, 2, 3, 0] { p.addArc(tangent1End: c[i], tangent2End: c[(i + 1) % 4], radius: radii[i]) }
        p.closeSubpath()
        return p
    }
}

// Text with *actions* dimmed and "speech" in its own bubble, like the website.
struct RichText: View {
    let text: String
    let mine: Bool
    private var parts: [(String, Bool)] {
        var out: [(String, Bool)] = []
        var rest = Substring(text)
        while let m = rest.range(of: "[\"“][^\"“”\n]+[\"”]", options: .regularExpression) {
            out.append((String(rest[..<m.lowerBound]), false))
            out.append((String(rest[m].dropFirst().dropLast()), true))
            rest = rest[m.upperBound...]
        }
        out.append((String(rest), false))
        return out.map { ($0.0.trimmingCharacters(in: .whitespacesAndNewlines), $0.1) }.filter { !$0.0.isEmpty }
    }
    private func styled(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        for run in a.runs where run.inlinePresentationIntent?.contains(.emphasized) == true {
            a[run.range].foregroundColor = mine ? Color.white.opacity(0.85) : Color.soft
        }
        return a
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                if part.1 {
                    Text(styled(part.0)).padding(.horizontal, 13).padding(.vertical, 6)
                        .background(mine ? Color.white : Color.paper)
                        .foregroundColor(mine ? Color(0x101a3d, 0x101a3d) : Color.ink)
                        .clipShape(Capsule(style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                } else { Text(styled(part.0)) }
            }
        }
    }
}

@MainActor final class Typer: ObservableObject {
    @Published var text = ""
    @Published var shown = 0
    private var task: Task<Void, Never>?
    var done: Bool { shown >= text.count }
    func set(_ new: String) {
        text = new
        guard task == nil else { return }
        task = Task {
            while !Task.isCancelled && !done {
                shown += 1
                let ms = max(10, 30 - Double(shown) * 0.2)
                try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000))
            }
            task = nil
        }
    }
    func reset() { task?.cancel(); task = nil; text = ""; shown = 0 }
}

struct Flow: Layout {
    private func arrange(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += row; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width; row = max(row, s.height); widest = max(widest, x)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = arrange(bounds.width, subviews).points
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + p[i].x, y: bounds.minY + p[i].y), proposal: .unspecified)
        }
    }
}

// Each word takes its space at once; its letters then float up out of a blur.
struct TypingText: View {
    struct Word: Identifiable { let id: Int; let start: Int; let letters: [Character]; let italic: Bool }
    @ObservedObject var typer: Typer
    private var lines: [[Word]] {
        var all: [[Word]] = [[]]
        var letters: [Character] = []
        var italic = false, wordItalic = false
        var start = 0, i = 0, id = 0
        func flush() {
            if !letters.isEmpty { all[all.count - 1].append(Word(id: id, start: start, letters: letters, italic: wordItalic)); id += 1; letters = [] }
        }
        for ch in typer.text {
            if i > typer.shown + 12 { break }
            if ch == "*" { italic.toggle() }
            else if ch.isNewline { flush(); all.append([]) }
            else {
                if letters.isEmpty { start = i; wordItalic = italic }
                letters.append(ch)
                if ch == " " { flush() }
            }
            i += 1
        }
        flush()
        return all.filter { !$0.isEmpty }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Flow { ForEach(line) { word($0) } }
            }
        }
    }
    @ViewBuilder private func word(_ w: Word) -> some View {
        let color = w.italic ? Color.soft : Color.ink
        let font = w.italic ? Font.body.italic() : Font.body
        if typer.shown > w.start + w.letters.count + 30 {
            Text(String(w.letters)).font(font).foregroundColor(color)
        } else {
            HStack(spacing: 0) {
                ForEach(Array(w.letters.enumerated()), id: \.offset) { n, ch in
                    let on = typer.shown > w.start + n
                    Text(String(ch)).font(font).foregroundColor(color)
                        .opacity(on ? 1 : 0).blur(radius: on ? 0 : 8).offset(y: on ? 0 : 7)
                        .animation(.easeOut(duration: 0.8), value: on)
                }
            }
        }
    }
}
