// `@preconcurrency` downgrades AX diagnostics: `kAX…` are mutable C globals, but constant.
@preconcurrency import ApplicationServices
import AppKit

/// Zoom, Teams or Meet's open participant list; nothing is clicked, so a hidden list is not read.
enum MeetingRosterReader {
    /// A hung call app must not stall the read; per element, as the menu walk does.
    private static let timeout: Float = 0.05
    private static let budget: Duration = .milliseconds(400)
    private static let nodeLimit = 1_500
    private static let depthLimit = 40

    struct CallApp: Sendable {
        let pid: pid_t
        let app: MeetingRoster.App
    }

    /// The running apps a call could be in; read on the main actor, walked off it.
    @MainActor
    static func callApps() -> [CallApp] {
        NSWorkspace.shared.runningApplications.compactMap { running in
            guard let bundleID = running.bundleIdentifier, let app = MeetingRoster.app(bundleID: bundleID)
            else { return nil }
            return CallApp(pid: running.processIdentifier, app: app)
        }
    }

    /// Everyone listed but the user, from the one call that shows a list; nil when none does.
    static func others(in apps: [CallApp], excluding user: Set<String>) -> [String]? {
        guard Permissions.isAccessibilityTrusted() else { return nil }
        let rosters = apps.compactMap { call in
            MeetingRoster.others(in: nodes(of: call.pid, app: call.app), app: call.app)
        }
        guard rosters.count == 1 else { return nil }
        return rosters[0].filter { !user.contains($0.lowercased()) }
    }

    private static func nodes(of pid: pid_t, app: MeetingRoster.App) -> [MeetingAXNode] {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        let deadline = ContinuousClock.now + budget
        var nodes: [MeetingAXNode] = []
        func walk(_ element: AXUIElement, parent: Int?, depth: Int) {
            guard nodes.count < nodeLimit, depth < depthLimit, ContinuousClock.now < deadline else {
                return
            }
            AXUIElementSetMessagingTimeout(element, timeout)
            let role = string(element, kAXRoleAttribute) ?? ""
            let url = role == "AXWebArea" ? (urlString(element) ?? "") : ""
            if role == "AXWebArea", !MeetingRoster.readsWebArea(url: url, in: app) { return }
            // Chat and text the user types are never read.
            if ["AXTextField", "AXTextArea", "AXSecureTextField"].contains(role) { return }
            let title = string(element, kAXTitleAttribute) ?? ""
            let description = string(element, kAXDescriptionAttribute) ?? ""
            if title == "Message List" || description == "Message List" { return }
            let value = role == "AXStaticText" ? (string(element, kAXValueAttribute) ?? "") : ""
            let index = nodes.count
            nodes.append(
                MeetingAXNode(
                    parent: parent, role: role, title: value.isEmpty ? title : value,
                    description: description,
                    identifier: string(element, kAXIdentifierAttribute) ?? "", url: url))
            for child in children(of: element) { walk(child, parent: index, depth: depth + 1) }
        }
        for window in children(of: application, kAXWindowsAttribute) {
            AXUIElementSetMessagingTimeout(window, timeout)
            if app == .zoom, string(window, kAXIdentifierAttribute) != MeetingRoster.zoomWindow {
                continue
            }
            walk(window, parent: nil, depth: 0)
        }
        return nodes
    }

    private static func children(
        of element: AXUIElement, _ attribute: String = kAXChildrenAttribute
    ) -> [AXUIElement] {
        (value(element, attribute) as? [AXUIElement]) ?? []
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let text = value(element, attribute) as? String, text.utf8.count <= 512 else { return nil }
        return text
    }

    private static func urlString(_ element: AXUIElement) -> String? {
        let url = value(element, "AXURL")
        return (url as? URL)?.absoluteString ?? (url as? String)
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }
}
