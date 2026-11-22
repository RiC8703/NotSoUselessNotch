import AppKit
import EventKit

/// Events for the island's calendar page (read only): five days back to five days ahead.
/// Asks for calendar access the first time the page opens.
final class CalendarService: ObservableObject {
    struct Event: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let color: NSColor
    }

    enum State {
        case idle
        case denied
        case ready
    }

    /// How many days either side of today the page can browse.
    static let range = 5

    @Published private(set) var state: State = .idle
    /// Events per day, keyed by the day's start. A multi-day event appears on each of its days.
    @Published private(set) var days: [Date: [Event]] = [:]

    private let store = EKEventStore()
    private var observing = false

    func refresh() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined:
            store.requestFullAccessToEvents { [weak self] granted, _ in
                DispatchQueue.main.async {
                    if granted { self?.load() } else { self?.state = .denied }
                }
            }
        case .fullAccess:
            load()
        default:
            state = .denied
        }
    }

    /// Events on the day `offset` days from today (all-day first, then by start time).
    func events(dayOffset offset: Int) -> [Event] {
        days[Self.day(offset)] ?? []
    }

    static func day(_ offset: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date()))!
    }

    private func load() {
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                self?.load()
            }
        }
        let cal = Calendar.current
        let first = Self.day(-Self.range)
        let afterLast = Self.day(Self.range + 1)
        let predicate = store.predicateForEvents(withStart: first, end: afterLast, calendars: nil)
        let all = store.events(matching: predicate).map {
            Event(id: ($0.eventIdentifier ?? UUID().uuidString) + "\($0.startDate.timeIntervalSince1970)",
                  title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate,
                  isAllDay: $0.isAllDay, color: $0.calendar.color ?? .systemBlue)
        }

        var grouped: [Date: [Event]] = [:]
        for offset in -Self.range...Self.range {
            let dayStart = Self.day(offset)
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
            grouped[dayStart] = all
                .filter { $0.start < dayEnd && $0.end > dayStart }
                .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
        }
        days = grouped
        state = .ready
    }
}
