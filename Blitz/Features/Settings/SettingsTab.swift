enum SettingsTab: CaseIterable, Identifiable {
    case general, appearance, hyperKey, applications, systemSettings, systemActions, commands,
        quicklinks, appleShortcuts, fallbacks, clipboard, snippets, dictation, liveTranscript,
        fileSearch, windowManagement,
        navigation, notes, calendar, reminders, contacts, emoji, ai, agent, agentRules, agentMemory,
        aiProviders, mcpServers, quickActions, extensions, permissions, backup, about
    /// The case, never an index: a selectable `List` flattens section and row IDs together.
    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .hyperKey: return "Hyper Key"
        case .applications: return "Applications"
        case .systemSettings: return "System Settings"
        case .systemActions: return "System Actions"
        case .commands: return "Commands"
        case .quicklinks: return "Quicklinks"
        case .appleShortcuts: return "Apple Shortcuts"
        case .fallbacks: return "Fallbacks"
        case .ai: return "AI"
        case .agent: return "Agent"
        case .agentRules: return "Rules"
        case .agentMemory: return "Memory"
        case .aiProviders: return "Providers"
        case .mcpServers: return "MCP Servers"
        case .quickActions: return "Quick Actions"
        case .fileSearch: return "File Search"
        case .notes: return "Notes"
        case .snippets: return "Snippets"
        case .dictation: return "Dictation"
        case .liveTranscript: return "Live Transcript"
        case .navigation: return "Navigation"
        case .windowManagement: return "Window Management"
        case .clipboard: return "Clipboard"
        case .emoji: return "Emoji & Symbols"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .extensions: return "Extensions"
        case .permissions: return "Permissions"
        case .backup: return "Backup"
        case .about: return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "switch.2"
        case .appearance: return "paintbrush"
        case .hyperKey: return "command"
        case .applications: return "square.grid.2x2"
        case .systemSettings: return "gearshape"
        case .systemActions: return "bolt"
        case .commands: return "terminal"
        case .quicklinks: return "link"
        case .appleShortcuts: return "square.2.layers.3d"
        case .fallbacks: return "arrow.turn.down.right"
        case .ai: return "sparkles"
        case .agent: return "hand.raised"
        case .agentRules: return "list.number"
        case .agentMemory: return "brain"
        case .aiProviders: return "cpu"
        case .mcpServers: return "wrench.and.screwdriver"
        case .quickActions: return "wand.and.sparkles"
        case .fileSearch: return "doc.text.magnifyingglass"
        case .notes: return "text.page"
        case .snippets: return "curlybraces"
        case .dictation: return "mic"
        case .liveTranscript: return "waveform.badge.mic"
        case .navigation: return "arrow.left.arrow.right"
        case .windowManagement: return "macwindow"
        case .clipboard: return "doc.on.clipboard"
        case .emoji: return "face.smiling"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .contacts: return "person.crop.circle"
        case .extensions: return "puzzlepiece.extension"
        case .permissions: return "lock.shield"
        case .backup: return "arrow.up.arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}

/// Declaration order is display order; not `.Section`, which would shadow SwiftUI's `Section`.
enum SettingsSection: CaseIterable, Identifiable {
    case general, launcher, features, ai, advanced
    /// See `SettingsTab.id`: distinct types keep the two namespaces from colliding.
    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "General"
        case .launcher: return "Launcher"
        case .features: return "Features"
        case .ai: return "AI"
        case .advanced: return "Advanced"
        }
    }

    var tabs: [SettingsTab] {
        switch self {
        case .general: return [.general, .appearance, .hyperKey, .permissions]
        case .launcher:
            return [
                .applications, .systemSettings, .systemActions, .commands, .quicklinks,
                .appleShortcuts, .fallbacks
            ]
        case .features:
            // Everyday tools first; extensions are an opt-in extra.
            return [
                .clipboard, .snippets, .dictation, .liveTranscript, .fileSearch,
                .windowManagement, .navigation, .notes,
                .calendar, .reminders, .contacts, .emoji, .extensions
            ]
        case .ai:
            return [
                .ai, .agent, .agentRules, .agentMemory, .aiProviders, .mcpServers, .quickActions
            ]
        case .advanced: return [.backup, .about]
        }
    }
}
