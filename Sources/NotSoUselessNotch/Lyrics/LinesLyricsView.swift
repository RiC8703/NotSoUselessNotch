import SwiftUI

/// "Lines": Apple-Music-style synced lyrics.
///
/// The active line sits at `anchor` (fraction of the height). Its words fill from dim to
/// bright left to right as they're sung, lifting slightly with a soft glow. Other lines are
/// dimmed and blurred by their distance from the active one. Clicking a line seeks to it.
struct LinesLyricsView: View {
    @ObservedObject var store: NowPlayingStore
    let lyrics: Lyrics
    var fontSize: CGFloat = 44
    var anchor: CGFloat = 0.36

    private var font: Font { .system(size: fontSize, weight: .bold) }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: fontSize * 0.55) {
                        ForEach(lyrics.lines) { line in
                            LyricLineRow(store: store, line: line, activeIndex: store.activeLine,
                                         fontSize: fontSize)
                                .id(line.id)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onPress { store.send(.seek(line.start)) }
                        }
                    }
                    .padding(.top, geo.size.height * anchor)
                    .padding(.bottom, geo.size.height * (1 - anchor))
                }
                .scrollDisabled(true)
                .onAppear {
                    proxy.scrollTo(store.activeLine ?? lyrics.lines.first?.id, anchor: UnitPoint(x: 0, y: anchor))
                }
                .onChange(of: store.activeLine) { _, newValue in
                    withAnimation(.spring(response: 0.75, dampingFraction: 0.88)) {
                        proxy.scrollTo(newValue ?? lyrics.lines.first?.id, anchor: UnitPoint(x: 0, y: anchor))
                    }
                }
            }
            // Fade lines out toward the top and bottom edges.
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.14),
                    .init(color: .black, location: 0.80),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
        }
    }
}

private struct LyricLineRow: View {
    @ObservedObject var store: NowPlayingStore
    let line: LyricLine
    let activeIndex: Int?
    let fontSize: CGFloat

    private var distance: Int { line.id - (activeIndex ?? -1) }
    private var isActive: Bool { distance == 0 }
    private var font: Font { .system(size: fontSize, weight: .bold) }

    var body: some View {
        Group {
            if line.isInterlude {
                if isActive {
                    TimelineView(.animation(paused: !store.isPlaying)) { context in
                        InterludeDots(progress: progress(at: context.date), fontSize: fontSize)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                }
            } else if isActive {
                TimelineView(.animation(paused: !store.isPlaying)) { context in
                    SungWords(line: line, time: store.currentPosition(at: context.date), fontSize: fontSize)
                }
            } else {
                Text(line.text)
                    .font(font)
                    .foregroundStyle(.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .blur(radius: isActive ? 0 : min(CGFloat(abs(distance)) * 0.8, 3.2))
        .scaleEffect(isActive ? 1 : 0.96, anchor: .leading)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: activeIndex)
    }

    private func progress(at date: Date) -> Double {
        let t = store.currentPosition(at: date)
        return min(max((t - line.start) / max(line.end - line.start, 0.1), 0), 1)
    }
}

/// The active line, one word at a time.
private struct SungWords: View {
    let line: LyricLine
    let time: Double
    let fontSize: CGFloat

    var body: some View {
        WordFlow(spacing: fontSize * 0.25, lineSpacing: fontSize * 0.1) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { _, word in
                let p = min(max((time - word.start) / max(word.end - word.start, 0.05), 0), 1)
                LyricWordView(text: word.text, progress: p, fontSize: fontSize)
            }
        }
    }
}

private struct LyricWordView: View {
    let text: String
    let progress: Double
    let fontSize: CGFloat

    var body: some View {
        let font = Font.system(size: fontSize, weight: .bold)
        // Soft leading edge: fully lit up to `a`, fading to unlit at `b`.
        let a = min(max(progress * 1.3 - 0.3, 0), 1)
        let b = min(max(progress * 1.3, 0), 1)
        let eased = 1 - pow(1 - progress, 3)
        let glow = progress > 0 && progress < 1 ? sin(progress * .pi) : 0

        Text(text)
            .font(font)
            .foregroundStyle(.white.opacity(0.4))
            .overlay(alignment: .leading) {
                Text(text)
                    .font(font)
                    .foregroundStyle(.white)
                    .mask(
                        LinearGradient(stops: [.init(color: .black, location: a),
                                               .init(color: .clear, location: b)],
                                       startPoint: .leading, endPoint: .trailing)
                    )
            }
            .shadow(color: .white.opacity(0.45 * glow), radius: fontSize * 0.22)
            .offset(y: -fontSize * 0.05 * eased)
    }
}

/// Three dots that fill one after another across an instrumental gap, breathing gently.
private struct InterludeDots: View {
    let progress: Double
    let fontSize: CGFloat

    var body: some View {
        let breathe = 1 + 0.08 * sin(progress * .pi * 6)
        HStack(spacing: fontSize * 0.28) {
            ForEach(0..<3, id: \.self) { i in
                let p = min(max(progress * 3 - Double(i), 0), 1)
                Circle()
                    .fill(.white.opacity(0.35 + 0.65 * p))
                    .frame(width: fontSize * 0.32, height: fontSize * 0.32)
            }
        }
        .scaleEffect(breathe * (progress > 0.92 ? 1 - (progress - 0.92) * 4 : 1), anchor: .leading)
        .padding(.vertical, fontSize * 0.2)
    }
}
