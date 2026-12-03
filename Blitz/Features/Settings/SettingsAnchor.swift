/// One `Section` in a pane, named once so the search catalog and the pane cannot disagree.
struct SettingsAnchor: Hashable, Sendable {
    let tab: SettingsTab
    /// The `Section`'s own header text, which is also what a result's breadcrumb reads.
    let title: String
}

// Named `<pane><Section>` throughout, so the constant for a section is always guessable from it.
extension SettingsAnchor {
    static let generalGlobalShortcuts = Self(tab: .general, title: "Global Shortcuts")
    static let generalSearch = Self(tab: .general, title: "Search")
    static let generalCalculator = Self(tab: .general, title: "Calculator")
    static let generalGeneral = Self(tab: .general, title: "General")

    static let appearanceAppearance = Self(tab: .appearance, title: "Appearance")
    static let appearanceCompactShortcuts = Self(tab: .appearance, title: "Compact Shortcuts")

    static let hyperKeyHyperKey = Self(tab: .hyperKey, title: "Hyper Key")

    static let applicationsSearchScopes = Self(tab: .applications, title: "Search Scopes")
    static let applicationsApplications = Self(tab: .applications, title: "Applications")

    static let systemSettingsSystemSettings = Self(tab: .systemSettings, title: "System Settings")

    static let systemActionsSystemActions = Self(tab: .systemActions, title: "System Actions")

    static let commandsCommands = Self(tab: .commands, title: "Commands")
    static let commandsCustomCommands = Self(tab: .commands, title: "Custom Commands")

    static let quicklinksQuicklinks = Self(tab: .quicklinks, title: "Quicklinks")
    static let quicklinksCommands = Self(tab: .quicklinks, title: "Commands")
    static let quicklinksBehaviour = Self(tab: .quicklinks, title: "Behaviour")
    static let quicklinksImportExport = Self(tab: .quicklinks, title: "Import & Export")

    static let appleShortcutsAppleShortcuts = Self(tab: .appleShortcuts, title: "Apple Shortcuts")
    static let appleShortcutsShortcuts = Self(tab: .appleShortcuts, title: "Shortcuts")

    static let fallbacksFallbacks = Self(tab: .fallbacks, title: "Fallbacks")
    static let fallbacksWebSearch = Self(tab: .fallbacks, title: "Search the Web")

    static let aiAI = Self(tab: .ai, title: "AI")
    static let aiDefault = Self(tab: .ai, title: "Default")
    static let aiConversations = Self(tab: .ai, title: "Conversations")
    static let aiSystemPrompt = Self(tab: .ai, title: "System prompt")
    static let aiCommands = Self(tab: .ai, title: "Commands")

    static let agentAgent = Self(tab: .agent, title: "Agent")

    static let agentRulesShellRules = Self(tab: .agentRules, title: "Shell rules")
    static let agentRulesPathRules = Self(tab: .agentRules, title: "Path rules")

    static let agentMemoryMemory = Self(tab: .agentMemory, title: "Memory")

    static let aiProvidersOnThisMac = Self(tab: .aiProviders, title: "On This Mac")
    static let aiProvidersInstalled = Self(tab: .aiProviders, title: "Installed")
    static let aiProvidersAPIConnections = Self(tab: .aiProviders, title: "API Connections")

    static let mcpServersMCPServers = Self(tab: .mcpServers, title: "MCP Servers")

    static let quickActionsQuickActions = Self(tab: .quickActions, title: "Quick Actions")
    static let quickActionsActions = Self(tab: .quickActions, title: "Actions")
    static let quickActionsModel = Self(tab: .quickActions, title: "Model")
    static let quickActionsTranslate = Self(tab: .quickActions, title: "Translate")

    static let fileSearchFileSearch = Self(tab: .fileSearch, title: "File Search")
    static let fileSearchCommands = Self(tab: .fileSearch, title: "Commands")
    static let fileSearchSearchScopes = Self(tab: .fileSearch, title: "Search Scopes")
    static let fileSearchIgnorePatterns = Self(tab: .fileSearch, title: "Ignore Patterns")
    static let fileSearchScreenshots = Self(tab: .fileSearch, title: "Screenshots")

    static let notesNotes = Self(tab: .notes, title: "Notes")
    static let notesOptions = Self(tab: .notes, title: "Options")
    static let notesCommands = Self(tab: .notes, title: "Commands")

    static let snippetsSnippets = Self(tab: .snippets, title: "Snippets")
    static let snippetsCommands = Self(tab: .snippets, title: "Commands")
    static let snippetsLibrary = Self(tab: .snippets, title: "Library")

    static let dictationDictation = Self(tab: .dictation, title: "Dictation")
    static let dictationShortcut = Self(tab: .dictation, title: "Shortcut")
    static let dictationSpeechModel = Self(tab: .dictation, title: "Speech Model")
    static let dictationLanguage = Self(tab: .dictation, title: "Language")
    static let dictationOutput = Self(tab: .dictation, title: "Output")

    static let liveTranscriptLiveTranscript = Self(tab: .liveTranscript, title: "Live Transcript")
    static let liveTranscriptSpeechModel = Self(tab: .liveTranscript, title: "Speech Model")
    static let liveTranscriptSpeakers = Self(tab: .liveTranscript, title: "Speakers & Echo")
    static let liveTranscriptAICleanup = Self(tab: .liveTranscript, title: "AI Cleanup")
    static let liveTranscriptCommands = Self(tab: .liveTranscript, title: "Commands")

    static let navigationNavigation = Self(tab: .navigation, title: "Navigation")
    static let navigationCommands = Self(tab: .navigation, title: "Commands")
    static let navigationMenuSearch = Self(tab: .navigation, title: "Search Menu Bar Items")

    static let windowManagementWindowManagement = Self(
        tab: .windowManagement, title: "Window Management")
    static let windowManagementLayouts = Self(tab: .windowManagement, title: "Window Layouts")
    static let windowManagementRooms = Self(tab: .windowManagement, title: "Rooms")
    static let windowManagementLayoutCommands = Self(
        tab: .windowManagement, title: "Layout and Room Commands")
    static let windowManagementOptions = Self(tab: .windowManagement, title: "Options")
    static let windowManagementCustomSizes = Self(tab: .windowManagement, title: "Custom Sizes")

    static let clipboardClipboard = Self(tab: .clipboard, title: "Clipboard")
    static let clipboardCommands = Self(tab: .clipboard, title: "Commands")
    static let clipboardHistory = Self(tab: .clipboard, title: "History")
    static let clipboardDisabledApplications = Self(
        tab: .clipboard, title: "Disabled Applications")

    static let emojiCommands = Self(tab: .emoji, title: "Commands")
    static let emojiAppearance = Self(tab: .emoji, title: "Appearance")
    static let emojiSearch = Self(tab: .emoji, title: "Search")

    static let calendarCalendar = Self(tab: .calendar, title: "Calendar")
    static let calendarCommands = Self(tab: .calendar, title: "Commands")
    static let calendarJoining = Self(tab: .calendar, title: "Joining")
    static let calendarMenuBar = Self(tab: .calendar, title: "Menu Bar")
    static let calendarCalendars = Self(tab: .calendar, title: "Calendars")

    static let remindersReminders = Self(tab: .reminders, title: "Reminders")
    static let remindersCommands = Self(tab: .reminders, title: "Commands")
    static let remindersSmartReminder = Self(tab: .reminders, title: "Smart Reminder")
    static let remindersLists = Self(tab: .reminders, title: "Lists")

    static let contactsContacts = Self(tab: .contacts, title: "Contacts")
    static let contactsCommands = Self(tab: .contacts, title: "Commands")
    static let contactsLauncherSearch = Self(tab: .contacts, title: "Launcher Search")

    static let extensionsExtensions = Self(tab: .extensions, title: "Extensions")
    static let extensionsCommands = Self(tab: .extensions, title: "Commands")
    static let extensionsCompatibility = Self(tab: .extensions, title: "Compatibility")
    static let extensionsInstalled = Self(tab: .extensions, title: "Installed")
    static let extensionsInstall = Self(tab: .extensions, title: "Install")
    static let extensionsStorage = Self(tab: .extensions, title: "Storage")

    static let permissionsAccessibility = Self(tab: .permissions, title: "Accessibility")
    static let permissionsCalendars = Self(tab: .permissions, title: "Calendars")
    static let permissionsReminders = Self(tab: .permissions, title: "Reminders")
    static let permissionsContacts = Self(tab: .permissions, title: "Contacts")
    static let permissionsMicrophone = Self(tab: .permissions, title: "Microphone")
    static let permissionsSystemAudio = Self(tab: .permissions, title: "System Audio Recording")

    static let backupExport = Self(tab: .backup, title: "Export")
    static let backupImport = Self(tab: .backup, title: "Import")
    static let backupImportFromRaycast = Self(tab: .backup, title: "Import from Raycast")
    static let backupSettingsFile = Self(tab: .backup, title: "Settings File")

    static let aboutAbout = Self(tab: .about, title: "About")
    static let aboutLinks = Self(tab: .about, title: "Links")
}

extension SettingsAnchor {
    /// The section listing a pane's own commands, where Configure Command lands on one of them.
    static func commands(ownedBy tab: SettingsTab) -> Self? {
        switch tab {
        case .quicklinks: return .quicklinksCommands
        case .ai: return .aiCommands
        case .quickActions: return .quickActionsActions
        case .fileSearch: return .fileSearchCommands
        case .notes: return .notesCommands
        case .snippets: return .snippetsCommands
        case .navigation: return .navigationCommands
        case .windowManagement: return .windowManagementLayoutCommands
        case .clipboard: return .clipboardCommands
        case .emoji: return .emojiCommands
        case .calendar: return .calendarCommands
        case .reminders: return .remindersCommands
        case .contacts: return .contactsCommands
        case .liveTranscript: return .liveTranscriptCommands
        case .extensions: return .extensionsCommands
        case .general, .appearance, .hyperKey, .applications, .systemSettings, .systemActions,
            .commands, .appleShortcuts, .fallbacks, .dictation, .agent, .agentRules, .agentMemory,
            .aiProviders, .mcpServers, .permissions, .backup, .about:
            return nil
        }
    }

    /// The catalog groups window commands, so it names their sections too.
    static func windowCommands(in group: WindowCommand.Group) -> Self {
        Self(tab: .windowManagement, title: group.title)
    }
}

/// Where a search result lands: a whole section, or one row inside it.
enum SettingsTarget: Hashable, Sendable {
    case section(SettingsAnchor)
    /// The row's visible title, which is also the catalog entry's — they are the same string.
    case row(SettingsAnchor, String)

    var anchor: SettingsAnchor {
        switch self {
        case .section(let anchor), .row(let anchor, _): return anchor
        }
    }

    var tab: SettingsTab { anchor.tab }
}

/// One jump from a search result; the token makes picking the same result twice jump again.
struct SettingsScrollRequest: Equatable, Sendable {
    let target: SettingsTarget
    let token: Int
}
