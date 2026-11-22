import SwiftUI

/// "Lens": the whole line is on screen but out of focus; each word comes into focus as it's
/// sung (sharpens, brightens, grows a touch) while the next word waits half-focused. Lines
/// pass through the lens: the old one blurs and zooms past, the new one sharpens in.
struct LensLyricsView: View {
    @ObservedObject var store: NowPlayingStore
    let lyrics: Lyrics

    private let fontSize: CGFloat = 58

    var body: some View {
        TimelineView(.animation(paused: !store.isPlaying)) { context in
            let head = LyricsPlayhead(lyrics: lyrics, time: store.currentPosition(at: context.date))
            VStack(spacing: 40) {
                ZStack {
                    if let line = head.line, !line.isInterlude {
                        focusLine(line, head: head)
                            .id(line.id)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.88).combined(with: .opacity).combined(with: .blur(24)),
                                removal: .scale(scale: 1.18).combined(with: .opacity).combined(with: .blur(24))
                            ))
                    } else {
                        Circle()
                            .strokeBorder(.white.opacity(0.5), lineWidth: 2)
                            .frame(width: 60, height: 60)
                            .scaleEffect(1 + 0.12 * sin(context.date.timeIntervalSinceReferenceDate * 2))
                            .id(-1)
                            .transition(.opacity.combined(with: .blur(12)))
                    }
                }
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: head.lineIndex)

                // The next line waits far out of focus.
                if let next = head.nextLine, !next.isInterlude {
                    Text(next.text)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.25))
                        .blur(radius: 5)
                        .multilineTextAlignment(.center)
                        .id("next\(next.id)")
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 80)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func focusLine(_ line: LyricLine, head: LyricsPlayhead) -> some View {
        let current = head.wordIndex ?? -1
        return WordFlow(spacing: fontSize * 0.28, lineSpacing: fontSize * 0.18, alignment: .center) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { i, word in
                // focus: 0 = blurred and dim, 1 = sharp and bright.
                let focus: Double = {
                    if i < current { return 0.82 }                  // already sung: sharp, a touch dimmer
                    if i == current { return 0.82 + 0.18 * min(head.progress(of: word) * 3, 1) }
                    if i == current + 1 { return 0.45 }             // next word: waiting in the label
                    return 0.12
                }()
                Text(word.text)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.white.opacity(0.3 + 0.7 * focus))
                    .blur(radius: (1 - focus) * 9)
                    .scaleEffect(i == current ? 1.08 : 0.97 + 0.03 * focus)
                    .shadow(color: .white.opacity(i == current ? 0.35 : 0), radius: 14)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: current)
            }
        }
    }
}
