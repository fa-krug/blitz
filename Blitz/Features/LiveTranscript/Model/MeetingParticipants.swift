import Foundation

/// Who else is in the meeting, by name: the calendar's invitation, or the call app's own list.
struct MeetingParticipants: Sendable, Equatable {
    enum Source: Sendable, Equatable {
        case calendar
        case roster
    }

    /// Everyone but the user, each name once, in the order given.
    let others: [String]
    let source: Source

    init(others: [String], source: Source) {
        var seen: Set<String> = []
        self.others = others.compactMap { name in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }
        self.source = source
    }

    /// The call app knows who joined; the invitation only who was asked.
    static func preferred(
        calendar: MeetingParticipants?, roster: MeetingParticipants?
    ) -> MeetingParticipants? {
        if let roster, !roster.others.isEmpty { return roster }
        return calendar.flatMap { $0.others.isEmpty ? nil : $0 }
    }

    /// The most voices worth telling apart, with a little room for someone uninvited.
    var voiceLimit: Int {
        min(SpeakerClusterer.voiceLimit, others.count + (source == .calendar ? 1 : 0))
    }
}

/// Names for the diarizer's voices: a remembered voice first, then whoever is left by elimination.
enum ParticipantNaming {
    /// The roster must show the same people this long before it names anyone.
    static let steadyRoster: Duration = .seconds(15)

    /// `voices` are the voices heard so far; `recognized` the ones a remembered voice matched.
    static func names(
        voices: [Int], recognized: [Int: String], participants: MeetingParticipants?
    ) -> [Int: String] {
        var named: [Int: String] = [:]
        var used: Set<String> = []
        for voice in voices.sorted() {
            guard let name = recognized[voice], used.insert(name.lowercased()).inserted else { continue }
            named[voice] = name
        }
        guard let participants else { return named }
        let unnamed = voices.filter { named[$0] == nil }
        let left = participants.others.filter { !used.contains($0.lowercased()) }
        // Only one person left and only one voice without a name: that voice is that person.
        if unnamed.count == 1, left.count == 1 { named[unnamed[0]] = left[0] }
        return named
    }
}

/// One accessibility element of a call app's window, flattened with its parent's index.
struct MeetingAXNode: Sendable, Equatable {
    let parent: Int?
    let role: String
    let title: String
    let description: String
    let identifier: String
    let url: String

    init(
        parent: Int?, role: String, title: String = "", description: String = "",
        identifier: String = "", url: String = ""
    ) {
        self.parent = parent
        self.role = role
        self.title = title
        self.description = description
        self.identifier = identifier
        self.url = url
    }

    var labels: [String] { [title, description].filter { !$0.isEmpty } }
}

/// A call app's participant list, in its accessibility tree only while its panel is open.
enum MeetingRoster {
    enum App: Sendable, Equatable {
        case zoom
        case teams
        /// Google Meet in a Chromium browser, the only kind that shows its page to accessibility.
        case meet
    }

    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev",
        "com.google.Chrome.canary", "org.chromium.Chromium", "com.brave.Browser",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "company.thebrowser.dia",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera"
    ]

    static func app(bundleID: String) -> App? {
        switch bundleID {
        case "us.zoom.xos": .zoom
        case "com.microsoft.teams2": .teams
        default: chromiumBrowsers.contains(bundleID) ? .meet : nil
        }
    }

    static let zoomWindow = "zm.meeting.window.main"

    /// A web area worth walking: a Meet call or a Teams page; any other page is left unread.
    static func readsWebArea(url: String, in app: App) -> Bool {
        guard let parsed = URL(string: url), parsed.scheme == "https", let host = parsed.host() else {
            return false
        }
        switch app {
        case .meet:
            return host == "meet.google.com"
                && parsed.path().range(
                    of: #"^/(meet/)?[a-z]{3}-[a-z]{4}-[a-z]{3}/?$"#, options: .regularExpression) != nil
        case .teams:
            return ["teams.live.com", "teams.microsoft.com", "teams.cloud.microsoft"].contains(host)
        case .zoom:
            return false
        }
    }

    /// Everyone listed but the user; nil when no participant list is showing.
    static func others(in nodes: [MeetingAXNode], app: App) -> [String]? {
        let children = Dictionary(grouping: nodes.indices.filter { nodes[$0].parent != nil }) {
            nodes[$0].parent!
        }
        func descendants(of root: Int) -> [Int] {
            var found: [Int] = []
            var queue = children[root] ?? []
            while let next = queue.popLast() {
                found.append(next)
                queue += children[next] ?? []
            }
            return found.sorted()
        }
        let lists = nodes.indices.filter { index in
            let node = nodes[index]
            return switch app {
            case .zoom: node.role == "AXOutline" && node.labels.contains("Participants list")
            case .meet: node.role == "AXList" && node.labels.contains("Participants")
            case .teams: node.role == "AXOutline" && node.labels.contains("Attendees")
            }
        }
        guard lists.count == 1 else { return nil }
        let list = lists[0]
        var names: [String] = []
        switch app {
        case .zoom:
            for row in descendants(of: list) where nodes[row].role == "AXRow" {
                let texts = descendants(of: row).filter { nodes[$0].role == "AXStaticText" }
                guard texts.count == 1, let label = Set(nodes[texts[0]].labels).first else { continue }
                // Zoom marks the user's own row "(me)", alone or after "Host, ".
                if label.range(of: #"\((?:Host, |Co-host, )?me\)$"#, options: .regularExpression) != nil {
                    continue
                }
                names.append(
                    label.replacingOccurrences(
                        of: #"\s*\((?:Host|Co-host|Guest)\)$"#, with: "", options: .regularExpression))
            }
        case .meet:
            for row in children[list] ?? [] where nodes[row].role == "AXGroup" {
                let labels = Set(nodes[row].labels)
                guard labels.count == 1, let name = labels.first else { continue }
                let isYou = descendants(of: row).contains { index in
                    nodes[index].role == "AXStaticText"
                        && nodes[index].labels.contains { $0 == "(You)" || $0 == name + " (You)" }
                }
                if !isYou { names.append(name) }
            }
        case .teams:
            // A Teams row reads "Name, role, status"; the name is the text that row opens with.
            for row in descendants(of: list) where nodes[row].role == "AXRow" {
                let texts = descendants(of: row).compactMap { index -> String? in
                    guard nodes[index].role == "AXStaticText" else { return nil }
                    return nodes[index].labels.first { name in
                        !name.isEmpty && nodes[row].labels.contains { $0.hasPrefix(name + ", ") }
                    }
                }
                guard Set(texts).count == 1, let name = texts.first else { continue }
                let isYou = nodes[row].labels.contains { $0.localizedCaseInsensitiveContains("(you)") }
                if !isYou { names.append(name) }
            }
        }
        return names.filter { !$0.isEmpty && $0.utf8.count <= 256 }
    }
}
