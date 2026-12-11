import Foundation

/// A calendar a chat may add an event to, under the one name the model sees and sends back.
struct CalendarToolTarget: Equatable, Sendable {
    let id: String
    let name: String
    let isDefault: Bool

    /// The default first, then by name; a title two accounts share is named with its account.
    static func targets(
        _ calendars: [(id: String, title: String, account: String)], defaultID: String?
    ) -> [CalendarToolTarget] {
        let shared = Dictionary(grouping: calendars) { $0.title.lowercased() }
            .filter { $0.value.count > 1 }.keys
        return calendars.map { calendar in
            CalendarToolTarget(
                id: calendar.id,
                name: shared.contains(calendar.title.lowercased())
                    ? "\(calendar.title) (\(calendar.account))" : calendar.title,
                isDefault: calendar.id == defaultID)
        }
        .sorted {
            $0.isDefault != $1.isDefault
                ? $0.isDefault
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
