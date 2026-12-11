import AppKit
import EventKit

/// The span's meetings, read from EventKit. See docs/features/calendar.md.
@MainActor
@Observable
final class CalendarStore {
    /// Flattened occurrences over `span`, newest query wins.
    private(set) var events: [MeetingEvent] = []
    private(set) var calendars: [MeetingCalendar] = []
    /// Asked on first read, not at launch: the TCC answer is an XPC round trip.
    private(set) var access: CalendarAccess {
        get {
            access(keyPath: \.access)
            if let knownAccess { return knownAccess }
            let current = Permissions.calendarAccess()
            knownAccess = current
            return current
        }
        set {
            withMutation(keyPath: \.access) { knownAccess = newValue }
        }
    }
    @ObservationIgnored private var knownAccess: CalendarAccess?
    /// The details page's meeting, re-read with every reload so an edit never shows stale.
    private(set) var details: MeetingDetails?

    /// Changing it re-reads: nothing may filter a snapshot into a span it never fetched.
    var span: MeetingSpan = .todayAndTomorrow {
        didSet {
            guard span != oldValue, lastReloadAt != nil else { return }
            reload()
        }
    }

    /// Fired whenever `events` changes, so the launcher's meeting slice is republished.
    @ObservationIgnored var onChange: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let hiddenKey = "hiddenMeetingCalendars"
    /// Exclusions, not inclusions, so a calendar added after this was written defaults to on.
    private var hiddenCalendarIDs: Set<String>
    private let openTargetsKey = "meetingCalendarOpenTargets"
    /// Only the calendars sent elsewhere, so a calendar added later opens in Calendar.
    private var openTargets: [String: CalendarOpenTarget]
    private let newEventCalendarKey = "newEventCalendar"
    /// Nil follows macOS's own default, which is also where a since-removed choice falls back.
    private(set) var newEventCalendarID: String?

    /// Built on first use, so a Mac with the feature off never loads EventKit at launch.
    @ObservationIgnored private var eventStore: EKEventStore?
    @ObservationIgnored private var changeObserver: NotificationToken?
    @ObservationIgnored private var wakeObserver: NotificationToken?
    @ObservationIgnored private var lastReloadAt: Date?

    /// Covers the day rolling over and a Mac that slept; edits come from EventKit.
    private static let staleAfter: TimeInterval = 10 * 60

    init() {
        hiddenCalendarIDs = Set(defaults.stringArray(forKey: hiddenKey) ?? [])
        let storedTargets = defaults.dictionary(forKey: openTargetsKey) as? [String: String] ?? [:]
        openTargets = storedTargets.compactMapValues(CalendarOpenTarget.init(rawValue:))
        newEventCalendarID = defaults.string(forKey: newEventCalendarKey)
    }

    /// TCC sends nothing when a grant changes in Settings, so anything acting on `access` re-reads.
    func refreshAccess() {
        access = Permissions.calendarAccess()
    }

    // MARK: - Lifecycle

    func start() {
        refreshAccess()
        guard access == .granted else { return }
        observeWake()
        // Deferred: the first EventKit query pays for its XPC warm-up, and launch protects itself.
        Task { reload() }
    }

    func stop() {
        changeObserver = nil
        wakeObserver = nil
        eventStore = nil
        lastReloadAt = nil
        publish([])
        calendars = []
        details = nil
    }

    /// Blitz's own consent dialog has already been accepted by the time this runs.
    func requestAccess() async -> Bool {
        let granted = await Permissions.requestCalendarAccess()
        refreshAccess()
        guard granted else { return false }
        // A store built before the grant never sees the new calendars; drop it and rebuild.
        changeObserver = nil
        eventStore = nil
        reload()
        return true
    }

    /// EventKit says when to reload; the palette adds one refresh per summon.
    private func observeStoreChanges() {
        guard changeObserver == nil, let eventStore else { return }
        let center = NotificationCenter.default
        let token = center.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        changeObserver = NotificationToken(token, center: center)
    }

    /// A Mac asleep through a meeting wakes with a stale snapshot and no edit to trigger a reload.
    private func observeWake() {
        guard wakeObserver == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        wakeObserver = NotificationToken(token, center: center)
    }

    // MARK: - Reading

    /// The per-minute refresh: cheap when the snapshot still holds, which is almost always.
    func reloadIfStale(now: Date) {
        guard let lastReloadAt else {
            reload()
            return
        }
        let aged = now.timeIntervalSince(lastReloadAt) >= Self.staleAfter
        // A day boundary invalidates the span itself, however fresh the snapshot is.
        let rolled = !Calendar.current.isDate(lastReloadAt, inSameDayAs: now)
        guard aged || rolled else { return }
        reload()
    }

    /// `EKEventStore` is not `Sendable`, so this stays on main; only pure values leave.
    func reload() {
        defer { refreshDetails() }
        refreshAccess()
        guard access == .granted else {
            publish([])
            return
        }
        let store = currentStore()
        observeStoreChanges()
        lastReloadAt = Date()

        let sources = store.calendars(for: .event)
        calendars =
            sources
            .map {
                MeetingCalendar(
                    id: $0.calendarIdentifier, title: $0.title, accountName: $0.source.title,
                    acceptsNewEvents: $0.allowsContentModifications)
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        let selected = sources.filter { !hiddenCalendarIDs.contains($0.calendarIdentifier) }
        guard !selected.isEmpty,
            let interval = span.interval(from: Date(), calendar: .current)
        else {
            publish([])
            return
        }
        // The predicate expands recurrence itself; rolling our own never works.
        let predicate = store.predicateForEvents(
            withStart: interval.start, end: interval.end, calendars: selected)
        publish(store.events(matching: predicate).compactMap(Self.meeting(from:)))
    }

    private func publish(_ next: [MeetingEvent]) {
        guard next != events else { return }
        events = next
        onChange?()
    }

    private static func meeting(from event: EKEvent) -> MeetingEvent? {
        // A cancelled event is not happening, so it never reaches a surface.
        guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
            let calendar = event.calendar
        else { return nil }
        let me = event.attendees?.first { $0.isCurrentUser }
        return MeetingEvent(
            id: occurrenceID(of: event, start: start),
            title: event.title ?? "(No Title)",
            start: start,
            end: end,
            isAllDay: event.isAllDay,
            isDeclined: me?.participantStatus == .declined,
            calendarID: calendar.calendarIdentifier,
            calendarName: calendar.title,
            calendarColor: color(of: calendar),
            calendarItemID: event.calendarItemIdentifier,
            link: MeetingLink.detect(
                fields: [event.url?.absoluteString, event.location, event.notes],
                account: accountEmail(of: me ?? event.organizer)))
    }

    private static func occurrenceID(of event: EKEvent, start: Date) -> MeetingEvent.ID {
        (event.eventIdentifier ?? event.calendarItemIdentifier)
            + "|\(start.timeIntervalSinceReferenceDate)"
    }

    private static func color(of calendar: EKCalendar) -> MeetingEvent.CalendarColor? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let components = calendar.cgColor?.converted(
                to: space, intent: .defaultIntent, options: nil)?.components,
            components.count >= 3
        else { return nil }
        return MeetingEvent.CalendarColor(
            red: components[0], green: components[1], blue: components[2])
    }

    /// The organizer covers an event booked with no guests and so no attendee list.
    private static func accountEmail(of participant: EKParticipant?) -> String? {
        guard let participant else { return nil }
        return MeetingLink.accountAddress(
            of: participant.url, isCurrentUser: participant.isCurrentUser)
    }

    func event(id: String) -> MeetingEvent? {
        events.first { $0.id == id }
    }

    // MARK: - Details

    func loadDetails(of meeting: MeetingEvent) {
        let next = fetchDetails(of: meeting)
        if next != details { details = next }
    }

    func clearDetails() {
        if details != nil { details = nil }
    }

    private func refreshDetails() {
        guard let shown = details?.meetingID else { return }
        let next = event(id: shown).flatMap(fetchDetails(of:))
        if next != details { details = next }
    }

    /// Only this occurrence's window is queried, so an open page costs one tiny fetch per reload.
    private func fetchDetails(of meeting: MeetingEvent) -> MeetingDetails? {
        guard let eventStore, let calendar = eventStore.calendar(withIdentifier: meeting.calendarID)
        else { return nil }
        // Padded, or a zero-length event would fall outside its own window.
        let predicate = eventStore.predicateForEvents(
            withStart: meeting.start, end: meeting.end.addingTimeInterval(1), calendars: [calendar])
        let match = eventStore.events(matching: predicate).first { event in
            event.startDate.map { Self.occurrenceID(of: event, start: $0) } == meeting.id
        }
        guard let match else { return nil }
        return MeetingDetails(
            meetingID: meeting.id, location: match.location, notes: match.notes,
            attendees: Self.attendees(of: match))
    }

    /// Who else was invited to the meeting under way, people only, for Live Transcript's names.
    func invitees(at now: Date) -> (others: [String], me: String?)? {
        guard let eventStore, let meeting = MeetingEvent.underway(in: events, at: now),
            let calendar = eventStore.calendar(withIdentifier: meeting.calendarID)
        else { return nil }
        let predicate = eventStore.predicateForEvents(
            withStart: meeting.start, end: meeting.end.addingTimeInterval(1), calendars: [calendar])
        guard
            let match = eventStore.events(matching: predicate).first(where: { event in
                event.startDate.map { Self.occurrenceID(of: event, start: $0) } == meeting.id
            })
        else { return nil }
        let people = (match.attendees ?? []).filter {
            $0.participantType == .person || $0.participantType == .unknown
        }
        func name(of participant: EKParticipant) -> String? {
            participant.name ?? MeetingLink.address(of: participant.url)
        }
        return (
            people.filter { !$0.isCurrentUser && $0.participantStatus != .declined }.compactMap(name),
            people.first(where: \.isCurrentUser).flatMap(name)
        )
    }

    private static func attendees(of event: EKEvent) -> [MeetingDetails.Attendee] {
        let organizer = event.organizer?.url
        return (event.attendees ?? []).compactMap { participant in
            guard let name = participant.name ?? MeetingLink.address(of: participant.url) else {
                return nil
            }
            return MeetingDetails.Attendee(
                name: name, response: response(to: participant.participantStatus),
                isOrganizer: participant.url == organizer)
        }
    }

    private static func response(
        to status: EKParticipantStatus
    ) -> MeetingDetails.Attendee.Response {
        switch status {
        case .accepted: .accepted
        case .tentative: .tentative
        case .declined: .declined
        default: .pending
        }
    }

    /// False means there is no such calendar, which is a report, not a silent no-op.
    func createEvent(_ draft: EventDraft, now: Date) -> Bool {
        saveNewEvent { event in
            event.title = draft.trimmedTitle
            event.startDate = draft.start(from: now)
            event.endDate = draft.end(from: now)
        } != nil
    }

    /// The calendar it landed on, or nil when that calendar is gone or refused the write.
    func createEvent(_ request: CalendarToolCatalog.NewEvent, in target: CalendarToolTarget)
        -> String?
    {
        guard access == .granted, let calendar = currentStore().calendar(withIdentifier: target.id)
        else { return nil }
        return saveNewEvent(on: calendar) { event in
            event.title = request.title
            event.isAllDay = request.isAllDay
            event.startDate = request.start
            event.endDate = request.end
            event.location = request.location
            event.notes = request.notes
        }
    }

    /// Every calendar a chat may write to, the one new events go to marked as the default.
    func newEventTargets() -> [CalendarToolTarget] {
        refreshAccess()
        guard access == .granted else { return [] }
        let open = currentStore().calendars(for: .event).filter(\.allowsContentModifications)
        return CalendarToolTarget.targets(
            open.map { ($0.calendarIdentifier, $0.title, $0.source.title) },
            defaultID: newEventCalendar()?.calendarIdentifier)
    }

    /// The choice in Settings while it still takes events, else macOS's own default.
    private func newEventCalendar() -> EKCalendar? {
        let store = currentStore()
        if let newEventCalendarID, let chosen = store.calendar(withIdentifier: newEventCalendarID),
            chosen.allowsContentModifications
        {
            return chosen
        }
        return store.defaultCalendarForNewEvents
    }

    private func saveNewEvent(on calendar: EKCalendar? = nil, _ fill: (EKEvent) -> Void) -> String? {
        let store = currentStore()
        guard access == .granted, let calendar = calendar ?? newEventCalendar() else { return nil }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        fill(event)
        guard (try? store.save(event, span: .thisEvent, commit: true)) != nil else { return nil }
        reload()
        return calendar.title
    }

    private func currentStore() -> EKEventStore {
        let store = eventStore ?? EKEventStore()
        eventStore = store
        return store
    }

    // MARK: - Chat tools

    /// Any window a chat asks about, not just `span`, on the calendars switched on in the pane.
    func toolEvents(in interval: DateInterval) -> [CalendarToolEvent]? {
        refreshAccess()
        guard access == .granted else { return nil }
        let store = currentStore()
        let selected = store.calendars(for: .event)
            .filter { !hiddenCalendarIDs.contains($0.calendarIdentifier) }
        guard !selected.isEmpty else { return [] }
        let predicate = store.predicateForEvents(
            withStart: interval.start, end: interval.end, calendars: selected)
        return store.events(matching: predicate).compactMap(Self.toolEvent(from:))
    }

    private static func toolEvent(from event: EKEvent) -> CalendarToolEvent? {
        guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
            let calendar = event.calendar
        else { return nil }
        let me = event.attendees?.first { $0.isCurrentUser }
        let link = MeetingLink.detect(
            fields: [event.url?.absoluteString, event.location, event.notes])
        return CalendarToolEvent(
            title: event.title ?? "(No Title)", start: start, end: end, isAllDay: event.isAllDay,
            isDeclined: me?.participantStatus == .declined, calendarName: calendar.title,
            location: event.location, notes: event.notes,
            url: link?.url.absoluteString ?? event.url?.absoluteString)
    }

    // MARK: - Per-calendar choices

    func isEnabled(_ calendar: MeetingCalendar) -> Bool {
        !hiddenCalendarIDs.contains(calendar.id)
    }

    func setEnabled(_ enabled: Bool, for calendar: MeetingCalendar) {
        if enabled {
            hiddenCalendarIDs.remove(calendar.id)
        } else {
            hiddenCalendarIDs.insert(calendar.id)
        }
        defaults.set(Array(hiddenCalendarIDs), forKey: hiddenKey)
        reload()
    }

    func setNewEventCalendar(id: String?) {
        newEventCalendarID = id
        defaults.set(id, forKey: newEventCalendarKey)
    }

    /// What "macOS Default" stands for, so the picker can name it.
    var systemDefaultCalendarName: String? {
        guard access == .granted else { return nil }
        return currentStore().defaultCalendarForNewEvents?.title
    }

    func openTarget(forCalendarID id: String) -> CalendarOpenTarget {
        openTargets[id] ?? .calendar
    }

    func setOpenTarget(_ target: CalendarOpenTarget, for calendar: MeetingCalendar) {
        openTargets[calendar.id] = target == .calendar ? nil : target
        defaults.set(openTargets.mapValues(\.rawValue), forKey: openTargetsKey)
    }
}
