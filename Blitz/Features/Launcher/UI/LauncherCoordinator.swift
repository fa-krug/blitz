import AppKit

/// Owns launcher activation: the one funnel from a palette row to whatever the entry's kind runs.
@MainActor
final class LauncherCoordinator {
    private let ranking: LauncherRankingStore
    private let windowController: PaletteWindowController
    private let paletteCoordinator: PaletteCoordinator
    private let settingsCoordinator: SettingsCoordinator
    private let customCommandCoordinator: CustomCommandCoordinator
    private let systemActionCoordinator: SystemActionCoordinator
    private let quicklinkCoordinator: QuicklinkCoordinator
    private let windowCommandCoordinator: WindowCommandCoordinator
    private let windowLayoutCoordinator: WindowLayoutCoordinator
    private let snippetCoordinator: SnippetCoordinator
    private let fileSearchCoordinator: FileSearchCoordinator
    private let menuSearchCoordinator: MenuSearchCoordinator
    private let windowSwitchCoordinator: WindowSwitchCoordinator
    private let notesCoordinator: NotesCoordinator
    private let extensionCoordinator: ExtensionCoordinator
    private let calendarCoordinator: CalendarCoordinator
    /// The backup commands only, which need the live stores to gather from and apply to.
    private unowned let core: AppCore
    let queryHistory: LauncherQueryHistoryStore

    init(
        ranking: LauncherRankingStore,
        queryHistory: LauncherQueryHistoryStore,
        windowController: PaletteWindowController,
        paletteCoordinator: PaletteCoordinator,
        settingsCoordinator: SettingsCoordinator,
        customCommandCoordinator: CustomCommandCoordinator,
        systemActionCoordinator: SystemActionCoordinator,
        quicklinkCoordinator: QuicklinkCoordinator,
        windowCommandCoordinator: WindowCommandCoordinator,
        windowLayoutCoordinator: WindowLayoutCoordinator,
        snippetCoordinator: SnippetCoordinator,
        fileSearchCoordinator: FileSearchCoordinator,
        menuSearchCoordinator: MenuSearchCoordinator,
        windowSwitchCoordinator: WindowSwitchCoordinator,
        notesCoordinator: NotesCoordinator,
        extensionCoordinator: ExtensionCoordinator,
        calendarCoordinator: CalendarCoordinator,
        core: AppCore
    ) {
        self.ranking = ranking
        self.queryHistory = queryHistory
        self.windowController = windowController
        self.paletteCoordinator = paletteCoordinator
        self.settingsCoordinator = settingsCoordinator
        self.customCommandCoordinator = customCommandCoordinator
        self.systemActionCoordinator = systemActionCoordinator
        self.quicklinkCoordinator = quicklinkCoordinator
        self.windowCommandCoordinator = windowCommandCoordinator
        self.windowLayoutCoordinator = windowLayoutCoordinator
        self.snippetCoordinator = snippetCoordinator
        self.fileSearchCoordinator = fileSearchCoordinator
        self.menuSearchCoordinator = menuSearchCoordinator
        self.windowSwitchCoordinator = windowSwitchCoordinator
        self.notesCoordinator = notesCoordinator
        self.extensionCoordinator = extensionCoordinator
        self.calendarCoordinator = calendarCoordinator
        self.core = core
    }

    // MARK: - Activation

    func recordQuery(_ query: String, from origin: LauncherQueryHistory.Origin) {
        queryHistory.record(query, from: origin)
    }

    func launch(
        _ app: AppEntry, searchQuery: String? = nil, arguments: [String: String] = [:]
    ) {
        // A category word is no search for the row: learning it would rank the row under "s".
        if !CommandCatalog.isQueryDriven(app) {
            let term = searchQuery.flatMap {
                AppEntry.Kind.matching(by: LauncherOrder.CategoryQuery($0)).contains(app.kind) ? nil : $0
            }
            ranking.visit(itemKey: app.preferenceKey, query: term)
        }
        // Commands dispatch before the palette hides: mode-switching commands keep it open.
        if app.kind == .command {
            guard let id = CommandCatalog.command(for: app) else { return }
            // Query-driven: only this row knows the URL the typed text resolved to.
            if id == .openInBrowser {
                paletteCoordinator.hidePalette(restoreFocus: false)
                if !AppLauncher.open(app.url) {
                    core.reportOpenFailure(app.url.host() ?? app.url.absoluteString, symbol: "safari")
                }
                return
            }
            if id == .createQuicklinkFromURL {
                quicklinkCoordinator.createQuicklink(link: app.url)
                return
            }
            runCommand(id, arguments: arguments)
            return
        }
        if app.kind == .quickAction {
            if let command = CommandCatalog.command(for: app) {
                runCommand(command)
                return
            }
            guard let id = CustomQuickAction.id(fromEntryID: app.id) else { return }
            core.quickActionCoordinator.run(id: id, values: arguments)
            return
        }
        if app.kind == .customCommand {
            guard let id = CustomCommand.id(fromEntryID: app.id) else { return }
            customCommandCoordinator.runCustomCommand(id: id, values: arguments)
            return
        }
        if app.kind == .systemAction {
            guard let action = SystemActionCatalog.action(forEntryID: app.id) else { return }
            systemActionCoordinator.runSystemAction(id: action.id)
            return
        }
        if app.kind == .windowCommand {
            if let command = WindowCommandCatalog.command(forEntryID: app.id) {
                windowCommandCoordinator.runWindowCommand(id: command.id)
                return
            }
            guard let id = CustomWindowSize.id(fromEntryID: app.id) else { return }
            windowCommandCoordinator.runCustomWindowSize(id: id)
            return
        }
        if app.kind == .windowRoom {
            // The coordinator hides the palette itself: entering must not restore focus first.
            guard let id = Room.id(fromEntryID: app.id) else { return }
            core.roomCoordinator.enterRoom(id: id)
            return
        }
        if app.kind == .windowLayout {
            // The coordinator hides the palette itself: a layout must not restore focus first.
            guard let id = WindowLayout.id(fromEntryID: app.id) else { return }
            windowLayoutCoordinator.runWindowLayout(id: id)
            return
        }
        // Before the palette hides: a view command takes the palette over rather than closing it.
        if app.kind == .extensionCommand {
            extensionCoordinator.runExtensionCommand(app, arguments: arguments)
            return
        }
        if app.kind == .meeting {
            guard let id = MeetingEvent.id(fromEntryID: app.id) else { return }
            calendarCoordinator.activateMeeting(id: id)
            return
        }
        // Before the palette hides: the card's page opens in this same palette.
        if app.kind == .contact {
            core.contactsCoordinator.showContact(entryID: app.id)
            return
        }
        // Before the palette hides: an unfilled quicklink stays up to ask first.
        if app.kind == .quicklink {
            guard let id = Quicklink.id(fromEntryID: app.id) else { return }
            quicklinkCoordinator.openQuicklink(id: id, values: arguments)
            return
        }
        if app.kind == .appleShortcut {
            guard let id = AppleShortcut.id(fromEntryID: app.id) else { return }
            core.appleShortcutCoordinator.run(id: id)
            return
        }
        let previous = windowController.previousTarget
        paletteCoordinator.hidePalette(restoreFocus: false)
        switch app.kind {
        case .application:
            Task {
                do {
                    // The selected copy, never whichever version of the app is running already.
                    try await AppLauncher.launch(app.url, allowsRunningApplicationSubstitution: false)
                } catch {
                    core.reportOpenFailure(
                        app.name, symbol: "app.dashed", reason: error.localizedDescription)
                }
            }
        case .systemSettings:
            guard let bundleID = app.bundleID else { return }
            if !AppLauncher.openSettingsPane(bundleID: bundleID) {
                core.reportOpenFailure(app.name, symbol: "gearshape")
            }
        case .snippet:
            guard let snippetID = StoredSnippet.id(fromEntryID: app.id) else { return }
            snippetCoordinator.expandSnippet(id: snippetID, target: previous)
        case .command, .quickAction, .customCommand, .systemAction, .windowCommand, .windowLayout,
            .windowRoom, .quicklink, .appleShortcut, .extensionCommand, .meeting, .contact:
            break  // handled above
        }
    }

    /// The one funnel a built-in command runs through, from a palette row or its global shortcut.
    func runCommand(_ id: CommandID, arguments: [String: String] = [:]) {
        switch id {
        case .quickAI:
            core.quickAICoordinator.show()
        case .aiChat:
            // Read first: hiding the palette can hand key status back to the chat it covered.
            let fromPalette = paletteCoordinator.isVisible
            dismissPalette()
            if fromPalette {
                core.aiChatCoordinator.showWindow(applyingOpenPolicy: true)
            } else {
                core.aiChatCoordinator.toggleWindow()
            }
        case .fixGrammar:
            core.quickActionCoordinator.run(.fixGrammar)
        case .rewrite:
            core.quickActionCoordinator.run(.rewrite)
        case .translate:
            core.quickActionCoordinator.run(.translate)
        case .summarize:
            core.quickActionCoordinator.run(.summarize)
        case .calculatorHistory:
            paletteCoordinator.togglePalette(mode: .calculatorHistory)
        case .clipboardHistory:
            paletteCoordinator.togglePalette(mode: .clipboard)
        case .pasteSequentially:
            core.clipboardCoordinator.pasteNextInSequence()
        case .searchEmoji:
            paletteCoordinator.togglePalette(mode: .emoji)
        case .searchFiles:
            fileSearchCoordinator.show()
        case .searchScreenshots:
            core.screenshotCoordinator.show()
        case .searchMenuItems:
            menuSearchCoordinator.show()
        case .switchWindows:
            windowSwitchCoordinator.show()
        case .switchWindowsBackwards:
            windowSwitchCoordinator.show(backwards: true)
        case .openCamera:
            dismissPalette()
            Task { await core.cameraCoordinator.show() }
        case .scanQRCode:
            dismissPalette()
            Task { await core.cameraCoordinator.show(.scan) }
        case .startLiveTranscript:
            dismissPalette()
            core.liveTranscriptCoordinator.start()
        case .stopLiveTranscript:
            dismissPalette()
            core.liveTranscriptCoordinator.stop()
        case .define:
            core.dictionaryCoordinator.show()
        case .extensionStore:
            extensionCoordinator.showStore()
        case .checkForExtensionUpdates:
            dismissPalette()
            extensionCoordinator.checkForUpdatesNow()
        case .openInBrowser, .createQuicklinkFromURL, .runShellCommand, .searchWeb:
            break  // Query-driven: each runs where the typed text is, never through this funnel.
        case .joinNextMeeting:
            calendarCoordinator.joinNextMeeting()
        case .copyMeetingLink:
            calendarCoordinator.copyNextMeetingLink()
        case .mySchedule:
            calendarCoordinator.showSchedule()
        case .openInCalendar:
            calendarCoordinator.openNextMeeting()
        case .createEvent:
            calendarCoordinator.createEvent()
        case .myReminders:
            core.remindersCoordinator.showReminders()
        case .createReminder:
            core.remindersCoordinator.createReminder()
        case .smartReminder:
            core.remindersCoordinator.createSmartReminder(
                note: arguments[SmartReminderArgumentsAccessory.fieldID] ?? "")
        case .searchContacts:
            core.contactsCoordinator.show()
        case .showNotes:
            dismissPalette()
            notesCoordinator.toggle()
        case .createNote:
            dismissPalette()
            notesCoordinator.createNote()
        case .searchNotes:
            dismissPalette()
            notesCoordinator.searchNotes()
        case .searchQuicklinks:
            paletteCoordinator.togglePalette(mode: .quicklinks)
        case .searchSnippets:
            snippetCoordinator.showSnippets()
        case .createSnippet:
            dismissPalette()
            snippetCoordinator.editSnippet(nil)
        case .createWindowLayout:
            dismissPalette()
            windowLayoutCoordinator.editWindowLayout(nil)
        case .captureWindowLayout:
            dismissPalette()
            windowLayoutCoordinator.captureWindowLayout()
        case .switchRoom:
            core.roomCoordinator.showRooms()
        case .createRoom:
            core.roomCoordinator.createRoom()
        case .createQuicklink:
            // Read before the hide: with the palette closed, a shortcut runs over the front app.
            let covered =
                paletteCoordinator.isVisible
                ? windowController.previousApp : NSWorkspace.shared.frontmostApplication
            dismissPalette()
            quicklinkCoordinator.createQuicklink(over: covered)
        case .importQuicklinks:
            dismissPalette()
            Task { await quicklinkCoordinator.importQuicklinks() }
        case .exportQuicklinks:
            dismissPalette()
            Task { await quicklinkCoordinator.exportQuicklinks() }
        case .exportSettings:
            dismissPalette()
            Task { await BackupActions.runExportCommand(core: core) }
        case .importSettings:
            dismissPalette()
            Task { await BackupActions.runImportCommand(core: core) }
        case .importFromRaycast:
            dismissPalette()
            settingsCoordinator.showBackupSettings()
        case .checkForUpdates:
            dismissPalette()
            core.updateCoordinator.checkForUpdates()
        case .welcomeTour:
            dismissPalette()
            core.onboardingCoordinator.showOnboarding()
        case .settings:
            dismissPalette()
            settingsCoordinator.showSettings()
        case .about:
            dismissPalette()
            settingsCoordinator.showAbout()
        case .quit:
            NSApp.terminate(nil)
        }
    }

    /// A shortcut runs these with nothing open, where a plain hide would still reset palette state.
    private func dismissPalette() {
        guard paletteCoordinator.isVisible else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
    }

    // MARK: - Row actions

    func resetRanking(for app: AppEntry) {
        ranking.reset(itemKey: app.preferenceKey)
    }

    /// Unmarked, so the link lands in clipboard history: it is copied to be pasted somewhere else.
    func copyDeepLink(_ link: URL) {
        Paster.copyPlainText(link.absoluteString)
        core.showMessage("Copied deeplink")
    }

    func canConfigure(_ app: AppEntry) -> Bool {
        app.kind == .extensionCommand || app.settingsTarget != nil
    }

    /// Opens the page that configures it — its extension's, or its own — and else its row.
    func configure(_ app: AppEntry) {
        if app.kind == .extensionCommand {
            extensionCoordinator.showExtensionSettings(for: app)
            return
        }
        guard let target = app.settingsTarget else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
        if let page = app.settingsPage {
            settingsCoordinator.showSettings(tab: target.tab, page: page)
        } else {
            settingsCoordinator.showSettings(tab: target.tab, revealing: target)
        }
    }

    func showInFinder(_ app: AppEntry) {
        paletteCoordinator.hidePalette(restoreFocus: false)
        AppLauncher.showInFinder(app.url)
    }

    /// Focus is never handed back: the relaunch takes it, or the app that refused has it.
    func restart(_ app: AppEntry) {
        guard app.kind == .application, let bundleID = app.bundleID else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
        Task { await AppLauncher.restart(bundleID: bundleID, url: app.url) }
    }

    /// Quits the app behind an entry; a no-op (palette stays put) when it isn't running.
    func quit(_ app: AppEntry, force: Bool = false) {
        guard app.kind == .application, let bundleID = app.bundleID else { return }
        quit(bundleID: bundleID, url: app.url, force: force)
    }

    // MARK: - Chat tools

    /// The installed apps `mac_open` resolves a name against: the launcher's own index.
    func openToolApps() -> [OpenToolCatalog.App] {
        core.appIndex.apps.filter { $0.kind == .application }.map { entry in
            OpenToolCatalog.App(
                name: entry.name, alternateNames: entry.alternateTitles, bundleID: entry.bundleID,
                path: entry.url.path)
        }
    }

    /// Nil once macOS took it, else why not; the palette stays, since a chat may be on it.
    func openForAgent(_ url: URL, isApplication: Bool) async -> String? {
        guard isApplication else { return AppLauncher.open(url) ? nil : "no app accepted it" }
        do {
            try await AppLauncher.launch(url)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Switch Windows quits through here too, with no `url`: every instance of the bundle.
    func quit(bundleID: String, url: URL? = nil, force: Bool = false) {
        // Nothing here takes focus, so hand it back unless that app is on its way out.
        let previous = windowController.previousApp
        let quittingPreviousApp =
            url.map {
                previous?.bundleURL?.resolvingSymlinksInPath().standardizedFileURL
                    == $0.resolvingSymlinksInPath().standardizedFileURL
            } ?? (previous?.bundleIdentifier == bundleID)
        guard AppLauncher.quit(bundleID: bundleID, url: url, force: force) else { return }
        paletteCoordinator.hidePalette(restoreFocus: !quittingPreviousApp)
    }
}
