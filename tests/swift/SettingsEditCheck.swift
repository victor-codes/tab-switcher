// Checks TabSwitcherSettings.applying (Settings.swift), which the extension's native handler
// uses for the popover's `settings:set`. Not part of `node --test tests/`; run with:
//   swiftc -parse-as-library -o /tmp/settings-edit TabSwitcher/Settings.swift tests/swift/SettingsEditCheck.swift && /tmp/settings-edit
import Foundation

@main
enum SettingsEditCheck {
    static func check(_ c: Bool, _ m: String) { print(c ? "ok  " : "FAIL", m); if !c { exit(1) } }
    static func json(_ s: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: s.data(using: .utf8)!) as! [String: Any] }

    static func main() throws {
        let base = TabSwitcherSettings()
        check((try? base.applying(json(#"{"overlay":false}"#)))?.overlay == false, "bool")
        check((try? base.applying(json(#"{"overlay":1}"#))) == nil, "1 is not a bool")
        check((try? base.applying(json(#"{"maxItems":12}"#)))?.maxItems == 12, "maxItems 12")
        check((try? base.applying(json(#"{"maxItems":13}"#))) == nil, "maxItems 13 refused")
        check((try? base.applying(json(#"{"maxItems":6.5}"#))) == nil, "maxItems 6.5 refused")
        check((try? base.applying(json(#"{"maxItems":true}"#))) == nil, "maxItems true refused")
        check((try? base.applying(json(#"{"bogus":1}"#))) == nil, "unknown key refused")
        let alt = #"{"shortcuts":{"next":{"alt":true,"code":"KeyQ"},"prev":{"alt":true,"shift":true,"code":"KeyQ"}}}"#
        check((try? base.applying(json(alt)))?.shortcuts.next == Shortcut(alt: true, code: "KeyQ"), "alt pair")
        do { _ = try base.applying(json(#"{"shortcuts":{"next":{"ctrl":true,"code":"Tab"},"prev":{"ctrl":true,"code":"Tab"}}}"#)); check(false, "same") }
        catch let e as TabSwitcherSettings.EditError { check(e.message.contains("same"), "same pair message: \(e.message)") }
        let two = try! base.applying(json(#"{"panel":false,"previews":false}"#))
        check(!two.panel && !two.previews && two.overlay, "only given keys change")
        print("all passed")
    }
}
