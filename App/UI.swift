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

// The website's fonts, at fixed sizes so system font changes cannot replace or resize them.
extension Font {
    static func site(_ size: CGFloat = 17, bold: Bool = false) -> Font {
        .custom(bold ? "AtkinsonHyperlegible-Bold" : "AtkinsonHyperlegible-Regular", fixedSize: size)
    }
    static func head(_ size: CGFloat) -> Font { Font(UIFont.head(size) as CTFont) }
}
extension UIFont {
    static func head(_ size: CGFloat) -> UIFont {
        let axes: [Int: CGFloat] = [2003265652: 800, 1869640570: min(96, max(12, size))] // weight, optical size
        let d = UIFontDescriptor(fontAttributes: [.name: "BricolageGrotesque-96ptExtraBold",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes])
        return UIFont(descriptor: d, size: size)
    }
}

@MainActor func setUpFonts() {
    for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
    UINavigationBar.appearance().titleTextAttributes = [.font: UIFont.head(18)]
    UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFont.head(34)]
}

struct Word: Identifiable { let id: Int; let start: Int; var letters: [Character]; let italic: Bool; let bold: Bool }
struct Line { let words: [Word]; let gap: Bool }
struct Block: Identifiable { let id: Int; let speech: Bool; var lines: [Line] }

// *actions* are italic, **bold** is bold, and "speech" gets its own bubble without the quote marks.
func parse(_ text: String, upTo limit: Int) -> [Block] {
    var blocks: [Block] = [], words: [Word] = []
    var word: Word?
    var speech = false, closing = false, italic = false, bold = false
    var stars = 0, count = 0, breaks = 0
    var gap = false
    func endWord() { if let w = word { words.append(w); word = nil; count += 1 } }
    func endLine() {
        endWord()
        if words.isEmpty { return }
        if blocks.last?.speech == speech { blocks[blocks.count - 1].lines.append(Line(words: words, gap: gap)) }
        else { blocks.append(Block(id: blocks.count, speech: speech, lines: [Line(words: words, gap: gap)])) }
        words = []; gap = false
    }
    func flushStars() {
        if stars >= 2 { bold.toggle() } else if stars == 1 { italic.toggle() }
        stars = 0
    }
    for (i, ch) in text.enumerated() {
        if i > limit { break }
        if ch == "*" { stars += 1; continue }
        flushStars()
        if !ch.isNewline { breaks = 0 }
        if closing && !".,!?;:…".contains(ch) { endLine(); speech = false; closing = false }
        if ch == "“" || (ch == "\"" && !speech) { endLine(); speech = true }
        else if ch == "”" || ch == "\"" { closing = speech }
        else if ch.isNewline { endLine(); speech = false; closing = false; breaks += 1; if breaks > 1 && !blocks.isEmpty { gap = true } }
        else {
            if word == nil { word = Word(id: count, start: i, letters: [], italic: italic, bold: bold) }
            word?.letters.append(ch)
            if ch == " " { endWord() }
        }
    }
    endLine()
    return blocks
}

struct Speech: ViewModifier {
    let mine: Bool
    func body(content: Content) -> some View {
        let fill = mine ? Color.white : Color.paper
        content.padding(.horizontal, 13).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 16).fill(fill))
            .background(alignment: .bottomLeading) {
                Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 11, y: 0)); p.addLine(to: CGPoint(x: 0, y: 9)); p.closeSubpath() }
                    .fill(fill).frame(width: 11, height: 9).offset(x: 14, y: 7)
            }
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .padding(.bottom, 8)
    }
}

// One renderer for typing and finished replies, so nothing moves when typing ends.
struct RichText: View {
    let text: String
    let mine: Bool
    var shown = Int.max
    var body: some View {
        if text.count > 6000 && shown == Int.max { Text(text).font(.site()) }
        else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(parse(text, upTo: shown == Int.max ? shown : shown + 12)) { block in
                    if block.speech { lines(block).modifier(Speech(mine: mine)) } else { lines(block) }
                }
            }
        }
    }
    private func lines(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(block.lines.enumerated()), id: \.offset) { _, line in
                Flow { ForEach(line.words) { word($0, block.speech) } }.padding(.top, line.gap ? 12 : 0)
            }
        }
    }
    @ViewBuilder private func word(_ w: Word, _ speech: Bool) -> some View {
        let dark = Color(0x101a3d, 0x101a3d)
        let base = speech ? (mine ? dark : Color.ink) : (mine ? Color.white : Color.ink)
        let color = w.italic && !speech ? (mine ? Color.white.opacity(0.85) : Color.soft) : base
        let font = w.italic ? Font.custom("AtkinsonHyperlegible-Italic", fixedSize: 17) : Font.site(17, bold: w.bold)
        if shown > w.start && shown - w.start > w.letters.count + 30 {
            Text(String(w.letters)).font(font).foregroundColor(color)
        } else {
            HStack(spacing: 0) {
                ForEach(Array(w.letters.enumerated()), id: \.offset) { n, ch in
                    let on = shown > w.start + n
                    Text(String(ch)).font(font).foregroundColor(color)
                        .opacity(on ? 1 : 0).blur(radius: on ? 0 : 7).offset(y: on ? 0 : 7)
                        .animation(.easeOut(duration: 0.45), value: on)
                }
            }
        }
    }
}

@MainActor final class Typer: ObservableObject {
    @Published var shown = 0
    private(set) var text = ""
    private var letters: [Character] = []
    private var words = 0
    private var task: Task<Void, Never>?
    var done: Bool { shown >= letters.count }
    func set(_ new: String) {
        text = new
        letters = Array(new)
        guard task == nil else { return }
        task = Task {
            while !Task.isCancelled && !done {
                if letters[shown] == " " { words += 1 }
                shown += 1
                // Same pace as the website: it speeds up per word, not per letter.
                let ms = max(16, 30 - Double(words) * 0.2)
                try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000))
            }
            task = nil
        }
    }
    func reset() { task?.cancel(); task = nil; text = ""; letters = []; words = 0; shown = 0 }
}

struct Flow: Layout {
    private func arrange(_ proposed: CGFloat?, _ views: Subviews) -> (points: [CGPoint], sizes: [CGSize], size: CGSize) {
        // Never lay out on an endless line: that made the screen wider than the device and shake.
        let width = proposed.map { $0.isFinite ? $0 : 600 } ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = [], sizes: [CGSize] = []
        for v in views {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0 && x + s.width > width { x = 0; y += row; row = 0 }
            points.append(CGPoint(x: x, y: y)); sizes.append(s)
            x += s.width; row = max(row, s.height); widest = max(widest, x)
        }
        return (points, sizes, CGSize(width: min(widest, width), height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(bounds.width, subviews)
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + a.points[i].x, y: bounds.minY + a.points[i].y), proposal: ProposedViewSize(a.sizes[i]))
        }
    }
}
