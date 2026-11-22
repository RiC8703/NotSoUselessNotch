import SwiftUI

/// "Big Words": one huge word at a time, centered. Each word springs in out of a blur while
/// the previous one drifts up and away. Short words are biggest; long words take the album
/// colour. The whole line sits small underneath for context.
struct BigWordsLyricsView: View {
    @ObservedObject var store: NowPlayingStore
    let lyrics: Lyrics
    let accent: Color

    var body: some View {
        TimelineView(.animation(paused: !store.isPlaying)) { context in
            let head = LyricsPlayhead(lyrics: lyrics, time: store.currentPosition(at: context.date))
            GeometryReader { geo in
                ZStack {
                    bigWord(head, width: geo.size.width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    contextLine(head)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, geo.size.height * 0.12)
                }
            }
        }
    }

    /// Key of the word on screen; changing it triggers the transition.
    private func key(_ head: LyricsPlayhead) -> String {
        guard let line = head.lineIndex else { return "intro" }
        guard let w = head.wordIndex else { return "line\(line)-rest" }
        return "\(line)-\(w)"
    }

    @ViewBuilder private func bigWord(_ head: LyricsPlayhead, width: CGFloat) -> some View {
        let k = key(head)
        ZStack {
            if let line = head.line, let w = head.wordIndex {
                let word = line.words[w]
                let seed = line.id * 31 + w
                let letters = word.text.count
                // Short words shout; long ones shrink to fit and take the accent colour.
                let size: CGFloat = letters <= 3 ? 170 : letters <= 6 ? 140 : 112
                let tilt = (seededRandom(seed) - 0.5) * 7
                Text(word.text)
                    .font(.system(size: size, weight: .black, design: .rounded))
                    .foregroundStyle(letters >= 7 ? accent : .white)
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .frame(maxWidth: width * 0.85)
                    .rotationEffect(.degrees(tilt))
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
                    .id(k)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.55).combined(with: .opacity).combined(with: .blur(16)),
                        removal: .offset(y: -60).combined(with: .opacity).combined(with: .blur(12))
                    ))
            } else {
                // Intro / instrumental gap.
                Text("• • •")
                    .font(.system(size: 80, weight: .black, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .id(k)
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.62), value: k)
    }

    /// The full line, small, with the current word highlighted.
    @ViewBuilder private func contextLine(_ head: LyricsPlayhead) -> some View {
        if let line = head.line, !line.isInterlude {
            HStack(spacing: 8) {
                ForEach(Array(line.words.enumerated()), id: \.offset) { i, word in
                    Text(word.text)
                        .foregroundStyle(.white.opacity(i == head.wordIndex ? 0.95 : (i < (head.wordIndex ?? -1) ? 0.55 : 0.3)))
                }
            }
            .font(.system(size: 20, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 60)
            .id(line.id)
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.3), value: line.id)
        }
    }
}
