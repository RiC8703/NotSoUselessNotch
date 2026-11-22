import SwiftUI

/// Pages of the open island, one swipe (or tab click) apart.
enum IslandPage: Int, CaseIterable {
    case player, weather, calendar, controls

    var symbol: String {
        switch self {
        case .player: return "music.note"
        case .weather: return "cloud.sun.fill"
        case .calendar: return "calendar"
        case .controls: return "slider.horizontal.3"
        }
    }
}

/// Tab icons in the black strip left of the notch.
struct PageTabs: View {
    @ObservedObject var state: IslandState

    var body: some View {
        HStack(spacing: 4) {
            ForEach(IslandPage.allCases, id: \.self) { page in
                Image(systemName: page.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(state.page == page ? 1 : 0.4))
                    .frame(width: 24, height: 22)
                    .background(Capsule().fill(.white.opacity(state.page == page ? 0.16 : 0)))
                    .contentShape(Rectangle())
                    .onPress {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { state.page = page }
                    }
            }
        }
    }
}

// MARK: - Weather

struct WeatherPage: View {
    @ObservedObject var weather: WeatherService

    var body: some View {
        Group {
            switch weather.state {
            case .ready(let report):
                VStack(spacing: 12) {
                    HStack(alignment: .center, spacing: 14) {
                        Image(systemName: WeatherService.symbol(report.code, isDay: report.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 34))
                            .frame(width: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Int(report.temperature.rounded()))°")
                                .font(.system(size: 30, weight: .semibold, design: .rounded))
                            Text(WeatherService.describe(report.code))
                                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(report.place ?? "")
                                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if let high = report.high, let low = report.low {
                                Text("H \(Int(high.rounded()))°  L \(Int(low.rounded()))°")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                            }
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(report.hours) { hour in
                            VStack(spacing: 5) {
                                Text(hour.id.formatted(.dateTime.hour()))
                                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                                Image(systemName: WeatherService.symbol(hour.code, isDay: hour.isDay))
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 15))
                                    .frame(height: 18)
                                Text("\(Int(hour.temperature.rounded()))°")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            case .denied:
                PageMessage(symbol: "location.slash", text: "Allow Location in System Settings → Privacy & Security to see the weather")
            case .failed(let message):
                PageMessage(symbol: "exclamationmark.icloud", text: message)
            case .idle, .locating, .loading:
                PageMessage(symbol: "cloud.sun", text: "Getting the weather…")
            }
        }
        .foregroundStyle(.white)
        .onAppear { weather.refreshIfNeeded() }
    }
}

// MARK: - Calendar

/// A strip of days (five back, five ahead) and the chosen day's events.
struct CalendarPage: View {
    @ObservedObject var calendar: CalendarService
    /// Days from today; starts on today every time the page opens.
    @State private var offset = 0

    var body: some View {
        Group {
            switch calendar.state {
            case .ready:
                VStack(alignment: .leading, spacing: 8) {
                    DayStrip(calendar: calendar, offset: $offset)
                    Text(dayTitle)
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    eventList
                }
            case .denied:
                PageMessage(symbol: "calendar.badge.exclamationmark", text: "Allow Calendars in System Settings → Privacy & Security to see your events")
            case .idle:
                PageMessage(symbol: "calendar", text: "Loading your calendar…")
            }
        }
        .foregroundStyle(.white)
        .onAppear { calendar.refresh() }
    }

    @ViewBuilder private var eventList: some View {
        let events = calendar.events(dayOffset: offset)
        if events.isEmpty {
            Text("No events")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(events) { event in row(event) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(offset) // start at the top for each day
            .transition(.opacity)
        }
    }

    private func row(_ event: CalendarService.Event) -> some View {
        let now = Date()
        let isNow = !event.isAllDay && event.start <= now && event.end > now
        let isPast = event.end <= now
        return HStack(spacing: 10) {
            Capsule().fill(Color(nsColor: event.color)).frame(width: 4, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(timeText(event))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            if isNow {
                Text("Now").font(.system(size: 10.5, weight: .bold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color(nsColor: event.color).opacity(0.5)))
            }
        }
        .opacity(isPast ? 0.45 : 1)
    }

    private var dayTitle: String {
        switch offset {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
        default: return CalendarService.day(offset).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    private func timeText(_ e: CalendarService.Event) -> String {
        if e.isAllDay { return "All day" }
        let f = Date.FormatStyle.dateTime.hour().minute()
        return "\(e.start.formatted(f)) – \(e.end.formatted(f))"
    }
}

/// Eleven day buttons: weekday letter over the date. Today has a dot; days with events a faint one.
private struct DayStrip: View {
    @ObservedObject var calendar: CalendarService
    @Binding var offset: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(-CalendarService.range...CalendarService.range, id: \.self) { d in
                let date = CalendarService.day(d)
                let selected = d == offset
                let hasEvents = !calendar.events(dayOffset: d).isEmpty
                VStack(spacing: 1) {
                    Text(date.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(selected ? 0.9 : 0.45))
                    Text(date.formatted(.dateTime.day()))
                        .font(.system(size: 13, weight: selected ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? .black : .white.opacity(d < 0 ? 0.55 : 0.9))
                        .frame(width: 24, height: 22)
                        .background(Circle().fill(.white.opacity(selected ? 1 : 0)))
                    Circle()
                        .fill(d == 0 ? Color.red : .white.opacity(hasEvents ? 0.5 : 0))
                        .frame(width: 4, height: 4)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onPress {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = d }
                }
            }
        }
    }
}

// MARK: - Controls

struct ControlsPage: View {
    @ObservedObject var controls: SystemControls

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 24)
                    .contentShape(Rectangle())
                    .onPress { controls.setMuted(!controls.muted) }
                IslandSlider(value: controls.muted ? 0 : controls.volume) { controls.setVolume($0) }
            }
            if let brightness = controls.brightness {
                HStack(spacing: 12) {
                    Image(systemName: "sun.max.fill").font(.system(size: 15, weight: .semibold)).frame(width: 24)
                    IslandSlider(value: brightness) { controls.setBrightness($0) }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "hifispeaker.fill").font(.system(size: 10.5))
                Text(controls.outputName).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.5))
        }
        .foregroundStyle(.white)
        .onAppear { controls.beginWatching() }
        .onDisappear { controls.endWatching() }
    }

    private var volumeSymbol: String {
        if controls.muted || controls.volume == 0 { return "speaker.slash.fill" }
        return controls.volume < 0.34 ? "speaker.wave.1.fill" : controls.volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}

/// A drag slider that works in a window that never becomes key, with a haptic tick every 10%.
struct IslandSlider: View {
    let value: Float
    let onChange: (Float) -> Void
    @State private var dragging = false
    @State private var lastStep = -1

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(.white)
                    .frame(width: max(geo.size.height, geo.size.width * CGFloat(value)))
            }
            .scaleEffect(y: dragging ? 1.25 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragging)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let v = Float(min(max(g.location.x / geo.size.width, 0), 1))
                        let step = Int(v * 10)
                        if step != lastStep {
                            lastStep = step
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                        onChange(v)
                    }
                    .onEnded { _ in dragging = false; lastStep = -1 }
            )
        }
        .frame(height: 8)
    }
}

// MARK: - Headphones pop-down

/// Shown briefly under the notch when headphones connect: a slowly turning icon, a battery ring,
/// and per-bud levels.
struct HeadphoneHUD: View {
    let event: HeadphoneEvent
    let side: CGFloat
    let notchHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    Image(systemName: event.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .rotation3DEffect(.degrees(context.date.timeIntervalSinceReferenceDate * 60), axis: (0, 1, 0))
                }
                .frame(width: side)
                Spacer(minLength: 0)
                BatteryRing(level: event.headline)
                    .frame(width: side)
            }
            .frame(height: notchHeight)

            HStack(spacing: 8) {
                Text(event.name).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                if let l = event.left, let r = event.right {
                    Text("L \(l)%  R \(r)%").foregroundStyle(.white.opacity(0.6))
                } else if let m = event.main {
                    Text("\(m)%").foregroundStyle(.white.opacity(0.6))
                }
                if let c = event.caseLevel {
                    Text("Case \(c)%").foregroundStyle(.white.opacity(0.45))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(height: 30)
        }
        .foregroundStyle(.white)
    }
}

private struct BatteryRing: View {
    let level: Int?

    var body: some View {
        let fraction = Double(level ?? 0) / 100
        let color: Color = (level ?? 100) <= 20 ? .red : .green
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: 2.5)
            Circle().trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let level {
                Text("\(level)").font(.system(size: 7.5, weight: .bold)).monospacedDigit()
            }
        }
        .frame(width: 18, height: 18)
    }
}

struct PageMessage: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.white.opacity(0.6))
            Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
