//
//  SafariWebExtensionHandler.swift
//  TabSwitcher Extension
//
//  Answers the extension's `browser.runtime.sendNativeMessage` calls. The only request is
//  { type: "settings:get" }: it replies with what the Tab Switcher app saved in the shared App
//  Group, as { settings: {...} | null, clearToken: String | null }. The settings popover on
//  Safari's toolbar (extension/popup) also writes: `{ type: "settings:set", settings: {...} }`
//  applies just the keys given, each checked as the app checks it (TabSwitcherSettings.applying
//  in Settings.swift, compiled into this target too), and replies { settings } or { error };
//  `{ type: "data:clear" }` saves a new clear token and replies { clearToken }; after either,
//  the running app is told with a Darwin notification (SharedSettingsSignal).
//  `{ type: "app:open" }` opens the app's window (replies { opened }). `{ type: "snapshot:push", snapshot }` is forwarded to the running app
//  over a CFMessagePort named "<App Group>.panel" (in memory only); the reply is
//  { delivered: Bool }, false when the app is not running. `{ type: "focus:push", windowId }`
//  (null when no browser window has focus) goes the same way. `log` writes to the system log.
//

import SafariServices
import os

private let diagLog = Logger(subsystem: "xyz.ayovictor.tabswitcher", category: "extension")

class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem
        let message = request?.userInfo?[SFExtensionMessageKey] as? [String: Any]

        var reply: [String: Any] = [:]
        if message?["type"] as? String == "settings:get" {
            let shared = SharedSettings.defaults
            if let data = shared?.data(forKey: SharedSettings.settingsKey),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                reply["settings"] = object
            } else {
                reply["settings"] = NSNull()
            }
            reply["clearToken"] = shared?.string(forKey: SharedSettings.clearTokenKey) ?? NSNull()
        } else if message?["type"] as? String == "settings:set" {
            reply = SharedSettings.set(message?["settings"])
        } else if message?["type"] as? String == "data:clear" {
            reply = SharedSettings.requestClear()
        } else if message?["type"] as? String == "app:open" {
            reply["opened"] = ContainingApp.open()
        } else if message?["type"] as? String == "snapshot:push" || message?["type"] as? String == "focus:push" {
            reply["delivered"] = PanelPort.send(message ?? [:])
        } else if message?["type"] as? String == "log" {
            // Diagnostics from the background (event names, counts, timings; nothing from a page).
            let what = message?["what"] as? String ?? "?"
            let data = (message?["data"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            diagLog.notice("\(what, privacy: .public) \(data, privacy: .public)")
            reply["ok"] = true
        } else {
            reply["error"] = "unknown request"
        }

        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}

/// Where the app and the extension share settings. Keep in sync with TabSwitcher/Settings.swift.
enum SharedSettings {
    static let settingsKey = "settings"
    static let clearTokenKey = "clearToken"
    static var defaults: UserDefaults? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TabSwitcherAppGroup") as? String else { return nil }
        return UserDefaults(suiteName: group)
    }

    /// `settings:set`: apply `patch` to the saved settings (or the defaults) and save them.
    static func set(_ patch: Any?) -> [String: Any] {
        guard let defaults else { return ["error": "Tab Switcher can’t share settings with Safari. Open the app to change them."] }
        guard let patch = patch as? [String: Any], !patch.isEmpty else { return ["error": "Nothing to change."] }
        let current = defaults.data(forKey: settingsKey)
            .flatMap { try? JSONDecoder().decode(TabSwitcherSettings.self, from: $0) } ?? TabSwitcherSettings()
        let next: TabSwitcherSettings
        do {
            next = try current.applying(patch)
        } catch let error as TabSwitcherSettings.EditError {
            return ["error": error.message]
        } catch {
            return ["error": "Couldn’t save that change."]
        }
        guard let data = try? JSONEncoder().encode(next),
              let object = try? JSONSerialization.jsonObject(with: data) else { return ["error": "Couldn’t save that change."] }
        if next != current {
            defaults.set(data, forKey: settingsKey)
            SharedSettingsSignal.post(SharedSettingsSignal.changedSuffix)
            // As in the app (SettingsStore): turning the panel off forgets what it was going to show.
            if current.panel && !next.panel { SharedSettingsSignal.post(SharedSettingsSignal.forgetSuffix) }
        }
        return ["settings": object]
    }

    /// `data:clear`: the same request the app's "Clear…" makes (SettingsStore.requestClear).
    static func requestClear() -> [String: Any] {
        guard let defaults else { return ["error": "Tab Switcher can’t share settings with Safari."] }
        let token = UUID().uuidString
        defaults.set(token, forKey: clearTokenKey)
        SharedSettingsSignal.post(SharedSettingsSignal.forgetSuffix)
        return ["clearToken": token]
    }
}

/// The Tab Switcher app this extension ships inside (…/Tab Switcher.app/Contents/PlugIns/X.appex).
enum ContainingApp {
    static func open() -> Bool {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app" else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Opening the running app sends it a reopen event, which shows its window
        // (AppDelegate.applicationShouldHandleReopen).
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        return true
    }
}

/// The way to the running app: a CFMessagePort named after the App Group (spike: allowed in the
/// sandbox for both targets, 8 MB delivered). Nothing is written to disk.
enum PanelPort {
    /// Message id the app's port callback expects for a snapshot.
    static let snapshotMessageID: Int32 = 1

    /// Sends `message` (the `{ type, snapshot }` object) as JSON. False when the app is not
    /// running (no port) or does not answer within a second.
    static func send(_ message: [String: Any]) -> Bool {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TabSwitcherAppGroup") as? String,
              JSONSerialization.isValidJSONObject(message),
              let data = try? JSONSerialization.data(withJSONObject: message),
              let remote = CFMessagePortCreateRemote(nil, (group + ".panel") as CFString) else { return false }
        defer { CFMessagePortInvalidate(remote) }
        let status = CFMessagePortSendRequest(remote, snapshotMessageID, data as CFData, 1.0, 0, nil, nil)
        return status == kCFMessagePortSuccess
    }
}
