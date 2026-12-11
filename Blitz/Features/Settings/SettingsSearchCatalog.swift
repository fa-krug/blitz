import Foundation

/// One searchable place in Settings: a pane, or a row inside one of its `Form` sections.
struct SettingsSearchEntry: Identifiable, Hashable, Sendable {
    let tab: SettingsTab
    /// Where picking this result lands; nil for the pane itself, which is its own result.
    let target: SettingsTarget?
    let title: String
    /// Words a user might type that the visible title doesn't contain.
    let keywords: [String]

    /// Taking the pane from the target is what makes a row filed under the wrong pane unwritable.
    private init(_ target: SettingsTarget, _ title: String, _ keywords: [String]) {
        self.tab = target.tab
        self.target = target
        self.title = title
        self.keywords = keywords
    }

    /// One setting, which its pane marks with a matching `SettingsRowTitle`.
    init(_ anchor: SettingsAnchor, _ title: String, keywords: [String] = []) {
        self.init(.row(anchor, title), title, keywords)
    }

    /// A whole group, for a result no single row answers — a list, or a section's master switch.
    init(group anchor: SettingsAnchor, _ title: String, keywords: [String] = []) {
        self.init(.section(anchor), title, keywords)
    }

    init(pane: SettingsTab, keywords: [String] = []) {
        self.tab = pane
        self.target = nil
        self.title = pane.title
        self.keywords = keywords
    }

    var anchor: SettingsAnchor? { target?.anchor }

    var id: String { "\(tab.title)/\(anchor?.title ?? "")/\(title)" }

    /// The result row's second line — "General", or "General › Search".
    var breadcrumb: String {
        guard let anchor, anchor.title != tab.title else { return tab.title }
        return "\(tab.title) › \(anchor.title)"
    }
}

/// What Settings search offers; hand-written, since a `Form` can't be asked what rows it holds.
enum SettingsSearchCatalog {
    struct Query: Sendable {
        let terms: [FuzzyMatch.Query]

        init(_ raw: String) {
            terms = raw.split(whereSeparator: \Character.isWhitespace).map {
                FuzzyMatch.Query(String($0))
            }
        }

        var isEmpty: Bool { terms.isEmpty }
    }

    static func results(for raw: String, limit: Int = 50) -> [SettingsSearchEntry] {
        let query = Query(raw)
        guard !query.isEmpty else { return [] }
        // Catalog order is the tie-break, so results don't reshuffle between equal-scoring rows.
        return
            entries
            .enumerated()
            .compactMap { item -> (entry: SettingsSearchEntry, score: Int, rank: Int)? in
                guard let score = score(query, item.element) else { return nil }
                return (item.element, score, item.offset)
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.rank < $1.rank }
            .prefix(limit)
            .map(\.entry)
    }

    /// Every term must land somewhere; a term matched in the title outranks one found off it.
    private static func score(_ query: Query, _ entry: SettingsSearchEntry) -> Int? {
        var titleScore = 0
        var titleMatches = 0
        for term in query.terms {
            if let match = FuzzyMatch.match(term, candidate: entry.title) {
                titleMatches += 1
                titleScore += match.score
                continue
            }
            guard
                entry.keywords.contains(where: { FuzzyMatch.match(term, candidate: $0) != nil })
                    || FuzzyMatch.match(term, candidate: entry.breadcrumb) != nil
            else { return nil }
        }

        let band: Int
        if titleMatches == query.terms.count {
            band = 2_000_000
        } else if titleMatches > 0 {
            band = 1_000_000
        } else {
            band = 0
        }
        // A pane outranks its own rows, so a bare "clipboard" lands on the pane rather than a row.
        return band + titleScore + (entry.anchor == nil ? 500_000 : 0)
    }

    // MARK: - The index
    // Pane order, then section order within a pane, so this reads as a table of contents.

    static let entries: [SettingsSearchEntry] =
        general + appearance + hyperKey + applications + systemSettings + systemActions + commands
        + quicklinks + appleShortcuts + fallbacks + clipboard + snippets + dictation + liveTranscript
        + fileSearch + windowManagement + navigation + notes + calendar + reminders + contacts + emoji + ai
        + agent + agentRules + agentMemory + aiProviders + mcpServers + quickActions + extensions
        + permissions + backup + about

    private static let general: [SettingsSearchEntry] = [
        .init(pane: .general, keywords: ["preferences", "settings"]),
        .init(
            .generalGlobalShortcuts, "App Launcher",
            keywords: ["hotkey", "shortcut", "summon", "palette"]),
        .init(
            .generalGeneral, "Launch at login",
            keywords: ["startup", "login item", "start", "boot"]),
        .init(
            .generalGeneral, "Show in menu bar",
            keywords: ["menubar", "status item", "icon", "hide"]),
        .init(
            .generalGeneral, "Automatically check for updates",
            keywords: ["software update", "updates", "automatic", "disable", "popup"]),
        .init(
            .generalGeneral, "Pop to Root Search",
            keywords: ["reset", "timeout", "back"]),
        .init(
            .generalGeneral, "Escape Key Behavior",
            keywords: ["escape", "esc", "back", "close", "navigate"]),
        .init(
            .generalGeneral, "Auto-switch input source",
            keywords: ["keyboard", "layout", "language", "abc"]),
        .init(
            .generalGeneral, "Welcome Tour",
            keywords: ["onboarding", "tutorial", "tips", "introduction", "getting started"]),
        .init(
            .generalCalculator, "Number format",
            keywords: ["decimal", "comma", "separator", "locale", "region", "thousands"]),
        .init(
            .generalSearch, "Show suggestions",
            keywords: ["frequent", "recent", "recommended", "empty", "root search"]),
        .init(
            .generalSearch, "Search sensitivity",
            keywords: ["fuzzy", "strict", "loose", "matching", "typo", "root search"]),
        .init(
            .generalSearch, "Learned ranking",
            keywords: ["reset", "history", "order", "privacy"]),
        .init(
            .generalSearch, "Remember search history",
            keywords: ["recent", "queries", "recall", "up arrow", "persist", "privacy"]),
        .init(
            .generalSearch, "Search history",
            keywords: ["clear", "recent", "queries", "recall", "privacy"])
    ]

    private static let appearance: [SettingsSearchEntry] = [
        .init(pane: .appearance),
        .init(
            .appearanceAppearance, "Theme",
            keywords: ["dark", "light", "mode", "appearance"]),
        .init(
            .appearanceAppearance, "Show animations",
            keywords: ["motion", "transitions", "reduce motion", "effects", "instant"]),
        .init(
            .appearanceAppearance, "Interface size",
            keywords: ["text size", "font size", "scale", "zoom", "bigger", "larger", "legible"]),
        .init(
            .appearanceAppearance, "Window mode",
            keywords: ["compact", "expanded", "slim", "search bar", "small"]),
        .init(
            group: .appearanceCompactShortcuts, "Compact Shortcuts",
            keywords: [
                "slots", "buttons", "reorder", "clipboard", "emoji", "notes", "schedule", "quick ai"
            ]),
        .init(
            .appearanceAppearance, "Follow the cursor across displays",
            keywords: ["monitor", "screen", "pointer", "multi display"]),
        .init(
            .appearanceAppearance, "Drag to reposition",
            keywords: ["move", "position", "window"])
    ]

    private static let hyperKey: [SettingsSearchEntry] = [
        .init(pane: .hyperKey),
        .init(
            .hyperKeyHyperKey, "Hyper Key",
            keywords: ["modifier", "remap", "caps lock", "capslock"]),
        .init(
            .hyperKeyHyperKey, "Quick Press",
            keywords: ["tap", "escape", "single press"]),
        .init(
            .hyperKeyHyperKey, "Include Shift (⇧)",
            keywords: ["modifier", "chord"])
    ]

    private static let applications: [SettingsSearchEntry] = [
        .init(pane: .applications, keywords: ["apps", "index", "launcher"]),
        .init(
            .applicationsApplications, "Enable Applications",
            keywords: ["hide apps", "visibility"]),
        .init(
            group: .applicationsSearchScopes, "Search Scopes",
            keywords: ["folders", "indexed", "locations", "add folder"]),
        .init(
            group: .applicationsApplications, "Aliases and shortcuts",
            keywords: ["alias", "hotkey", "per app", "hide"])
    ]

    private static let systemSettings: [SettingsSearchEntry] = [
        .init(
            pane: .systemSettings,
            keywords: ["panes", "preferences", "macos"]),
        .init(
            .systemSettingsSystemSettings, "Enable System Settings",
            keywords: ["hide panes", "visibility"])
    ]

    private static let systemActions: [SettingsSearchEntry] = [
        .init(
            pane: .systemActions,
            keywords: ["sleep", "lock", "restart", "shut down", "empty trash"]),
        .init(
            .systemActionsSystemActions, "Enable System Actions",
            keywords: ["hide", "visibility"])
    ]

    private static let commands: [SettingsSearchEntry] = [
        .init(
            pane: .commands,
            keywords: ["custom", "script", "shell", "terminal"]),
        .init(
            .commandsCommands, "Enable Commands",
            keywords: ["hide", "visibility"]),
        .init(
            .commandsCustomCommands, "Enable custom commands",
            keywords: ["script", "shell"]),
        .init(
            .commandsCustomCommands, "Add Custom Command",
            keywords: ["new", "script", "shell", "shortcut"]),
        .init(
            .commandsCustomCommands, "Import Raycast Scripts",
            keywords: ["raycast", "script", "folder", "directory", "migrate"])
    ]

    private static let quicklinks: [SettingsSearchEntry] = [
        .init(pane: .quicklinks, keywords: ["url", "bookmark", "link"]),
        .init(
            .quicklinksQuicklinks, "Enable quicklinks",
            keywords: ["url", "bookmark"]),
        .init(
            .quicklinksQuicklinks, "Add Quicklink",
            keywords: ["new", "url", "bookmark", "alias"]),
        .init(
            group: .quicklinksCommands, "Quicklink commands",
            keywords: ["shortcut", "launcher", "search", "import", "export"]),
        .init(
            .quicklinksBehaviour, "Open in a new window",
            keywords: ["browser", "tab"]),
        .init(
            .quicklinksBehaviour, "Focus an open tab",
            keywords: ["browser", "tab", "existing", "reuse", "automation", "safari", "chrome"]),
        .init(
            .quicklinksBehaviour, "When there's no selected text",
            keywords: ["selection", "fallback", "placeholder"]),
        .init(
            .quicklinksBehaviour, "Confirm before deleting",
            keywords: ["ask", "delete", "prompt"]),
        .init(
            .quicklinksImportExport, "Import quicklinks",
            keywords: ["json", "restore"]),
        .init(
            .quicklinksImportExport, "Export quicklinks",
            keywords: ["json", "backup"])
    ]

    private static let appleShortcuts: [SettingsSearchEntry] = [
        .init(pane: .appleShortcuts, keywords: ["shortcuts app", "automation", "workflow"]),
        .init(
            .appleShortcutsAppleShortcuts, "Enable Apple Shortcuts",
            keywords: ["shortcuts app", "automation", "workflow"]),
        .init(
            group: .appleShortcutsShortcuts, "Aliases and shortcuts",
            keywords: ["alias", "hotkey", "hide"])
    ]

    private static let fallbacks: [SettingsSearchEntry] = [
        .init(
            pane: .fallbacks,
            keywords: ["no results", "empty", "search web", "order"]),
        .init(
            .fallbacksWebSearch, "Search engine",
            keywords: ["google", "duckduckgo", "bing", "brave", "ecosia", "kagi", "startpage"])
    ]

    private static let ai: [SettingsSearchEntry] = [
        .init(pane: .ai, keywords: ["chat", "quick ai", "llm", "model"]),
        .init(.aiAI, "Enable AI", keywords: ["chat", "llm"]),
        .init(.aiDefault, "Default model", keywords: ["llm", "gpt", "claude", "grok"]),
        .init(.aiDefault, "Reasoning effort", keywords: ["thinking", "effort", "deepseek"]),
        .init(
            .aiConversations, "Opens to",
            keywords: ["new chat", "last", "summon", "resume", "window", "quick ai"]),
        .init(
            .aiConversations, "Start a new conversation after",
            keywords: ["idle", "timeout", "fresh"]),
        .init(
            .aiConversations, "Suggested replies",
            keywords: ["choices", "chips", "follow-up", "buttons"]),
        .init(
            .aiConversations, "Keep conversations",
            keywords: ["retention", "delete", "history", "privacy"]),
        .init(
            .aiSystemPrompt, "Send a system prompt",
            keywords: ["instructions", "persona"]),
        .init(
            group: .aiCommands, "AI commands",
            keywords: ["shortcut", "launcher", "chat"])
    ]

    private static let agent: [SettingsSearchEntry] = [
        .init(
            pane: .agent,
            keywords: [
                "ai", "tools", "permissions", "allow", "ask", "deny", "privacy", "mcp trust"
            ]),
        .init(
            group: .agentAgent, "Run Commands",
            keywords: ["shell", "terminal", "command line", "zsh", "bash", "tools", "execute"]),
        .init(
            group: .agentAgent, "Calendar access",
            keywords: ["read calendar", "add calendar events", "events", "meetings", "tools"]),
        .init(
            group: .agentAgent, "Reminders access",
            keywords: ["read reminders", "change reminders", "to-do", "todo", "tasks", "tools"]),
        .init(
            group: .agentAgent, "Web search",
            keywords: ["browse", "internet", "search engine", "tools"]),
        .init(
            group: .agentAgent, "File access",
            keywords: [
                "read files", "change files", "write", "trash", "folders", "documents", "tools"
            ]),
        .init(
            group: .agentAgent, "Fetch web pages",
            keywords: ["url", "download", "internet", "website", "browse", "tools"]),
        .init(
            group: .agentAgent, "Mac actions",
            keywords: [
                "open apps", "open links", "apple shortcuts", "system actions", "window layouts",
                "tools"
            ]),
        .init(
            group: .agentAgent, "Personal data",
            keywords: [
                "contacts", "note", "clipboard history", "snippets", "quicklinks", "privacy",
                "tools"
            ]),
        .init(
            group: .agentAgent, "Context",
            keywords: [
                "frontmost app", "selected text", "selection", "clipboard", "accessibility",
                "tools"
            ]),
        .init(
            group: .agentAgent, "Sessions",
            keywords: [
                "other chats", "read chats", "archive chats", "history", "conversations", "tools"
            ]),
        .init(
            group: .agentAgent, "Memory rules",
            keywords: ["read memory", "change memory", "remember", "forget", "tools"]),
        .init(
            group: .agentAgent, "MCP server trust",
            keywords: ["mcp", "tools", "always allow", "never allow", "model context protocol"]),
        .init(
            .agentAgent, "Tool call rounds",
            keywords: ["mcp", "tools", "limit", "loop", "unlimited"]),
        .init(
            .agentAgent, "Notify when the agent is waiting",
            keywords: ["notification", "alert", "banner", "approval", "question", "background"])
    ]

    private static let agentRules: [SettingsSearchEntry] = [
        .init(
            pane: .agentRules,
            keywords: [
                "ai", "agent", "shell", "path", "patterns", "allow", "deny", "glob", "commands",
                "files", "folders"
            ]),
        .init(
            group: .agentRulesShellRules, "Shell rules",
            keywords: ["shell", "terminal", "commands", "patterns", "allow", "deny", "glob"]),
        .init(
            .agentRulesShellRules, "Add Shell Rule",
            keywords: ["shell", "terminal", "command", "pattern", "always allow"]),
        .init(
            group: .agentRulesPathRules, "Path rules",
            keywords: ["files", "folders", "paths", "patterns", "allow", "deny", "glob"]),
        .init(
            .agentRulesPathRules, "Add Path Rule",
            keywords: ["files", "folder", "path", "pattern", "always allow"])
    ]

    private static let agentMemory: [SettingsSearchEntry] = [
        .init(
            pane: .agentMemory,
            keywords: [
                "ai", "agent", "remember", "forget", "preferences", "facts", "personal", "privacy"
            ]),
        .init(
            .agentMemoryMemory, "Add Memory",
            keywords: ["remember", "fact", "preference", "agent"]),
        .init(
            .agentMemoryMemory, "Forget All…",
            keywords: ["memory", "clear", "delete", "remember", "privacy"])
    ]

    private static let aiProviders: [SettingsSearchEntry] = [
        .init(
            pane: .aiProviders,
            keywords: [
                "ai", "sign in", "connect", "codex", "claude", "grok", "xai", "opencode", "cursor",
                "agent", "api key", "connection", "base url", "openai", "anthropic", "ollama",
                "models", "hide models"
            ]),
        .init(
            group: .aiProvidersOnThisMac, "Apple Intelligence",
            keywords: ["on device", "local", "private", "foundation models"]),
        .init(
            group: .aiProvidersInstalled, "Installed AI tools",
            keywords: ["codex", "claude", "grok", "opencode", "cursor", "command", "cli", "sign in"]),
        .init(
            .aiProvidersAPIConnections, "Add API Connection",
            keywords: [
                "api key", "base url", "openai", "anthropic", "gemini", "openrouter", "ollama",
                "compatible", "endpoint"
            ])
    ]

    private static let mcpServers: [SettingsSearchEntry] = [
        .init(
            pane: .mcpServers,
            keywords: ["ai", "tools", "model context protocol", "server", "@slug"]),
        .init(
            .mcpServersMCPServers, "Enable MCP servers",
            keywords: ["tools", "model context protocol"]),
        .init(
            .mcpServersMCPServers, "Add MCP Server",
            keywords: ["tools", "model context protocol", "stdio", "oauth", "http"])
    ]

    private static let quickActions: [SettingsSearchEntry] = [
        .init(
            pane: .quickActions,
            keywords: ["selected text", "rewrite", "translate", "summarize"]),
        .init(
            .quickActionsQuickActions, "Enable Quick Actions",
            keywords: ["selected text", "accessibility"]),
        .init(
            group: .quickActionsActions, "Actions",
            keywords: ["shortcut", "replace", "preview", "customize"]),
        .init(
            .quickActionsActions, "Add Quick Action",
            keywords: ["new", "custom", "prompt", "instructions", "alias"]),
        .init(
            .quickActionsModel, "Model",
            keywords: ["llm", "ai", "default"]),
        .init(
            .quickActionsTranslate, "Translate to",
            keywords: ["language", "locale"])
    ]

    private static let fileSearch: [SettingsSearchEntry] = [
        .init(
            pane: .fileSearch,
            keywords: ["spotlight", "files", "folders", "find"]),
        .init(
            .fileSearchFileSearch, "Enable File Search",
            keywords: ["spotlight", "index"]),
        .init(
            group: .fileSearchCommands, "File search commands",
            keywords: ["shortcut", "launcher"]),
        .init(
            group: .fileSearchSearchScopes, "Search Scopes",
            keywords: ["folders", "locations", "home", "add folder"]),
        .init(
            group: .fileSearchIgnorePatterns, "Ignore Patterns",
            keywords: ["exclude", "glob", "node_modules", "skip"]),
        .init(
            .fileSearchScreenshots, "Enable Screenshot Search",
            keywords: ["screenshots", "screen capture", "images", "spotlight"]),
        .init(
            .fileSearchScreenshots, "Search text in screenshots",
            keywords: ["ocr", "recognize", "text recognition", "vision", "screen capture"])
    ]

    private static let notes: [SettingsSearchEntry] = [
        .init(pane: .notes, keywords: ["markdown", "scratchpad", "floating"]),
        .init(
            .notesNotes, "Enable Notes",
            keywords: ["markdown", "scratchpad"]),
        .init(
            .notesOptions, "Render Markdown",
            keywords: ["markdown", "formatting", "preview", "raw", "source"]),
        .init(
            .notesOptions, "Show Formatting Bar",
            keywords: ["toolbar", "format bar", "buttons", "bold", "heading", "markdown"]),
        .init(
            .notesOptions, "Show in Menu Bar",
            keywords: ["status bar", "menu bar icon", "status item", "toolbar icon"]),
        .init(
            .notesOptions, "Notes Folder",
            keywords: ["location", "path", "dotfiles", "files", "markdown"]),
        .init(
            group: .notesCommands, "Notes commands",
            keywords: ["shortcut", "new note", "search notes"])
    ]

    private static let snippets: [SettingsSearchEntry] = [
        .init(
            pane: .snippets,
            keywords: ["expansion", "keyword", "text replacement", "template"]),
        .init(
            .snippetsSnippets, "Enable snippets",
            keywords: ["expansion", "keystrokes", "accessibility"]),
        .init(
            .snippetsSnippets, "Default action",
            keywords: ["enter", "return", "paste", "copy", "primary"]),
        .init(
            group: .snippetsCommands, "Snippet commands",
            keywords: ["shortcut", "hotkey", "launcher", "browser"]),
        .init(
            .snippetsLibrary, "New Snippet",
            keywords: ["add", "keyword", "expansion"]),
        .init(
            .snippetsLibrary, "Snippets Folder",
            keywords: ["reveal", "finder", "markdown", "files", "location", "path", "dotfiles"])
    ]

    private static let dictation: [SettingsSearchEntry] = [
        .init(
            pane: .dictation,
            keywords: ["speech", "voice", "talk", "transcribe", "microphone", "speak"]),
        .init(
            .dictationDictation, "Enable Dictation",
            keywords: ["speech to text", "voice", "microphone", "permission"]),
        .init(
            .dictationShortcut, "Shortcut behavior",
            keywords: ["hold to talk", "push to talk", "toggle", "mode"]),
        .init(.dictationShortcut, "Shortcut", keywords: ["hotkey", "key", "globe", "fn"]),
        .init(
            .dictationShortcut, "Play sounds",
            keywords: ["sound", "chime", "beep", "audio", "feedback"]),
        .init(
            group: .dictationSpeechModel, "Speech model",
            keywords: ["engine", "parakeet", "qwen", "whisper", "local model", "download", "apple"]),
        .init(
            .dictationLanguage, "Language",
            keywords: ["locale", "speech model", "download", "on-device"]),
        .init(.dictationOutput, "Microphone", keywords: ["input", "headset", "device"]),
        .init(
            .dictationOutput, "When finished",
            keywords: ["paste", "copy", "clipboard", "destination"]),
        .init(
            .dictationOutput, "Insert while recording",
            keywords: ["live", "streaming", "chunk", "pause"]),
        .init(
            .dictationOutput, "Adapt capitalization",
            keywords: ["uppercase", "lowercase", "sentence", "spacing"])
    ]

    private static let liveTranscript: [SettingsSearchEntry] = [
        .init(
            pane: .liveTranscript,
            keywords: ["record", "meeting", "call", "transcribe", "system audio", "captions"]),
        .init(
            .liveTranscriptLiveTranscript, "Enable Live Transcript",
            keywords: ["microphone", "system audio", "permission", "record"]),
        .init(
            .liveTranscriptLiveTranscript, "Keep the recording",
            keywords: ["audio", "file", "save", "download", "m4a", "recording"]),
        .init(
            group: .liveTranscriptSpeechModel, "Speech model",
            keywords: ["engine", "parakeet", "qwen", "whisper", "local model", "download", "apple"]),
        .init(
            group: .liveTranscriptSpeakers, "Speakers & Echo",
            keywords: ["diarization", "voices", "echo", "speakers", "headphones", "participants"]),
        .init(
            .liveTranscriptSpeakers, "Participant names",
            keywords: ["names", "zoom", "teams", "meet", "calendar", "attendees", "accessibility"]),
        .init(
            .liveTranscriptSpeakers, "Remember voices",
            keywords: ["voice print", "recognize", "speaker", "names", "profile"]),
        .init(
            group: .liveTranscriptAICleanup, "AI Cleanup",
            keywords: ["ai", "llm", "model", "tidy", "punctuation", "reasoning effort"]),
        .init(
            .liveTranscriptAICleanup, "Clean up while recording",
            keywords: ["ai", "automatic", "live", "tidy", "passage"]),
        .init(
            .liveTranscriptAICleanup, "Vocabulary",
            keywords: ["names", "terms", "spelling", "words", "jargon", "dictionary"]),
        .init(
            group: .liveTranscriptCommands, "Live Transcript commands",
            keywords: ["shortcut", "launcher", "start", "stop"])
    ]

    private static let navigation: [SettingsSearchEntry] = [
        .init(
            pane: .navigation,
            keywords: ["window", "switch", "menu bar", "focus", "raise"]),
        .init(
            .navigationNavigation, "Enable navigation",
            keywords: ["window switcher", "menu bar", "accessibility"]),
        .init(
            group: .navigationCommands, "Navigation commands",
            keywords: ["shortcut", "hotkey", "alias", "launcher"]),
        .init(
            .navigationMenuSearch, "Show Apple menu items",
            keywords: ["apple menu", "about this mac", "recent items", "sleep", "logo"]),
        .init(
            .navigationMenuSearch, "Disabled Applications",
            keywords: ["exclude", "password manager", "ignore", "privacy", "menu bar"])
    ]

    private static let windowManagement: [SettingsSearchEntry] = [
        .init(
            pane: .windowManagement,
            keywords: ["tile", "halves", "thirds", "maximize", "snap", "layouts", "arrangement"]),
        .init(
            .windowManagementWindowManagement, "Enable window management",
            keywords: ["tile", "accessibility"]),
        .init(
            .windowManagementOptions, "Cycling",
            keywords: ["repeat", "thirds", "halves", "displays", "monitor", "screens"]),
        .init(
            .windowManagementOptions, "Gap between windows",
            keywords: ["padding", "spacing", "margin", "points"]),
        .init(
            .windowManagementOptions, "Shortcut preset",
            keywords: ["rectangle", "magnet", "spectacle", "defaults", "import", "shortcuts"]),
        .init(
            group: .windowManagementOptions, "Window commands",
            keywords: ["shortcut", "alias", "left half", "maximize", "center"]),
        .init(
            group: .windowManagementLayoutCommands, "Layout and room commands",
            keywords: [
                "shortcut", "launcher", "create layout", "capture", "switch room", "create room"
            ]),
        .init(
            group: .windowManagementLayouts, "Window Layouts",
            keywords: [
                "layout", "arrangement", "workspace", "preset", "restore windows",
                "multi display", "monitor", "alias"
            ]),
        .init(
            .windowManagementLayouts, "Show layouts in launcher",
            keywords: ["hide", "visibility", "search"]),
        .init(
            .windowManagementLayouts, "New Layout",
            keywords: ["add", "create", "arrangement", "preset"]),
        .init(
            .windowManagementLayouts, "Create Layout from Current Windows",
            keywords: ["capture", "snapshot", "current", "save arrangement"]),
        .init(
            group: .windowManagementRooms, "Rooms",
            keywords: [
                "room", "project", "workspace", "tile", "focus", "columns", "grid", "stack",
                "hide other apps", "switch project", "alias"
            ]),
        .init(
            .windowManagementRooms, "Show rooms in launcher",
            keywords: ["hide", "visibility", "search"]),
        .init(
            .windowManagementRooms, "New Room",
            keywords: ["add", "create", "project", "windows"]),
        .init(
            group: .windowManagementCustomSizes, "Custom Sizes",
            keywords: [
                "custom", "size", "resize", "dimensions", "pixels", "points", "percent", "alias"
            ]),
        .init(
            .windowManagementCustomSizes, "New Custom Size",
            keywords: ["add", "create", "resize", "window size"])
    ]

    private static let clipboard: [SettingsSearchEntry] = [
        .init(
            pane: .clipboard,
            keywords: ["paste", "history", "copy", "pasteboard"]),
        .init(
            .clipboardClipboard, "Enable Clipboard History",
            keywords: ["disable", "turn off", "monitor", "record", "privacy"]),
        .init(
            group: .clipboardCommands, "Clipboard commands",
            keywords: ["shortcut", "hotkey", "launcher", "paste", "browser"]),
        .init(
            .clipboardHistory, "Keep history for",
            keywords: ["retention", "delete", "privacy", "expire"]),
        .init(
            .clipboardHistory, "Search text in images and PDFs",
            keywords: ["OCR", "recognize", "scan", "screenshot", "background", "idle"]),
        .init(
            .clipboardHistory, "Default action",
            keywords: ["enter", "return", "paste", "copy", "primary"]),
        .init(
            group: .clipboardDisabledApplications, "Disabled Applications",
            keywords: ["exclude", "password manager", "ignore", "privacy"]),
        .init(
            .clipboardDisabledApplications, "Clear history",
            keywords: ["delete", "erase", "wipe"])
    ]

    private static let emoji: [SettingsSearchEntry] = [
        .init(
            pane: .emoji,
            keywords: ["picker", "character", "unicode", "smiley"]),
        .init(
            group: .emojiCommands, "Emoji commands",
            keywords: ["shortcut", "hotkey", "launcher", "picker"]),
        .init(
            .emojiAppearance, "Emoji Skin Tone",
            keywords: ["colour", "color", "fitzpatrick", "default"]),
        .init(
            .emojiAppearance, "Column Count",
            keywords: ["columns", "density", "zoom", "six", "eight", "ten"]),
        .init(
            .emojiSearch, "Custom Keywords",
            keywords: ["reset", "search", "terms", "alias", "tags", "edit keywords"])
    ]

    private static let calendar: [SettingsSearchEntry] = [
        .init(
            pane: .calendar,
            keywords: ["meetings", "events", "zoom", "join", "schedule"]),
        .init(
            .calendarCalendar, "Join meetings from Blitz",
            keywords: ["zoom", "meet", "teams", "permission"]),
        .init(
            .calendarCalendar, "Upcoming meetings in launcher",
            keywords: ["count", "limit", "events"]),
        .init(
            .calendarJoining, "Show the join card",
            keywords: ["hud", "timing", "early", "reminder"]),
        .init(
            .calendarJoining, "Auto Join Meetings",
            keywords: ["automatic", "start"]),
        .init(
            .calendarJoining, "Only join known meeting services",
            keywords: ["zoom", "meet", "teams", "links", "placeholder", "skip"]),
        .init(
            .calendarJoining, "Confirm before joining",
            keywords: ["ask", "prompt"]),
        .init(
            .calendarJoining, "Camera Preview",
            keywords: ["webcam", "mirror", "video", "check"]),
        .init(
            .calendarJoining, "Open Meeting Links In",
            keywords: ["browser", "chrome", "safari", "firefox", "meet", "web"]),
        .init(
            .calendarMenuBar, "Calendar in Menu Bar",
            keywords: ["status item", "menubar", "date"]),
        .init(
            .calendarMenuBar, "Days to Show",
            keywords: ["tomorrow", "week", "next 7 days", "range", "agenda", "schedule"]),
        .init(
            .calendarMenuBar, "Show Upcoming Events",
            keywords: ["menubar", "next event", "title"]),
        .init(
            .calendarMenuBar, "Only show events with meetings",
            keywords: ["links", "filter", "menubar"]),
        .init(
            .calendarMenuBar, "Hide when there are no upcoming events",
            keywords: ["empty", "idle", "menubar", "space"]),
        .init(
            .calendarMenuBar, "Hide Current Event",
            keywords: ["started", "time left", "menubar"]),
        .init(
            group: .calendarCommands, "Calendar commands",
            keywords: ["shortcut", "launcher", "join", "schedule", "create event"]),
        .init(
            .calendarCalendars, "New Events Go To",
            keywords: ["default calendar", "create event", "new event", "chat", "agent"]),
        .init(
            group: .calendarCalendars, "Calendars",
            keywords: [
                "accounts", "sources", "choose", "icloud", "google", "outlook", "exchange", "open"
            ])
    ]

    private static let reminders: [SettingsSearchEntry] = [
        .init(
            pane: .reminders,
            keywords: ["todo", "to-do", "tasks", "due", "checklist"]),
        .init(
            .remindersReminders, "Manage reminders from Blitz",
            keywords: ["todo", "tasks", "permission"]),
        .init(
            group: .remindersCommands, "Reminders commands",
            keywords: ["shortcut", "launcher", "create reminder", "smart", "ai", "natural language"]),
        .init(
            group: .remindersSmartReminder, "Smart Reminder",
            keywords: ["ai", "llm", "model", "reasoning effort", "natural language"]),
        .init(
            group: .remindersLists, "Lists",
            keywords: ["accounts", "sources", "choose", "icloud", "exchange"])
    ]

    private static let contacts: [SettingsSearchEntry] = [
        .init(
            pane: .contacts,
            keywords: ["address book", "people", "phone", "call", "email", "dial"]),
        .init(
            .contactsContacts, "Use contacts in Blitz",
            keywords: ["address book", "people", "permission"]),
        .init(
            group: .contactsCommands, "Contacts commands",
            keywords: ["shortcut", "launcher", "search contacts"]),
        .init(
            group: .contactsLauncherSearch, "Contacts in launcher search",
            keywords: ["root search", "mark", "pin", "favorite", "people"])
    ]

    private static let extensions: [SettingsSearchEntry] = [
        .init(
            pane: .extensions,
            keywords: ["raycast", "plugins", "store", "javascript"]),
        .init(
            .extensionsExtensions, "Enable extensions",
            keywords: ["raycast", "third party", "javascript"]),
        .init(
            group: .extensionsCommands, "Extension commands",
            keywords: ["store", "alias", "shortcut", "hotkey"]),
        .init(
            .extensionsInstall, "Search extensions",
            keywords: ["store", "browse", "install"]),
        .init(
            .extensionsInstall, "Install from GitHub",
            keywords: ["source", "build", "repository", "package manager", "pnpm", "npm", "yarn", "bun"]),
        .init(
            .extensionsInstall, "Import from Raycast",
            keywords: ["migrate", "existing"]),
        .init(
            .extensionsInstall, "Add from folder",
            keywords: ["local", "develop", "sideload"]),
        .init(
            group: .extensionsInstalled, "Installed extensions",
            keywords: [
                "library", "uninstall", "update", "preferences", "appearance", "alias", "shortcut"
            ]),
        .init(
            .extensionsInstalled, "Update automatically",
            keywords: ["auto update", "updates", "daily", "background", "store"]),
        .init(
            group: .extensionsCompatibility, "Compatibility",
            keywords: ["supported", "unsupported", "raycast api"]),
        .init(
            .extensionsStorage, "Leftover files",
            keywords: ["clean up", "disk", "reclaim", "cache"])
    ]

    private static let permissions: [SettingsSearchEntry] = [
        .init(
            pane: .permissions,
            keywords: ["privacy", "tcc", "access", "grant"]),
        .init(
            .permissionsAccessibility, "Accessibility",
            keywords: ["paste", "keystrokes", "privacy", "grant"]),
        .init(
            .permissionsCalendars, "Calendars",
            keywords: ["events", "privacy", "grant", "eventkit"]),
        .init(
            .permissionsReminders, "Reminders",
            keywords: ["todo", "tasks", "privacy", "grant", "eventkit"]),
        .init(
            .permissionsContacts, "Contacts",
            keywords: ["address book", "people", "privacy", "grant"]),
        .init(
            .permissionsMicrophone, "Microphone",
            keywords: ["dictation", "voice", "audio", "privacy", "grant"]),
        .init(
            .permissionsSystemAudio, "System Audio Recording",
            keywords: ["live transcript", "audio capture", "sound", "privacy", "grant"])
    ]

    private static let backup: [SettingsSearchEntry] = [
        .init(
            pane: .backup,
            keywords: ["export", "import", "restore", "migrate", "raycast"]),
        .init(
            .backupExport, "Export Backup",
            keywords: ["save", "blitz file", "archive"]),
        .init(
            .backupImport, "Backup File",
            keywords: ["restore", "choose", "blitz file"]),
        .init(
            .backupImportFromRaycast, "Raycast Export",
            keywords: ["migrate", "rayconfig", "passphrase"]),
        .init(
            .backupSettingsFile, "Sync settings file",
            keywords: ["settings.json", "config", "json", "dotfiles", ".config", "edit"])
    ]

    private static let about: [SettingsSearchEntry] = [
        .init(
            pane: .about,
            keywords: ["version", "licence", "license", "credits"]),
        .init(
            .aboutAbout, "Check for Updates",
            keywords: ["version", "upgrade", "release"]),
        .init(
            group: .aboutLinks, "Links",
            keywords: ["github", "source", "issues", "website"])
    ]
}
