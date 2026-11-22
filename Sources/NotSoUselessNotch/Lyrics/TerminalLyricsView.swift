import SwiftUI

/// "Terminal": the lyrics typed out line by line, like code. A terminal window logs each line;
/// the current one is typed in time with the words, with a blinking red block cursor.
/// Instrumental gaps show an ASCII progress bar.
struct TerminalLyricsView: View {
    @ObservedObject var store: NowPlayingStore
    let lyrics: Lyrics

    private let fontSize: CGFloat = 24
    private let promptColor = Color(red: 0.42, green: 0.9, blue: 0.55)
    private let cursorColor = Color(red: 1, green: 0.37, blue: 0.34)

    var body: some View {
        TimelineView(.animation(paused: !store.isPlaying)) { context in
            let head = LyricsPlayhead(lyrics: lyrics, time: store.currentPosition(at: context.date))
            let blinkOn = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            window {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    ForEach(pastLines(head), id: \.id) { line in
                        row(Text(line.text).foregroundColor(.white.opacity(0.5)))
                    }
                    if let line = head.line {
                        if line.isInterlude {
                            row(Text(progressBar(head.lineProgress)).foregroundColor(.white.opacity(0.6)))
                        } else {
                            let (typed, typing) = typedText(line, head: head)
                            row(Text(typed).foregroundColor(.white)
                                + Text("█").foregroundColor(cursorColor.opacity(typing || blinkOn ? 1 : 0)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .padding(.horizontal, 60)
        .padding(.vertical, 30)
    }

    // MARK: Pieces

    private var header: some View {
        (Text("~ % ").foregroundColor(promptColor)
         + Text("play \"\(store.track?.title ?? "")\" --by \"\(store.track?.artist ?? "")\"").foregroundColor(.white.opacity(0.85)))
            .font(.system(size: fontSize * 0.8, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .padding(.bottom, 6)
    }

    private func row(_ text: Text) -> some View {
        (Text("> ").foregroundColor(promptColor) + text)
            .font(.system(size: fontSize, weight: .medium, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The last few sung lines (skipping instrumental gaps); older ones scroll off the top.
    private func pastLines(_ head: LyricsPlayhead) -> [LyricLine] {
        guard let i = head.lineIndex, i > 0 else { return [] }
        return Array(lyrics.lines[..<i].filter { !$0.isInterlude }.suffix(9))
    }

    /// Characters typed so far, following the word timing. `typing` is true mid-word.
    private func typedText(_ line: LyricLine, head: LyricsPlayhead) -> (String, Bool) {
        var out = ""
        var typing = false
        for word in line.words {
            let p = head.progress(of: word)
            if p >= 1 {
                out += word.text + " "
            } else if p > 0 {
                out += String(word.text.prefix(Int((Double(word.text.count) * p).rounded(.up))))
                typing = true
                break
            } else {
                break
            }
        }
        return (out, typing)
    }

    private func progressBar(_ p: Double) -> String {
        let width = 24
        let filled = Int(Double(width) * p)
        return "[" + String(repeating: "#", count: filled) + String(repeating: ".", count: width - filled)
            + "] \(Int(p * 100))%  instrumental"
    }

    /// A dark terminal window with traffic lights and a title bar.
    private func window<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                         Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { c in
                    Circle().fill(c).frame(width: 12, height: 12)
                }
                Spacer()
                Text("lyrics — zsh").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Color.white.opacity(0.06))
            content()
                .padding(24)
                .clipped()
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.05).opacity(0.9)))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
    }
}
