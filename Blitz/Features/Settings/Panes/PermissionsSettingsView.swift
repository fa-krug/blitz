import SwiftUI

/// The statuses, read together off the main actor: each read is a round trip to TCC.
private struct PermissionStatuses: Equatable, Sendable {
    let accessibilityTrusted: Bool
    let calendar: CalendarAccess
    let reminders: CalendarAccess
    let contacts: CalendarAccess
    let microphone: CalendarAccess

    nonisolated static func read() -> Self {
        Self(
            accessibilityTrusted: Permissions.isAccessibilityTrusted(),
            calendar: Permissions.calendarAccess(), reminders: Permissions.remindersAccess(),
            contacts: Permissions.contactsAccess(), microphone: Permissions.microphoneAccess())
    }
}

struct PermissionsSettingsView: View {
    @Environment(AppCore.self) private var core
    /// The last read, so the pane opens on known statuses and corrects them a moment later.
    private static var lastRead: PermissionStatuses?
    @State private var statuses = Self.lastRead

    private var accessibilityTrusted: Bool? { statuses?.accessibilityTrusted }
    private var calendarAccess: CalendarAccess? { statuses?.calendar }
    private var remindersAccess: CalendarAccess? { statuses?.reminders }
    private var contactsAccess: CalendarAccess? { statuses?.contacts }
    private var microphoneAccess: CalendarAccess? { statuses?.microphone }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack(spacing: Theme.Spacing.lg) {
                        HStack(spacing: Theme.Spacing.xs) {
                            Image(systemName: accessibilityStatus.symbol)
                                .accessibilityHidden(true)
                            Text(accessibilityStatus.title)
                        }
                        .foregroundStyle(accessibilityStatus.tint)
                        Button(accessibilityTrusted == false ? "Grant Access…" : "Open…") {
                            Permissions.openAccessibilitySettings()
                        }
                        .help("Opens Privacy & Security › Accessibility.")
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.lg) {
                        PermissionSettingsIcon(
                            path:
                                "/System/Library/ExtensionKit/Extensions/AccessibilitySettingsExtension.appex"
                        )
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            SettingsRowTitle(.permissionsAccessibility, "Accessibility")
                            Text("Pastes into the app you were using.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(.permissionsAccessibility)
            }

            Section {
                LabeledContent {
                    HStack(spacing: Theme.Spacing.lg) {
                        HStack(spacing: Theme.Spacing.xs) {
                            Image(systemName: calendarStatus.symbol)
                                .accessibilityHidden(true)
                            Text(calendarStatus.title)
                        }
                        .foregroundStyle(calendarStatus.tint)
                        Button(calendarNeedsPrompt ? "Grant Access…" : "Open…") {
                            // TCC lists no app it never asked about, so asking is the way in.
                            if calendarNeedsPrompt {
                                core.calendarCoordinator.setCalendarEnabled(true)
                            } else {
                                Permissions.openCalendarSettings()
                            }
                        }
                        .help(
                            calendarNeedsPrompt
                                ? "Turns the calendar on, then asks macOS for access."
                                : "Opens Privacy & Security › Calendars.")
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.lg) {
                        PermissionSettingsIcon(
                            path: "/System/Applications/Calendar.app")
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            SettingsRowTitle(.permissionsCalendars, "Calendars")
                            Text("Finds the join link for your next meeting.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(.permissionsCalendars)
            }

            Section {
                LabeledContent {
                    HStack(spacing: Theme.Spacing.lg) {
                        HStack(spacing: Theme.Spacing.xs) {
                            Image(systemName: Self.status(of: remindersAccess).symbol)
                                .accessibilityHidden(true)
                            Text(Self.status(of: remindersAccess).title)
                        }
                        .foregroundStyle(Self.status(of: remindersAccess).tint)
                        Button(remindersNeedsPrompt ? "Grant Access…" : "Open…") {
                            if remindersNeedsPrompt {
                                core.remindersCoordinator.setRemindersEnabled(true)
                            } else {
                                Permissions.openRemindersSettings()
                            }
                        }
                        .help(
                            remindersNeedsPrompt
                                ? "Turns Reminders on, then asks macOS for access."
                                : "Opens Privacy & Security › Reminders.")
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.lg) {
                        PermissionSettingsIcon(path: "/System/Applications/Reminders.app")
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            SettingsRowTitle(.permissionsReminders, "Reminders")
                            Text("Lists, edits and creates your reminders.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(.permissionsReminders)
            }

            Section {
                LabeledContent {
                    HStack(spacing: Theme.Spacing.lg) {
                        HStack(spacing: Theme.Spacing.xs) {
                            Image(systemName: Self.status(of: contactsAccess).symbol)
                                .accessibilityHidden(true)
                            Text(Self.status(of: contactsAccess).title)
                        }
                        .foregroundStyle(Self.status(of: contactsAccess).tint)
                        Button(contactsNeedsPrompt ? "Grant Access…" : "Open…") {
                            if contactsNeedsPrompt {
                                core.contactsCoordinator.setContactsEnabled(true)
                            } else {
                                Permissions.openContactsSettings()
                            }
                        }
                        .help(
                            contactsNeedsPrompt
                                ? "Turns Contacts on, then asks macOS for access."
                                : "Opens Privacy & Security › Contacts.")
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.lg) {
                        PermissionSettingsIcon(path: "/System/Applications/Contacts.app")
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            SettingsRowTitle(.permissionsContacts, "Contacts")
                            Text("Lists, edits, calls and emails your contacts.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(.permissionsContacts)
            }

            Section {
                LabeledContent {
                    HStack(spacing: Theme.Spacing.lg) {
                        HStack(spacing: Theme.Spacing.xs) {
                            Image(systemName: Self.status(of: microphoneAccess).symbol)
                                .accessibilityHidden(true)
                            Text(Self.status(of: microphoneAccess).title)
                        }
                        .foregroundStyle(Self.status(of: microphoneAccess).tint)
                        Button(microphoneNeedsPrompt ? "Grant Access…" : "Open…") {
                            if microphoneNeedsPrompt {
                                core.dictationCoordinator.setEnabled(true)
                            } else {
                                Permissions.openMicrophoneSettings()
                            }
                        }
                        .help(
                            microphoneNeedsPrompt
                                ? "Turns Dictation on, then asks macOS for access."
                                : "Opens Privacy & Security › Microphone.")
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.lg) {
                        PermissionSettingsIcon(
                            path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex")
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            SettingsRowTitle(.permissionsMicrophone, "Microphone")
                            Text("Records your voice while you dictate.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(.permissionsMicrophone)
            }

            Section {
                LabeledContent {
                    Button("Open…") { Permissions.openSystemAudioSettings() }
                        .help("Opens Privacy & Security › Screen & System Audio Recording.")
                } label: {
                    HStack(spacing: Theme.Spacing.lg) {
                        PermissionSettingsIcon(
                            path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex")
                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            SettingsRowTitle(.permissionsSystemAudio, "System Audio Recording")
                            Text("Hears the other side of a call while a live transcript runs.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(.permissionsSystemAudio)
            }
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.permissions)
        // Polled: nothing announces a grant made in System Settings while this pane is open.
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var calendarNeedsPrompt: Bool { calendarAccess == .notDetermined }
    private var remindersNeedsPrompt: Bool { remindersAccess == .notDetermined }
    private var contactsNeedsPrompt: Bool { contactsAccess == .notDetermined }
    private var microphoneNeedsPrompt: Bool { microphoneAccess == .notDetermined }

    private var accessibilityStatus: (title: String, symbol: String, tint: Color) {
        switch accessibilityTrusted {
        case true?: ("Granted", "checkmark.circle.fill", .green)
        case false?: ("Not granted", "exclamationmark.triangle.fill", .orange)
        case nil: Self.unread
        }
    }

    /// Only before the pane's first read in this launch.
    private static let unread = (
        title: "Checking…", symbol: "circle.dotted", tint: Color.secondary)

    private var calendarStatus: (title: String, symbol: String, tint: Color) {
        Self.status(of: calendarAccess)
    }

    private static func status(of access: CalendarAccess?) -> (
        title: String, symbol: String, tint: Color
    ) {
        switch access {
        case .granted?: return ("Granted", "checkmark.circle.fill", .green)
        case .notDetermined?: return ("Not asked yet", "questionmark.circle.fill", .secondary)
        case .denied?: return ("Not granted", "exclamationmark.triangle.fill", .orange)
        case nil: return unread
        }
    }

    private func refresh() async {
        let read = await Task.detached { PermissionStatuses.read() }.value
        Self.lastRead = read
        if read != statuses { statuses = read }
    }
}

private struct PermissionSettingsIcon: View {
    let path: String

    var body: some View {
        Image(nsImage: IconCache.icon(forFile: path))
            .resizable()
            .renderingMode(.original)
            .interpolation(.high)
            .id(IconCache.style.generation)
            .frame(
                width: SettingsListMetrics.iconSize,
                height: SettingsListMetrics.iconSize
            )
            .accessibilityHidden(true)
    }
}
