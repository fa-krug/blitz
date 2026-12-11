// Meeting links, the join and menu-bar windows, auto-join, drafts, day groups, span and chat tools.
import Foundation

@main
@MainActor
struct CalendarTests {
    static var failures = 0
    static var passes = 0

    /// Injected everywhere a date is built, so no assertion depends on the machine's zone.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func main() {
        providerDetection()
        rejectsNonMeetingPages()
        fieldPrecedence()
        linkScanning()
        appURLRewrites()
        accountPrefill()
        agendaFiltering()
        cardWindow()
        chordFallsBackWiderThanTheCard()
        countdownStrings()
        rowPills()
        dayBuckets()
        dayGroups()
        readSpan()
        menuBarWindow()
        menuBarDismissal()
        menuBarFiltering()
        menuBarToday()
        menuBarTitles()
        autoJoinFiresOnce()
        autoJoinRespectsArming()
        autoJoinSkipsBareLinks()
        eventDrafts()
        meetingDetails()
        chatToolOffer()
        chatToolListing()
        chatToolCreation()
        chatToolCalendarChoice()
        chatToolAnswers()
        openTargets()

        print("\(passes)/\(passes + failures) passed")
        if failures > 0 { exit(1) }
    }

    // MARK: - Provider detection

    static func providerDetection() {
        expect(provider("https://us02web.zoom.us/j/8901234567") == .zoom, "a Zoom /j/ link is Zoom")
        expect(provider("https://zoom.us/w/123?pwd=xy") == .zoom, "a Zoom webinar link is Zoom")
        expect(provider("https://acme.zoomgov.com/j/55") == .zoom, "zoomgov is Zoom")
        expect(
            provider("https://meet.google.com/abc-defg-hij") == .googleMeet,
            "a Meet code is Google Meet")
        expect(
            provider("https://teams.microsoft.com/l/meetup-join/19%3ameeting_Zm8") == .teams,
            "a Teams meetup-join link is Teams")
        expect(provider("https://teams.live.com/meet/9312") == .teams, "a Teams personal link is Teams")
        expect(provider("https://acme.webex.com/acme/j.php?MTID=m1") == .webex, "a Webex site is Webex")
        expect(provider("https://meet.jit.si/DailyStandup") == .jitsi, "meet.jit.si is Jitsi")
        expect(provider("https://8x8.vc/room") == .jitsi, "8x8.vc is Jitsi")
        expect(provider("https://whereby.com/acme") == .whereby, "whereby.com is Whereby")
        expect(provider("https://chime.aws/1234567890") == .chime, "chime.aws is Amazon Chime")
        expect(
            provider("https://global.gotomeeting.com/join/123456789") == .gotoMeeting,
            "gotomeeting.com is GoTo Meeting")
        expect(provider("https://app.goto.com/meeting/xy") == .gotoMeeting, "app.goto.com is GoTo")
        expect(provider("https://bluejeans.com/123456") == .blueJeans, "bluejeans.com is BlueJeans")
        expect(provider("https://join.skype.com/abcdef") == .skype, "join.skype.com is Skype")
        expect(
            provider("https://telemost.yandex.ru/j/12345678901234") == .telemost,
            "telemost.yandex.ru is Telemost")
        expect(
            provider("https://telemost.360.yandex.ru/j/12345678901234") == .telemost,
            "a Yandex 360 Telemost link is Telemost")
        expect(
            provider("https://example.com/rooms/standup") == .generic,
            "an unknown host is still a joinable link")
        expect(MeetingLink.detect(in: "no links here at all") == nil, "plain prose has no link")
        expect(
            MeetingLink.detect(in: "mailto:someone@example.com") == nil,
            "a mailto address is not a join link")
    }

    static func rejectsNonMeetingPages() {
        expect(
            MeetingLink.detect(in: "https://zoom.us/download") == nil,
            "a Zoom download page is not a meeting, and does not fall back to a bare link")
        expect(
            MeetingLink.detect(in: "https://meet.google.com/tel/123") == nil,
            "a Meet dial-in helper is not a meeting")
        expect(
            MeetingLink.detect(in: "https://teams.microsoft.com/downloads") == nil,
            "a Teams download page is not a meeting")
        expect(
            MeetingLink.detect(in: "https://telemost.yandex.com/support") == nil,
            "a Telemost page without a /j/ code is not a meeting")
        expect(
            MeetingLink.detect(in: "Join: https://zoom.us/download or https://zoom.us/j/42")?.provider
                == .zoom,
            "a rejected page does not stop the real link being found")
    }

    // MARK: - Where the link comes from

    static func fieldPrecedence() {
        let link = MeetingLink.detect(fields: [
            "https://example.com/first", "https://meet.google.com/abc-defg-hij"
        ])
        expect(link?.provider == .googleMeet, "a named provider beats a bare link found earlier")
        let bare = MeetingLink.detect(fields: [nil, "https://example.com/room", "https://other.test/x"])
        expect(
            bare?.url.absoluteString == "https://example.com/room",
            "with no named provider the earliest bare link wins")
        expect(MeetingLink.detect(fields: [nil, nil]) == nil, "empty fields yield no link")
        expect(
            MeetingLink.detect(fields: [
                "https://calendar.yandex.ru/event?event_id=1", nil,
                "Join https://telemost.yandex.ru/j/12345678901234"
            ])?.provider == .telemost,
            "a Telemost link in the notes beats the calendar's own event page")
    }

    static func linkScanning() {
        expect(
            MeetingLink.detect(in: "Dial in (https://whereby.com/acme).")?.url.absoluteString
                == "https://whereby.com/acme",
            "trailing punctuation is not part of the URL")
        expect(
            MeetingLink.detect(in: "<a href=\"https://whereby.com/acme\">join</a>")?.url
                .absoluteString == "https://whereby.com/acme",
            "a quoted href yields the URL alone")
        expect(
            MeetingLink.detect(in: "line one\nhttps://whereby.com/acme\nline three")?.url
                .absoluteString == "https://whereby.com/acme",
            "a newline ends the URL")
        expect(
            MeetingLink.detect(in: "line one\r\nhttps://whereby.com/acme\r\nline three")?.url
                .absoluteString == "https://whereby.com/acme",
            "a CRLF line break ends the URL")
        expect(
            MeetingLink.detect(in: "HTTPS://WHEREBY.COM/Acme")?.provider == .whereby,
            "the scheme and host match case-insensitively")
    }

    static func appURLRewrites() {
        expect(
            link("https://us02web.zoom.us/j/8901234567")?.appURL?.absoluteString
                == "zoommtg://zoom.us/join?confno=8901234567",
            "a Zoom link rewrites to the desktop app")
        expect(
            link("https://us02web.zoom.us/j/89?pwd=SeCrEt")?.appURL?.absoluteString
                == "zoommtg://zoom.us/join?confno=89&pwd=SeCrEt",
            "the Zoom passcode travels with the rewrite")
        expect(
            link("https://teams.microsoft.com/l/meetup-join/19%3ameeting_Zm8?x=1")?.appURL?
                .absoluteString == "msteams:/l/meetup-join/19%3ameeting_Zm8?x=1",
            "a Teams link rewrites to msteams:, path and query intact")
        expect(
            link("https://meet.google.com/abc-defg-hij")?.appURL == nil,
            "a provider with no unambiguous scheme opens the web instead")
        expect(link("https://example.com/room")?.appURL == nil, "a bare link opens the web")
    }

    static func accountPrefill() {
        expect(
            hosted("https://meet.google.com/abc-defg-hij", "user@domain.com")?.webURL.absoluteString
                == "https://meet.google.com/abc-defg-hij?authuser=user@domain.com",
            "a Meet link opens as the account whose calendar carried it")
        expect(
            hosted("https://meet.google.com/abc?hs=1", "user@domain.com")?.webURL.absoluteString
                == "https://meet.google.com/abc?hs=1&authuser=user@domain.com",
            "the account joins a query the invite already had")
        expect(
            hosted("https://meet.google.com/abc?authuser=1", "user@domain.com")?.webURL
                .absoluteString == "https://meet.google.com/abc?authuser=1",
            "a link naming its own account is left alone")
        expect(
            hosted("https://meet.google.com/abc", "a+b@domain.com")?.webURL.absoluteString
                == "https://meet.google.com/abc?authuser=a%2Bb@domain.com",
            "a plus in the address is encoded, so it cannot be read as a space")
        expect(
            hosted("https://us02web.zoom.us/j/89", "user@domain.com")?.webURL.absoluteString
                == "https://us02web.zoom.us/j/89",
            "no other provider takes an account in the URL")
        expect(
            hosted("https://meet.google.com/abc-defg-hij", nil)?.webURL.absoluteString
                == "https://meet.google.com/abc-defg-hij",
            "a calendar with no address of its own leaves the link as written")
        expect(
            hosted("https://meet.google.com/abc-defg-hij", "user@domain.com")?.url.absoluteString
                == "https://meet.google.com/abc-defg-hij",
            "the link as written is what Copy Meeting Link keeps")
        expect(
            hosted("https://meet.google.com/abc", participant("mailto:user@domain.com"))?.webURL
                .absoluteString == "https://meet.google.com/abc?authuser=user@domain.com",
            "the current user's mailto address reaches the Meet link as its account")
        expect(
            hosted(
                "https://meet.google.com/abc",
                participant("mailto:user@domain.com", isCurrentUser: false))?.webURL
                .absoluteString == "https://meet.google.com/abc",
            "another participant's address is never used as ours")
        expect(
            participant("mailto:user%40domain.com") == "user@domain.com",
            "a percent-encoded address is decoded once, here")
        expect(
            participant("mailto:a+b@domain.com") == "a+b@domain.com",
            "a plus survives the decode, so accountURL can encode it again")
        expect(
            participant("urn:uuid:1F2A") == nil,
            "a non-mailto participant URL yields no address")
        expect(
            participant("mailto:unknownorganizer@calendar.google.com") != nil,
            "a placeholder organizer address is still an address, left for isCurrentUser to refuse")
    }

    // MARK: - The join window

    static func agendaFiltering() {
        let events = [
            event(id: "late", start: 60), event(id: "early", start: 0),
            event(id: "allday", start: 30, isAllDay: true),
            event(id: "declined", start: 30, isDeclined: true)
        ]
        let agenda = UpcomingWindow.agenda(from: events, now: at(0))
        expect(agenda.map(\.id) == ["early", "late"], "the agenda is timed, accepted and in start order")

        let over = event(id: "over", start: 0, minutes: 30)
        expect(
            UpcomingWindow.agenda(from: [over], now: at(30)).isEmpty,
            "a meeting is off the agenda the moment it ends, the way it leaves the menu bar")
        expect(
            UpcomingWindow.agenda(from: [over], now: at(29)).map(\.id) == ["over"],
            "one still running stays, however long ago it started")
    }

    static func cardWindow() {
        let window = UpcomingWindow(leadMinutes: 5)
        let meeting = event(id: "standup", start: 60, minutes: 30)
        let start = at(60)
        expect(
            window.carded(from: [meeting], now: start.addingTimeInterval(-300))?.id == "standup",
            "the card appears exactly five minutes out")
        expect(
            window.carded(from: [meeting], now: start.addingTimeInterval(-301)) == nil,
            "one second earlier it is not there yet")
        expect(
            window.carded(from: [meeting], now: start.addingTimeInterval(299))?.id == "standup",
            "it survives almost five minutes past the start, because everyone joins late")
        expect(
            window.carded(from: [meeting], now: start.addingTimeInterval(300)) == nil,
            "the grace period ends five minutes past the start")

        let brief = event(id: "brief", start: 60, minutes: 3)
        expect(
            window.carded(from: [brief], now: at(60).addingTimeInterval(179))?.id == "brief",
            "a three-minute meeting is carded until it ends")
        expect(
            window.carded(from: [brief], now: at(60).addingTimeInterval(180)) == nil,
            "the grace period never outlives the meeting")

        let linkless = event(id: "linkless", start: 60, link: nil)
        expect(
            window.carded(from: [linkless], now: start) == nil,
            "a meeting with no link is never carded")
        expect(
            UpcomingWindow.agenda(from: [linkless], now: start).map(\.id) == ["linkless"],
            "but it stays on the agenda, so it is still listed and searchable")
    }

    static func chordFallsBackWiderThanTheCard() {
        let window = UpcomingWindow(leadMinutes: 5)
        let running = event(id: "running", start: 0, minutes: 60)
        let next = event(id: "next", start: 120)
        let now = at(0).addingTimeInterval(1800)

        expect(window.carded(from: [running], now: now) == nil, "half an hour in, the card is gone")
        expect(
            window.joinable(from: [running], now: now)?.id == "running",
            "the chord still joins the call that is running")
        expect(
            window.joinable(from: [next], now: now)?.id == "next",
            "with nothing running it offers the next one")
        expect(
            window.joinable(from: [running, next], now: at(120).addingTimeInterval(-120))?.id
                == "next",
            "inside the card window the chord joins what is on screen")
        expect(
            window.joinable(from: [], now: now) == nil, "an empty day offers nothing to join")
        expect(
            window.joinable(from: [event(id: "past", start: -120)], now: now) == nil,
            "a meeting that is over is not offered")
    }

    static func rowPills() {
        var calendar = Self.calendar
        calendar.locale = Locale(identifier: "en_US")
        let start = date(year: 2026, month: 9, day: 23, hour: 17)
        let meeting = event(id: "review", starting: start, minutes: 30)
        func pill(_ offset: TimeInterval) -> UpcomingWindow.RowPill? {
            UpcomingWindow.rowPill(
                for: meeting, now: start.addingTimeInterval(offset), calendar: calendar)
        }
        expect(
            pill(-60 * 60) == .init(text: "in 60 min", isImminent: true),
            "exactly an hour out is imminent")
        expect(
            pill(-3 * 60 * 60) == .init(text: "in 3 hr", isImminent: false),
            "later today counts down in hours")
        expect(
            pill(-18 * 60 * 60) == .init(text: "Wed, Sep 23", isImminent: false),
            "a meeting tomorrow names its date")
        expect(
            pill(-40 * 60)?.text == "in 40 min", "inside the hour a countdown beats the date")
        expect(pill(0)?.text == "Now", "the start reads as Now")
        expect(pill(29 * 60) == .init(text: "Now", isImminent: true), "a meeting under way stays Now")
        expect(pill(30 * 60) == nil, "a finished meeting earns no pill")

        let lateNight = date(year: 2026, month: 9, day: 23, hour: 23, minute: 30)
        let pastMidnight = event(id: "late", starting: lateNight.addingTimeInterval(40 * 60))
        expect(
            UpcomingWindow.rowPill(for: pastMidnight, now: lateNight, calendar: calendar)?.text
                == "in 40 min",
            "a meeting just past midnight still counts down")
    }

    static func countdownStrings() {
        let start = at(60)
        expect(
            UpcomingWindow.countdown(to: start, now: start.addingTimeInterval(-240)) == "in 4 min",
            "four minutes out reads as in 4 min")
        expect(
            UpcomingWindow.countdown(to: start, now: start.addingTimeInterval(-60)) == "in 1 min",
            "one minute out reads as in 1 min")
        expect(
            UpcomingWindow.countdown(to: start, now: start.addingTimeInterval(-1)) == "in 1 min",
            "a partial minute rounds up rather than reading as now")
        expect(UpcomingWindow.countdown(to: start, now: start) == "Now", "the start reads as Now")
        expect(
            UpcomingWindow.countdown(to: start, now: start.addingTimeInterval(299)) == "Now",
            "the first five minutes after the start still read as Now")
        expect(
            UpcomingWindow.countdown(to: start, now: start.addingTimeInterval(301)) == "Now",
            "a started event stays Now outside the menu-bar-specific timer")
        expect(
            UpcomingWindow.countdown(to: start, now: start.addingTimeInterval(-619 * 60)) == "in 10 hr",
            "a long wait rounds to hours")

        let meeting = event(id: "standup", start: 60, minutes: 30)
        expect(
            UpcomingWindow.menuBarCountdown(for: meeting, now: start.addingTimeInterval(299)) == "Now",
            "the menu bar says Now during the first five minutes")
        expect(
            UpcomingWindow.menuBarCountdown(for: meeting, now: start.addingTimeInterval(301))
                == "24 min left",
            "the menu bar switches to time left after five minutes")
    }

    // MARK: - The menu bar

    static let automatic = MenuBarSummary(
        leadMinutes: 5, hideAfterMinutes: nil, linkedOnly: false, hideCurrentAtStart: true)

    static func menuBarWindow() {
        let meeting = event(id: "standup", start: 60, minutes: 30)
        let start = at(60)
        expect(
            automatic.event(from: [meeting], now: start.addingTimeInterval(-300))?.id == "standup",
            "the menu bar picks the event up exactly at the lead time")
        expect(
            automatic.event(from: [meeting], now: start.addingTimeInterval(-301)) == nil,
            "one second earlier it is not there yet")
        expect(
            automatic.event(from: [meeting], now: start.addingTimeInterval(-1))?.id == "standup",
            "it is still there a second before the start")
        expect(
            automatic.event(from: [meeting], now: start) == nil,
            "Automatically clears it exactly at the start")

        let showTimeLeft = MenuBarSummary(leadMinutes: 5, linkedOnly: false)
        expect(
            showTimeLeft.event(from: [meeting], now: start)?.id == "standup",
            "Keep visible leaves the current event available for its time left")

        let lingering = MenuBarSummary(leadMinutes: 5, hideAfterMinutes: 5, linkedOnly: false)
        expect(
            lingering.event(from: [meeting], now: start.addingTimeInterval(299))?.id == "standup",
            "a five-minute grace keeps it up counting past the start")
        expect(
            lingering.event(from: [meeting], now: start.addingTimeInterval(300)) == nil,
            "and clears it when the grace runs out")

        let brief = event(id: "brief", start: 60, minutes: 3)
        expect(
            lingering.event(from: [brief], now: start.addingTimeInterval(180)) == nil,
            "the grace never outlives the meeting")

        let next = event(id: "next", start: 62)
        expect(
            automatic.event(from: [meeting, next], now: start)?.id == "next",
            "when the current one hides, the next inside its lead time takes the space")
    }

    static func menuBarDismissal() {
        let meeting = event(id: "standup", start: 60, minutes: 30)
        let next = event(id: "next", start: 62)
        let now = at(60).addingTimeInterval(-60)
        expect(
            automatic.event(from: [meeting, next], now: now, dismissed: [])?.id == "standup",
            "nothing dismissed leaves the earliest event in the menu bar")
        expect(
            automatic.event(from: [meeting, next], now: now, dismissed: ["standup"])?.id == "next",
            "dismissing the displayed event hands the space to the next one inside its lead")
        expect(
            automatic.event(from: [meeting], now: now, dismissed: ["standup"]) == nil,
            "with nothing behind it the menu bar clears instead")
        expect(
            automatic.event(from: [meeting, next], now: now, dismissed: ["next"])?.id == "standup",
            "dismissing an event that is not displayed leaves the displayed one alone")
        expect(
            automatic.event(from: [meeting, next], now: now, dismissed: ["standup", "next"]) == nil,
            "dismissing both clears the menu bar")

        let later = at(62).addingTimeInterval(-60)
        expect(
            automatic.event(from: [meeting, next], now: later, dismissed: ["standup"])?.id == "next",
            "a dismissal is per occurrence, so the next event still arrives on its own lead")
    }

    static func menuBarFiltering() {
        let linkless = event(id: "linkless", start: 60, link: nil)
        let linked = event(id: "linked", start: 61)
        let now = at(60).addingTimeInterval(-120)
        expect(
            automatic.event(from: [linkless, linked], now: now)?.id == "linkless",
            "with the filter off an appointment can hold the menu bar")
        let linkedOnly = MenuBarSummary(leadMinutes: 5, hideAfterMinutes: nil, linkedOnly: true)
        expect(
            linkedOnly.event(from: [linkless, linked], now: now)?.id == "linked",
            "Only show events with meetings skips the one there is nothing to join")
        expect(
            linkedOnly.event(from: [linkless], now: now) == nil,
            "and shows nothing when no event has a link")
        expect(
            automatic.event(from: [event(id: "allday", start: 60, isAllDay: true)], now: now) == nil,
            "the menu bar reads the same agenda as everything else, so all-day events are out")
    }

    static func menuBarToday() {
        let summary = MenuBarSummary(
            leadMinutes: nil, hideAfterMinutes: nil, linkedOnly: false, calendar: calendar)
        let morning = date(year: 2026, month: 8, day: 23, hour: 10)
        let laterToday = event(id: "later", starting: date(year: 2026, month: 8, day: 23, hour: 15))
        expect(
            summary.event(from: [laterToday], now: morning)?.id == "later",
            "Today carries an event later on the same day")

        let justBeforeMidnight = date(year: 2026, month: 8, day: 23, hour: 23, minute: 30)
        let midnight = event(id: "midnight", starting: date(year: 2026, month: 8, day: 24, hour: 0))
        expect(
            summary.event(from: [midnight], now: justBeforeMidnight)?.id == "midnight",
            "Today keeps a meeting that starts exactly thirty minutes after midnight")
        expect(
            MenuBarSummary.hasUpcomingEvent(from: [midnight], now: justBeforeMidnight, calendar: calendar),
            "the empty label agrees with the midnight grace")

        let thirtyOneMinutesOut = date(year: 2026, month: 8, day: 23, hour: 23, minute: 29)
        expect(
            summary.event(from: [midnight], now: thirtyOneMinutesOut) == nil,
            "Today does not keep tomorrow's event more than thirty minutes away")
        expect(
            !MenuBarSummary.hasUpcomingEvent(
                from: [midnight], now: thirtyOneMinutesOut, calendar: calendar),
            "the empty label appears once today is over and tomorrow is not imminent")
    }

    static func menuBarTitles() {
        expect(MenuBarSummary.title("Standup") == "Standup", "a short title is untouched")
        let long = String(repeating: "a", count: MenuBarSummary.titleCap + 5)
        let capped = MenuBarSummary.title(long)
        expect(capped.count == MenuBarSummary.titleCap, "a long title is capped")
        expect(capped.hasSuffix("…"), "and says it was cut")
        expect(
            MenuBarSummary.title(String(repeating: "b", count: MenuBarSummary.titleCap))
                == String(repeating: "b", count: MenuBarSummary.titleCap),
            "a title exactly at the cap keeps every character")
    }

    // MARK: - Auto join

    static func autoJoinFiresOnce() {
        let window = UpcomingWindow(leadMinutes: 5)
        let policy = AutoJoinPolicy(armedAt: at(0), namedProvidersOnly: false)
        let meeting = event(id: "standup", start: 60, minutes: 30)
        let start = at(60)

        expect(
            policy.meeting(
                from: [meeting], now: start.addingTimeInterval(-60), window: window,
                joined: []) == nil,
            "auto join never fires early, however close the card is")
        expect(
            policy.meeting(from: [meeting], now: start, window: window, joined: [])?.id == "standup",
            "it fires at the start")
        expect(
            policy.meeting(from: [meeting], now: start, window: window, joined: ["standup"]) == nil,
            "and never twice for the same meeting")
        expect(
            policy.meeting(
                from: [meeting], now: start.addingTimeInterval(299), window: window,
                joined: [])?.id == "standup",
            "a Mac waking inside the window still joins")
        expect(
            policy.meeting(
                from: [meeting], now: start.addingTimeInterval(300), window: window,
                joined: []) == nil,
            "past the window it stays out of the way")
        expect(
            policy.meeting(
                from: [event(id: "linkless", start: 60, link: nil)], now: start,
                window: window, joined: []) == nil,
            "a meeting with no link is never auto joined")
    }

    static func autoJoinRespectsArming() {
        let window = UpcomingWindow(leadMinutes: 5)
        let running = event(id: "running", start: 60, minutes: 60)
        // Armed a minute into a meeting that was already under way.
        let policy = AutoJoinPolicy(armedAt: at(61), namedProvidersOnly: false)
        expect(
            policy.meeting(from: [running], now: at(61), window: window, joined: []) == nil,
            "arming the switch mid-call does not yank you into the call")
        let later = event(id: "later", start: 90)
        expect(
            policy.meeting(from: [running, later], now: at(90), window: window, joined: [])?.id
                == "later",
            "but the next meeting after arming is fair game")
    }

    static func autoJoinSkipsBareLinks() {
        let window = UpcomingWindow(leadMinutes: 5)
        let placeholder = event(id: "placeholder", start: 60)
        let call = event(id: "call", start: 60, link: link("https://zoom.us/j/8901234567"))
        let start = at(60)

        expect(
            AutoJoinPolicy(armedAt: at(0), namedProvidersOnly: false)
                .meeting(from: [placeholder], now: start, window: window, joined: [])?.id
                == "placeholder",
            "a bare link still auto joins by default")
        let namedOnly = AutoJoinPolicy(armedAt: at(0), namedProvidersOnly: true)
        expect(
            namedOnly.meeting(from: [placeholder], now: start, window: window, joined: []) == nil,
            "named providers only leaves a bare link to the card")
        expect(
            namedOnly.meeting(from: [placeholder, call], now: start, window: window, joined: [])?.id
                == "call",
            "and a call beside it still joins")
        let earlier = event(id: "earlier", start: 58)
        expect(
            namedOnly.meeting(from: [earlier, call], now: start, window: window, joined: [])?.id
                == "call",
            "a bare link the card would pick first does not shadow the call")
    }

    // MARK: - The event draft

    static func eventDrafts() {
        var draft = EventDraft()
        expect(!draft.isValid, "a blank draft cannot be written")
        draft.title = "   "
        expect(!draft.isValid, "nor one that is only whitespace")
        draft.title = "  Standup  "
        expect(draft.isValid, "a real title is enough")
        expect(draft.trimmedTitle == "Standup", "the title is trimmed on the way out")

        let now = at(0)
        expect(draft.start(from: now) == now, "an offset of zero starts now")
        expect(
            draft.end(from: now) == now.addingTimeInterval(1800), "the default runs thirty minutes")
        draft.startOffsetMinutes = 30
        draft.durationMinutes = 60
        expect(draft.start(from: now) == at(30), "an offset pushes the start out")
        expect(draft.end(from: now) == at(90), "and the duration runs from there")

        expect(EventDraft.label(startOffset: 0) == "Now", "a zero offset reads as Now")
        expect(EventDraft.label(startOffset: 15) == "15 min", "a smaller offset reads in minutes")
        expect(EventDraft.label(duration: 45) == "45 min", "so does a sub-hour duration")
        expect(EventDraft.label(duration: 60) == "1 hr", "an hour reads as an hour")
    }

    // MARK: - Meeting details

    static func meetingDetails() {
        let notes = MeetingDetails.plainText(fromNotes:)
        expect(notes("  Agenda\n\nBring numbers  ") == "Agenda\n\nBring numbers", "plain text is trimmed")
        expect(notes(" \n ") == nil, "blank notes are none at all")
        expect(
            notes("Join <https://teams.microsoft.com/l/meetup-join/1> now")
                == "Join <https://teams.microsoft.com/l/meetup-join/1> now",
            "an angle-bracketed link in plain text survives")
        expect(notes("a < b and c > d") == "a < b and c > d", "bare angle brackets are not markup")
        expect(
            notes("<b>Agenda</b><br>Q&amp;A<br/><br><br>Wrap&nbsp;up") == "Agenda\nQ&A\n\nWrap up",
            "HTML notes lose their tags, keep their breaks and decode entities")
        expect(
            notes("<ul><li>One</li><li>Two</li></ul>") == "• One\n• Two", "list items become bullets")
        expect(
            notes("<p>See <a href=\"https://example.com\">https://example.com</a></p>")
                == "See https://example.com",
            "a link keeps its text")
        expect(notes("&amp;lt;b&amp;gt; <br>") == "&lt;b&gt;", "entities decode exactly once")

        let organizer = MeetingDetails.Attendee(name: "Ana", response: .accepted, isOrganizer: true)
        let guest = MeetingDetails.Attendee(name: "Ben", response: .pending, isOrganizer: false)
        let other = MeetingDetails.Attendee(name: "Cy", response: .declined, isOrganizer: false)
        let details = MeetingDetails(
            meetingID: "m", location: "  \n", notes: nil, attendees: [guest, organizer, other])
        expect(details.attendees == [organizer, guest, other], "the organizer leads, the rest keep order")
        expect(details.location == nil, "a blank location is none at all")
    }

    // MARK: - Day buckets

    static func dayBuckets() {
        var calendar = Self.calendar
        calendar.locale = Locale(identifier: "en_US")
        let now = date(year: 2026, month: 8, day: 23, hour: 22)
        func day(_ hours: Double) -> MeetingDay {
            MeetingDay(for: now.addingTimeInterval(hours * 3600), now: now, calendar: calendar)
        }
        expect(day(1).offset == 0, "an hour before midnight is still today")
        expect(day(2).offset == 1, "an hour past midnight is tomorrow")
        expect(
            day(48).offset == 2 && day(48).start == date(year: 2026, month: 8, day: 25, hour: 0),
            "the day after tomorrow is its own day, keyed by its midnight")
        expect(day(-24) == day(1), "a meeting still running from yesterday is happening today")
        expect(
            day(1).title(calendar: calendar) == "Today, Aug 23"
                && day(2).title(calendar: calendar) == "Tomorrow, Aug 24"
                && day(48).title(calendar: calendar) == "Tuesday, Aug 25",
            "a day is named relative to today while it can be, then by weekday, always dated")
    }

    static func dayGroups() {
        let now = at(9 * 60)
        let agenda = [
            event(id: "standup", start: 10 * 60), event(id: "review", start: 14 * 60),
            event(id: "kickoff", start: 33 * 60), event(id: "offsite", start: 81 * 60)
        ]
        let groups = MeetingDayGroup.grouping(agenda, now: now, calendar: calendar)
        expect(
            groups.map(\.day.offset) == [0, 1, 3],
            "one group per day, in start order")
        expect(
            groups.map { $0.meetings.map(\.id) } == [["standup", "review"], ["kickoff"], ["offsite"]],
            "a day's meetings stay together and in order")
        expect(
            MeetingDayGroup.grouping([], now: now, calendar: calendar).isEmpty,
            "an empty agenda has no days")
    }

    // MARK: - The read span

    static func readSpan() {
        let now = date(year: 2026, month: 8, day: 23, hour: 22)
        let midnight = date(year: 2026, month: 8, day: 23, hour: 0)
        expect(
            MeetingSpan.today.interval(from: now, calendar: calendar)
                == DateInterval(start: midnight, end: date(year: 2026, month: 8, day: 24, hour: 0)),
            "today alone runs midnight to midnight, from an evening `now`")
        expect(
            MeetingSpan.todayAndTomorrow.interval(from: now, calendar: calendar)
                == DateInterval(start: midnight, end: date(year: 2026, month: 8, day: 25, hour: 0)),
            "tomorrow adds a second day to the same start")
        expect(
            MeetingSpan.nextSevenDays.interval(from: now, calendar: calendar)
                == DateInterval(start: midnight, end: date(year: 2026, month: 8, day: 30, hour: 0)),
            "the week runs seven days from the same start, today included")
        expect(
            MeetingSpan.today.possessivePhrase == "today's"
                && MeetingSpan.todayAndTomorrow.orPhrase == "today or tomorrow"
                && MeetingSpan.nextSevenDays.possessivePhrase == "the next 7 days'"
                && MeetingSpan.nextSevenDays.orPhrase == "in the next 7 days",
            "the wording follows the span")
    }

    // MARK: - Open targets

    static func openTargets() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let evening = pacific.date(
            from: DateComponents(year: 2026, month: 3, day: 5, hour: 22, minute: 30))!
        expect(
            calendar.component(.day, from: evening) == 6,
            "the evening start is already the next day in UTC")
        expect(
            CalendarOpenTarget.outlook.url(for: evening, calendar: pacific)?.absoluteString
                == "ms-outlook://events?view=day&date=2026-03-05",
            "Outlook opens the local day, zero-padded")
        expect(
            CalendarOpenTarget.outlookWeb.url(for: evening, calendar: pacific)?.absoluteString
                == "https://outlook.office.com/calendar/view/day/2026/3/5",
            "Outlook on the web opens the local day, unpadded")
        expect(
            CalendarOpenTarget.calendar.url(for: evening, calendar: pacific) == nil,
            "Calendar opens the event itself, not a day link")
        expect(
            CalendarOpenTarget.allCases.map(\.actionTitle)
                == ["Open in Calendar", "Open in Outlook", "Open in Outlook"],
            "both Outlook targets read as Outlook")
        expect(
            CalendarOpenTarget.allCases.allSatisfy { CalendarOpenTarget(rawValue: $0.rawValue) == $0 },
            "every target survives its stored raw value")
        expect(CalendarOpenTarget(rawValue: "teams") == nil, "an unknown stored value reads as none")
    }

    // MARK: - Chat tools

    static func october(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }

    static func toolRequest(_ name: String, _ arguments: String) -> CalendarToolCatalog.Request? {
        try? CalendarToolCatalog.request(name: name, arguments: arguments, calendar: calendar)
    }

    /// The sentence the model would read, or nil when the call was accepted.
    static func refusal(_ name: String, _ arguments: String) -> String? {
        do throws(AIToolArguments.Invalid) {
            _ = try CalendarToolCatalog.request(name: name, arguments: arguments, calendar: calendar)
            return nil
        } catch {
            return error.message
        }
    }

    static func chatToolOffer() {
        func offer(read: Bool, write: Bool) -> [AITool] {
            CalendarToolCatalog.tools(
                canRead: read, canWrite: write, targets: [], now: october(3, 14), calendar: calendar)
        }
        let readOnly = offer(read: true, write: false)
        expect(
            readOnly.map(\.name) == [CalendarToolCatalog.listEventsName],
            "read-only access offers no tool that writes")
        expect(
            offer(read: false, write: true).map(\.name) == [CalendarToolCatalog.createEventName],
            "a write the rules allow is offered without the read they deny")
        expect(offer(read: false, write: false).isEmpty, "nothing allowed offers nothing")
        let both = offer(read: true, write: true)
        expect(
            both.map(\.name) == [CalendarToolCatalog.listEventsName, CalendarToolCatalog.createEventName],
            "read and write adds Create Event")
        expect(
            both.allSatisfy { $0.description.contains(
                    "Saturday 2026-10-03 14:00, time zone \(calendar.timeZone.identifier)") },
            "every tool tells the model now, weekday and zone included")
        expect(both.allSatisfy { $0.origin == "Calendar" }, "the transcript row names the calendar")
        expect(
            both.allSatisfy { CalendarToolCatalog.handles($0.name) && !$0.name.contains("__") },
            "the names route home and never look like a server's")
        expect(!CalendarToolCatalog.handles("github__list"), "an MCP tool is not the calendar's")
    }

    static func chatToolListing() {
        let list = CalendarToolCatalog.listEventsName
        expect(
            toolRequest(list, #"{"start": "2026-10-04", "end": "2026-10-05"}"#)
                == .list(DateInterval(start: october(4), end: october(6)), query: nil),
            "a date-only end includes its whole day")
        expect(
            toolRequest(list, #"{"start": "2026-10-04T09:00", "end": "2026-10-04T12:30", "query": "  "}"#)
                == .list(DateInterval(start: october(4, 9), end: october(4, 12, 30)), query: nil),
            "an exact end ends there, and a blank query is none")
        expect(
            toolRequest(list, #"{"start": "2026-10-04", "query": "standup"}"#)
                == .list(DateInterval(start: october(4), end: october(5)), query: "standup"),
            "a missing end reads the start's day")
        expect(refusal(list, #"{"start": "2026-10-05", "end": "2026-10-04"}"#) != nil, "an end before the start is refused")
        expect(
            refusal(list, #"{"start": "2026-10-01", "end": "2027-03-01"}"#)?.contains("92 days") == true,
            "a window past the cap says how far it may reach")
        expect(
            refusal(list, #"{"start": "2026-02-30", "end": "2026-03-01"}"#)?.contains("start") == true,
            "a day that does not exist names the field")
        expect(refusal(list, #"{"end": "2026-10-04"}"#) != nil, "the start is required")
        expect(refusal(list, "[1, 2]") != nil, "arguments must be an object")
        expect(refusal("calendar_delete_everything", "{}") != nil, "an unknown tool is refused")
    }

    static func chatToolCreation() {
        let create = CalendarToolCatalog.createEventName
        guard case .create(let timed)? = toolRequest(create, #"{"title": " Dentist ", "start": "2026-10-04T09:00"}"#)
        else { return fail("a timed event with only a start is accepted") }
        expect(
            timed == .init(
                title: "Dentist", start: october(4, 9), end: october(4, 9, 30), isAllDay: false, location: nil,
                notes: nil, calendarName: nil),
            "it runs the default half hour, its title trimmed")
        guard case .create(let longer)? = toolRequest(
            create, #"{"title": "Review", "start": "2026-10-04T09:00", "durationMinutes": "45", "location": "Room 2"}"#)
        else { return fail("a duration given as a string is still read") }
        expect(longer.end == october(4, 9, 45) && longer.location == "Room 2", "and sets the end")
        guard
            case .create(let allDay)? = toolRequest(
                create, #"{"title": "Offsite", "start": "2026-10-05", "end": "2026-10-07"}"#)
        else { return fail("an all-day span is accepted") }
        expect(
            allDay.isAllDay && allDay.start == october(5) && allDay.end == october(7),
            "a date-only start is all day, ending on its last day")
        expect(
            refusal(create, #"{"title": "Offsite", "start": "2026-10-05", "end": "2026-10-07T10:00"}"#) != nil,
            "an all-day event takes no clock time for its end")
        expect(
            refusal(create, #"{"title": "Call", "start": "2026-10-05T10:00", "end": "2026-10-05T09:00"}"#) != nil,
            "a timed end before the start is refused")
        expect(
            refusal(create, #"{"title": "Call", "start": "2026-10-05T10:00", "durationMinutes": 0}"#) != nil,
            "a zero duration is refused")
        expect(
            refusal(create, #"{"title": "  ", "start": "2026-10-05T10:00"}"#)?.contains("title") == true,
            "a blank title is a missing one")

        var posix = calendar
        posix.locale = Locale(identifier: "en_US_POSIX")
        let summary = CalendarToolCatalog.summary(of: longer, calendarName: "Work", calendar: posix)
        expect(summary.hasPrefix("Sunday, Oct 4, "), "the confirmation leads with the day")
        expect(summary.contains("\u{00B7} Work\nRoom 2"), "then the calendar, and the place below")
    }

    static func chatToolCalendarChoice() {
        let targets = CalendarToolTarget.targets(
            [
                ("w", "Work", "Exchange"), ("f1", "Family", "iCloud"), ("f2", "family", "Google"),
                ("r", "Roster", "iCloud")
            ],
            defaultID: "r")
        expect(
            targets.map(\.name) == ["Roster", "family (Google)", "Family (iCloud)", "Work"],
            "the default leads, and a title two accounts share is named with its account")
        expect(targets.first?.isDefault == true && targets.dropFirst().allSatisfy { !$0.isDefault },
            "only the default says so")

        let create = CalendarToolCatalog.tools(
            canRead: false, canWrite: true, targets: targets, now: october(3, 14), calendar: calendar
        ).first
        expect(
            create?.description.contains("\u{201C}Roster\u{201D} (default), \u{201C}family (Google)\u{201D}")
                == true && create?.description.contains("ask which") == true,
            "the model sees every calendar it may pick, and is told to ask rather than guess")
        expect(
            create?.parameters.objectValue?["required"]?.arrayValue?.contains(.string("calendar")) == true,
            "with a choice to make, the calendar is required")
        let single = CalendarToolCatalog.tools(
            canRead: false, canWrite: true, targets: [targets[3]], now: october(3, 14), calendar: calendar
        ).first
        expect(
            single?.parameters.objectValue?["required"]?.arrayValue?.contains(.string("calendar")) == false
                && single?.description.contains("ask which") == false,
            "with one calendar there is nothing to choose")

        func pick(_ name: String?, in list: [CalendarToolTarget] = targets) -> String? {
            try? CalendarToolCatalog.target(named: name, in: list).id
        }
        expect(pick("work") == "w", "a name matches whatever its case")
        expect(pick("Family (iCloud)") == "f1", "a shared title is told apart by its account")
        expect(pick("Google") == "f2", "a part of one name is enough when it fits only that one")
        expect(pick("Family") == nil, "a part that fits two names picks neither")
        expect(pick("Holidays") == nil, "an unknown calendar is refused, never swapped for the default")
        expect(pick(nil) == nil, "with several calendars, naming none is refused")
        expect(pick(nil, in: [targets[3]]) == "w", "with one, it is the one")
        expect(pick("Work", in: []) == nil, "with none, there is nowhere to write")
        do throws(AIToolArguments.Invalid) {
            _ = try CalendarToolCatalog.target(named: nil, in: targets)
        } catch {
            expect(
                error.message.contains("\u{201C}Work\u{201D}") && error.message.contains("Ask the user"),
                "the refusal lists the calendars and says to ask")
        }

        guard case .create(let named)? = toolRequest(
            CalendarToolCatalog.createEventName,
            #"{"title": "Technician", "start": "2026-10-04T12:00", "calendar": " Family "}"#)
        else { return fail("a create call naming a calendar is accepted") }
        expect(named.calendarName == "Family", "the calendar is read, trimmed")
    }

    static func chatToolAnswers() {
        let events = [
            CalendarToolEvent(
                title: "Lunch", start: october(4, 12), end: october(4, 13), isAllDay: false, isDeclined: true,
                calendarName: "Home", location: "  ", notes: "<b>Bring</b> cake", url: nil),
            CalendarToolEvent(
                title: "Offsite", start: october(4), end: october(5).addingTimeInterval(-1), isAllDay: true,
                isDeclined: false, calendarName: "Work", location: "Berlin", notes: nil,
                url: "https://zoom.us/j/123")
        ]
        let window = DateInterval(start: october(4), end: october(5))
        let all = JSONValue(
            data: Data(CalendarToolCatalog.render(events, in: window, query: nil, calendar: calendar).utf8))
        let listed = all?.objectValue?["events"]?.arrayValue?.compactMap(\.objectValue) ?? []
        expect(listed.map { $0["title"]?.stringValue } == ["Offsite", "Lunch"], "events come in start order")
        expect(
            listed.first?["start"]?.stringValue == "2026-10-04"
                && listed.first?["end"]?.stringValue == "2026-10-04"
                && listed.first?["allDay"]?.boolValue == true,
            "an all-day event names its days, not its midnights")
        expect(
            listed.last?["start"]?.stringValue == "2026-10-04T12:00"
                && listed.last?["declined"]?.boolValue == true,
            "a timed one names its clock, and says when it was declined")
        expect(listed.last?["notes"]?.stringValue == "Bring cake", "notes reach the model as text")
        expect(listed.last?["location"] == nil, "a blank location is left out")
        expect(listed.first?["url"]?.stringValue == "https://zoom.us/j/123", "the link is kept whole")
        expect(all?.objectValue?["from"]?.stringValue == "2026-10-04T00:00", "the answer names its window")

        let work = CalendarToolCatalog.render(events, in: window, query: "berlin", calendar: calendar)
        expect(work.contains("Offsite") && !work.contains("Lunch"), "a query matches the location too")

        let many = (0..<(CalendarToolCatalog.maxEvents + 3)).map { index in
            CalendarToolEvent(
                title: "E\(index)", start: october(4, 9), end: october(4, 10), isAllDay: false,
                isDeclined: false, calendarName: "Work", location: nil, notes: nil, url: nil)
        }
        let capped = JSONValue(
            data: Data(CalendarToolCatalog.render(many, in: window, query: nil, calendar: calendar).utf8))
        expect(
            capped?.objectValue?["events"]?.arrayValue?.count == CalendarToolCatalog.maxEvents
                && capped?.objectValue?["omitted"]?.intValue == 3,
            "a crowded window is capped, and says how many it left out")
    }

    // MARK: - Helpers

    static let epoch = Date(timeIntervalSinceReferenceDate: 0)

    static func at(_ minutes: Int) -> Date {
        epoch.addingTimeInterval(TimeInterval(minutes * 60))
    }

    static func date(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func link(_ text: String) -> MeetingLink? { MeetingLink.detect(in: text) }

    static func hosted(_ text: String, _ account: String?) -> MeetingLink? {
        MeetingLink.detect(fields: [text], account: account)
    }

    static func participant(_ url: String, isCurrentUser: Bool = true) -> String? {
        MeetingLink.accountAddress(of: URL(string: url)!, isCurrentUser: isCurrentUser)
    }

    static func provider(_ text: String) -> MeetingLink.Provider? { link(text)?.provider }

    static func event(
        id: String, start minutes: Int, minutes duration: Int = 30, isAllDay: Bool = false,
        isDeclined: Bool = false, link: MeetingLink? = MeetingLink.detect(in: "https://example.com/x")
    ) -> MeetingEvent {
        MeetingEvent(
            id: id, title: id, start: at(minutes),
            end: at(minutes).addingTimeInterval(TimeInterval(duration * 60)),
            isAllDay: isAllDay, isDeclined: isDeclined, calendarID: "cal", calendarName: "Work",
            calendarColor: nil, calendarItemID: id, link: link)
    }

    static func event(
        id: String, starting start: Date, minutes duration: Int = 30,
        link: MeetingLink? = MeetingLink.detect(in: "https://example.com/x")
    ) -> MeetingEvent {
        MeetingEvent(
            id: id, title: id, start: start,
            end: start.addingTimeInterval(TimeInterval(duration * 60)),
            isAllDay: false, isDeclined: false, calendarID: "cal", calendarName: "Work",
            calendarColor: nil, calendarItemID: id, link: link)
    }

    static func expect(_ condition: Bool, _ label: String) {
        if condition {
            passes += 1
        } else {
            fail(label)
        }
    }

    static func fail(_ label: String) {
        print("FAIL: \(label)")
        failures += 1
    }
}
