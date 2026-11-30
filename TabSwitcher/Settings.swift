//
//  Settings.swift
//  Tab Switcher
//
//  Tab Switcher's settings, edited in this app and read by the Safari extension and by the
//  app's shortcut agent (ShortcutAgent.swift).
//
//  They are saved as JSON in a shared App Group. The extension's native handler
//  (TabSwitcher Extension/SafariWebExtensionHandler.swift) returns them to the extension,
//  which applies them when Safari next becomes active. The JSON shape and the shortcut
//  rules match extension/core/store.js and extension/core/shortcuts.js.
//

import Combine
import Foundation

// MARK: - Model

/// A key combination. `code` is a KeyboardEvent.code ("Tab", "KeyQ", "Digit1", …).
struct Shortcut: Codable, Equatable {
    var ctrl = false
    var alt = false
    var shift = false
    var meta = false
    var code: String

    static let defaultNext = Shortcut(ctrl: true, code: "Tab")
    static let defaultPrev = Shortcut(ctrl: true, shift: true, code: "Tab")
}

struct ShortcutPair: Codable, Equatable {
    var next: Shortcut
    var prev: Shortcut

    static let defaults = ShortcutPair(next: .defaultNext, prev: .defaultPrev)
}

struct TabSwitcherSettings: Codable, Equatable {
    var overlay = true
    var previews = true
    var maxItems = 8
    /// Draw the switcher in a window of this app (above Safari) instead of inside the page.
    var panel = true
    var shortcuts = ShortcutPair.defaults

    static let maxItemsRange = 4...12

    init() {}

    // Tolerant decoding: anything missing or invalid falls back to its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overlay = (try? c.decode(Bool.self, forKey: .overlay)) ?? true
        previews = (try? c.decode(Bool.self, forKey: .previews)) ?? true
        panel = (try? c.decode(Bool.self, forKey: .panel)) ?? true
        let items = (try? c.decode(Int.self, forKey: .maxItems)) ?? 8
        maxItems = Self.maxItemsRange.contains(items) ? items : 8
        var pair = (try? c.decode(ShortcutPair.self, forKey: .shortcuts)) ?? .defaults
        // ⌃Q stood in for ⌃Tab while Safari's own commands handled the shortcuts (they
        // can't use ⌃Tab). The app claims ⌃Tab now, so move it back.
        if pair.next == Shortcut(ctrl: true, code: "KeyQ") { pair.next = .defaultNext }
        shortcuts = ShortcutRules.pairProblem(pair.next, pair.prev) == nil ? pair : .defaults
    }
}

extension TabSwitcherSettings {
    /// Why an edit from the extension's settings popover was refused.
    struct EditError: Error, Equatable {
        let message: String
    }

    /// These settings with `patch` applied: only the keys it has, each checked strictly (no
    /// silent fallback to a default, unlike decoding). Used by the extension's native handler
    /// for `settings:set`, so the popover can't save what the app would refuse.
    func applying(_ patch: [String: Any]) throws -> TabSwitcherSettings {
        var next = self
        for (key, value) in patch {
            switch key {
            case "overlay", "previews", "panel":
                guard let flag = value as? Bool, CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() else {
                    throw EditError(message: "\(key) must be true or false.")
                }
                if key == "overlay" { next.overlay = flag } else if key == "previews" { next.previews = flag } else { next.panel = flag }
            case "maxItems":
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue == Double(number.intValue),
                      Self.maxItemsRange.contains(number.intValue) else {
                    throw EditError(message: "Tabs shown must be \(Self.maxItemsRange.lowerBound) to \(Self.maxItemsRange.upperBound).")
                }
                next.maxItems = number.intValue
            case "shortcuts":
                guard let pair = value as? [String: Any],
                      let nextKey = Self.shortcut(pair["next"]), let prevKey = Self.shortcut(pair["prev"]) else {
                    throw EditError(message: "Each shortcut needs Control, Option or Command, plus a key.")
                }
                if let problem = ShortcutRules.pairProblem(nextKey, prevKey) { throw EditError(message: problem) }
                next.shortcuts = ShortcutPair(next: nextKey, prev: prevKey)
            default:
                throw EditError(message: "Unknown setting \(key).")
            }
        }
        return next
    }

    private static func shortcut(_ raw: Any?) -> Shortcut? {
        guard let raw = raw as? [String: Any], let code = raw["code"] as? String else { return nil }
        let flag = { (k: String) in (raw[k] as? Bool) ?? false }
        return Shortcut(ctrl: flag("ctrl"), alt: flag("alt"), shift: flag("shift"), meta: flag("meta"), code: code)
    }
}

extension Notification.Name {
    /// The app should forget the tab snapshots it holds ("Clear…", or the panel turned off).
    static let panelSnapshotsForget = Notification.Name("TabSwitcherPanelSnapshotsForget")
    /// The settings in the App Group were changed outside this app (the extension's popover).
    /// The shortcut agent claims the new shortcuts; an open settings window shows the new values.
    static let sharedSettingsChanged = Notification.Name("TabSwitcherSharedSettingsChanged")
}

// MARK: - Changes from the extension

/// The extension's native handler writes settings from Safari's toolbar popover, and tells the
/// app with a Darwin notification (no payload; both sides then read the App Group). Names are
/// prefixed with the App Group so another copy of the app can't hear them.
enum SharedSettingsSignal {
    /// Settings were saved.
    static let changedSuffix = ".settingsChanged"
    /// "Clear…" was used, or the panel was turned off: forget the tab snapshots.
    static let forgetSuffix = ".forgetSnapshots"

    static var group: String? {
        Bundle.main.object(forInfoDictionaryKey: "TabSwitcherAppGroup") as? String
    }

    /// Called by the extension's native handler.
    static func post(_ suffix: String) {
        guard let group else { return }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName((group + suffix) as CFString), nil, nil, true)
    }
}

/// In the app: turns the extension's Darwin notifications into `.sharedSettingsChanged` and
/// `.panelSnapshotsForget` on the main thread. Start once, at launch.
final class SharedSettingsListener {
    static let shared = SharedSettingsListener()
    private var started = false

    func start() {
        guard !started, let group = SharedSettingsSignal.group else { return }
        started = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let me = Unmanaged.passUnretained(self).toOpaque()
        for suffix in [SharedSettingsSignal.changedSuffix, SharedSettingsSignal.forgetSuffix] {
            CFNotificationCenterAddObserver(center, me, { _, _, name, _, _ in
                let forget = (name?.rawValue as String?)?.hasSuffix(SharedSettingsSignal.forgetSuffix) == true
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: forget ? .panelSnapshotsForget : .sharedSettingsChanged, object: nil)
                }
            }, (group + suffix) as CFString, nil, .deliverImmediately)
        }
    }
}

// MARK: - Store

/// Loads and saves the settings in the shared App Group. Every change is saved at once.
@MainActor
final class SettingsStore: ObservableObject {
    static let settingsKey = "settings"
    static let clearTokenKey = "clearToken"

    @Published var settings: TabSwitcherSettings {
        didSet {
            guard settings != oldValue, !reloading else { return }
            save()
            // Turning the panel off forgets what it was going to show.
            if oldValue.panel && !settings.panel {
                NotificationCenter.default.post(name: .panelSnapshotsForget, object: nil)
            }
        }
    }

    private let defaults: UserDefaults?

    init() {
        let group = Bundle.main.object(forInfoDictionaryKey: "TabSwitcherAppGroup") as? String
        defaults = group.flatMap { UserDefaults(suiteName: $0) }
        if let data = defaults?.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(TabSwitcherSettings.self, from: data) {
            settings = saved
            save() // keeps any correction made while decoding
        } else {
            settings = TabSwitcherSettings()
            save()
        }
        changeObserver = NotificationCenter.default.addObserver(
            forName: .sharedSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    private var changeObserver: NSObjectProtocol?
    /// True while showing values saved elsewhere: they are already saved, and the handler
    /// already told the app about a panel turned off.
    private var reloading = false

    /// Show what the extension's popover saved.
    func reload() {
        guard let data = defaults?.data(forKey: Self.settingsKey),
              let saved = try? JSONDecoder().decode(TabSwitcherSettings.self, from: data),
              saved != settings else { return }
        reloading = true
        settings = saved
        reloading = false
    }

    /// False when the shared App Group is unavailable (a build signed without a team).
    var isShared: Bool { defaults != nil }

    private func save() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults?.set(data, forKey: Self.settingsKey)
    }

    /// Ask the extension to delete previews, site icons and recent-tab history. It does so
    /// the next time Safari becomes active (a new token is the request).
    func requestClear() {
        defaults?.set(UUID().uuidString, forKey: Self.clearTokenKey)
        NotificationCenter.default.post(name: .panelSnapshotsForget, object: nil)
    }
}

// MARK: - Shortcut rules (same as extension/core/shortcuts.js)

enum ShortcutRules {
    /// Keys a shortcut may end on. Escape (cancel) and the arrows (move) are reserved.
    private static let allowedCode = try! NSRegularExpression(
        pattern: "^(Key[A-Z]|Digit[0-9]|F([1-9]|1[0-9])|Tab|Space|Enter|Backquote|Minus|Equal|BracketLeft|BracketRight|Backslash|Semicolon|Quote|Comma|Period|Slash)$")

    static func isUsable(_ s: Shortcut) -> Bool {
        let range = NSRange(s.code.startIndex..., in: s.code)
        return allowedCode.firstMatch(in: s.code, range: range) != nil && (s.ctrl || s.alt || s.meta)
    }

    /// Why the pair can't be used, or nil when it can.
    static func pairProblem(_ next: Shortcut, _ prev: Shortcut) -> String? {
        if !isUsable(next) || !isUsable(prev) { return "Each shortcut needs Control, Option or Command, plus a key." }
        if next == prev { return "Next and previous can’t be the same shortcut." }
        let sharesHold = (next.ctrl && prev.ctrl) || (next.alt && prev.alt) || (next.meta && prev.meta)
        if !sharesHold { return "Both shortcuts need to share Control, Option or Command, so you can hold it while browsing." }
        return nil
    }

    private static let keyLabels: [String: String] = [
        "Tab": "⇥", "Space": "Space", "Enter": "↩", "Backquote": "`", "Minus": "-", "Equal": "=",
        "BracketLeft": "[", "BracketRight": "]", "Backslash": "\\", "Semicolon": ";", "Quote": "'",
        "Comma": ",", "Period": ".", "Slash": "/",
    ]

    /// As menus write it: "⌃⇧⇥".
    static func display(_ s: Shortcut) -> String {
        var out = ""
        if s.ctrl { out += "⌃" }
        if s.alt { out += "⌥" }
        if s.shift { out += "⇧" }
        if s.meta { out += "⌘" }
        return out + keyLabel(s.code)
    }

    /// For VoiceOver: "Control Shift Tab".
    static func spoken(_ s: Shortcut) -> String {
        var parts: [String] = []
        if s.ctrl { parts.append("Control") }
        if s.alt { parts.append("Option") }
        if s.shift { parts.append("Shift") }
        if s.meta { parts.append("Command") }
        parts.append(["Tab": "Tab", "Enter": "Return", "Space": "Space"][s.code] ?? keyLabel(s.code))
        return parts.joined(separator: " ")
    }

    private static func keyLabel(_ code: String) -> String {
        if let label = keyLabels[code] { return label }
        if code.hasPrefix("Key") { return String(code.dropFirst(3)) }
        if code.hasPrefix("Digit") { return String(code.dropFirst(5)) }
        return code
    }

    /// KeyboardEvent.code for a macOS virtual key code (physical key position, ANSI layout).
    static func code(forKeyCode keyCode: UInt16) -> String? {
        keyCodes[keyCode]
    }

    /// The macOS virtual key code for a KeyboardEvent.code (used to claim the shortcut).
    static func keyCode(forCode code: String) -> UInt16? {
        keyCodes.first { $0.value == code }?.key
    }

    private static let keyCodes: [UInt16: String] = {
        var map: [UInt16: String] = [
            48: "Tab", 49: "Space", 36: "Enter", 50: "Backquote", 27: "Minus", 24: "Equal",
            33: "BracketLeft", 30: "BracketRight", 42: "Backslash", 41: "Semicolon", 39: "Quote",
            43: "Comma", 47: "Period", 44: "Slash", 53: "Escape",
        ]
        let letters: [(UInt16, String)] = [
            (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"),
            (38, "J"), (40, "K"), (37, "L"), (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"),
            (15, "R"), (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"), (16, "Y"), (6, "Z"),
        ]
        for (k, l) in letters { map[k] = "Key" + l }
        let digits: [(UInt16, String)] = [
            (29, "0"), (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"),
        ]
        for (k, d) in digits { map[k] = "Digit" + d }
        let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80]
        for (i, k) in functionKeys.enumerated() { map[k] = "F\(i + 1)" }
        return map
    }()
}
