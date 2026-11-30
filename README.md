# Tab Switcher

A Safari extension for macOS that switches tabs in most-recently-used order.

- **Flip back:** press **⌃Tab** to go to the tab you used before this one. Press it again to come back.
- **Browse recent tabs:** hold **⌃** and keep tapping **Tab**. A switcher on the page walks down your recent tabs; **⌃⇧Tab** walks back up. Let go of Control to switch, or press Esc to stay put.
- The shortcuts work anywhere in Safari, including the address bar and the Start Page.
- Recent-tab order is kept per window. The shortcut acts on the window in front.

Requires macOS 14 or later and Safari 17 or later.

## Install

### With Homebrew

If you already use [Homebrew](https://brew.sh), paste this into Terminal:

```sh
brew tap victor-codes/tap
brew trust victor-codes/tap
brew install --cask tab-switcher
```

`brew upgrade --cask tab-switcher` gets new versions. Then [turn it on in Safari](#turn-it-on-in-safari).

### Download it yourself

Tab Switcher isn't checked by Apple yet, so macOS will block it twice before it opens. This is expected, and you only need to do it once.

1. Download **TabSwitcher.dmg** from the [latest release](https://github.com/victor-codes/tab-switcher/releases/latest).
2. Open the downloaded file. macOS blocks it and says it can't be opened. Click **Done**.
   - Open **System Settings** › **Privacy & Security**, scroll down to the bottom and click **Open Anyway**. Confirm with your password or Touch ID.
   - Open the downloaded file again, then drag **Tab Switcher** onto the **Applications** folder.
3. Open **Tab Switcher** from your Applications folder. macOS blocks it again with the same message.
   - Go back to **System Settings** › **Privacy & Security**, scroll down and click **Open Anyway** again.
   - Open Tab Switcher again. This time its window opens.
4. If Safari is open, quit it with **⌘Q** (closing the window isn't enough) and open it again.

### Turn it on in Safari

1. **Allow unsigned extensions.** Safari only runs extensions that aren't from the App Store when this is on.
   - In Safari, open **Safari** › **Settings** › **Advanced** and turn on **Show features for web developers**.
   - Click the new **Developer** tab and turn on **Allow unsigned extensions**. Safari asks for your password.
   - Safari turns this off every time it quits. If ⌃Tab stops working after you restart Safari or your Mac, turn it on again.
2. **Turn on Tab Switcher.** Click the **Extensions** tab and tick **Tab Switcher**.
3. **Allow it on all websites.** With Tab Switcher selected, click **Edit Websites…**, find **Other Websites** at the bottom and set it to **Allow**. The switcher draws on the page you're looking at, so it needs this to appear.
4. **Try it:** press **⌃Tab** (Control and Tab) in Safari.

When you're done, close the Tab Switcher window. It keeps running in the background so the shortcuts work: with the window closed it has no Dock or menu bar icon, and it opens by itself when you log in (you can turn that off in System Settings › General › Login Items). Open Tab Switcher again to change its settings. To stop it completely, open it and choose **Quit Completely** (⌥⌘Q).

### Updating

With Homebrew, run `brew upgrade --cask tab-switcher`. Otherwise download the new **TabSwitcher.dmg** and drag it onto the Applications folder again, replacing the old one; macOS may ask you to click **Open Anyway** again.

After updating, quit Safari with **⌘Q**, open it again, and turn **Allow unsigned extensions** back on.

## Releasing

`tools/release.sh <version>` builds the app, packages it as a zip (used by the cask) and a DMG (for direct download), and updates the cask in a [homebrew-tap](https://github.com/victor-codes/homebrew-tap) checkout next to this repo. Add `--publish` to tag the version, create the GitHub release and push the tap. Set `NOTARY_PROFILE` to a `notarytool` keychain profile to sign the app and the DMG with Developer ID and notarize both (needs a paid Apple Developer account).

## Build and run

1. Open `TabSwitcher.xcodeproj` in Xcode 15 or later, or build from the command line:

   ```sh
   xcodebuild -project TabSwitcher.xcodeproj -scheme TabSwitcher -configuration Debug build
   ```

   The project is signed with a free Apple ID "Personal Team" (`DEVELOPMENT_TEAM` in the project). A team is required: the app and the extension share settings through an App Group (`$(TeamIdentifierPrefix)tabswitcher`), and Xcode will not build App Group entitlements without one. To use your own team, change the team in Signing & Capabilities for both targets. Shipping to other people (App Store or notarized download) needs a paid Apple Developer Program membership.
2. Run the **TabSwitcher** scheme from Xcode, or open the built `Tab Switcher.app` (Xcode shows its location under Product › Show Build Folder in Finder). The app is where Tab Switcher is set up and configured.

### Allowing an unsigned extension (local development)

Safari may only load locally built extensions when unsigned extensions are allowed. This setting resets when Safari quits.

1. In Safari, open Settings › Advanced and turn on **Show features for web developers**.
2. In Settings › Developer, turn on **Allow unsigned extensions** (Safari asks for your password).
3. Open the Tab Switcher app once so Safari registers the extension, then turn it on in Settings › Extensions.

## Shortcuts

| Shortcut | Action |
|---|---|
| ⌃Tab | Flip to the previous tab. Hold ⌃ and keep tapping Tab to browse recent tabs. |
| ⌃⇧Tab | Browse the other way (starts at the oldest tab shown). |

**⌃Tab and ⌃⇧Tab can be changed** in the Tab Switcher app, under Keyboard Shortcuts: click a shortcut and press the new keys. Each needs Control, Option or Command, and both need to share the modifier you hold while browsing.

How they work: Safari does not let an extension take Control-Tab, and a web page only sees keys while it has focus. So the Tab Switcher app (`TabSwitcher/ShortcutAgent.swift`) claims the two shortcuts with the system hot key API (`RegisterEventHotKey`), only while Safari is the frontmost app; in every other app ⌃Tab works as usual. Each press goes to the extension with `SFSafariApplication.dispatchMessage`, which the background receives on a port opened with `browser.runtime.connectNative`. It also watches for the held modifier being let go, so the switcher commits even when the page doesn't have focus. This needs no Accessibility permission and works in the App Sandbox. It has to be the app itself: Safari refuses these messages from any other process, including a helper app embedded in it.

If Tab Switcher isn't running, the content script still catches the shortcuts while a page has keyboard focus.

## Settings

The settings are in the Tab Switcher app, and also in a popover from Tab Switcher's button in Safari's toolbar (`extension/popup/`). The app saves each change at once to a shared App Group; the popover saves through the extension's native handler (`settings:set`), which checks each value as the app does, writes the App Group and tells the running app, so a change made in Safari applies at once. The popover shows the shortcuts but opens the app to change them: while Safari is in front the app holds those keys, so the popover never sees them pressed. The extension's native handler (`TabSwitcher Extension/SafariWebExtensionHandler.swift`) returns them to the extension (`extension/core/appsync.js`), which applies them whenever its background starts or a Safari window becomes active, so a change shows up as soon as you switch back to Safari.

- **Show the switcher** (on by default). When off, each tap switches straight away without drawing anything.
- **Show the switcher above Safari** (on by default). The Tab Switcher app draws the switcher in its own floating panel over Safari, so it also appears on the Start Page, error pages, PDFs, the Screen Time limit screen and sites Tab Switcher may not access. When off, or when the app is not running, the switcher is drawn inside the page as before.
- **Show page previews** (on by default). When off, Tab Switcher stops taking previews and deletes the ones it stored.
- **Tabs shown in the switcher:** 4 to 12 (default 8).
- **Keyboard shortcuts:** the next and previous shortcuts (default ⌃Tab and ⌃⇧Tab).
- **Clear…** under Stored Data deletes previews, site icons and recent-tab history. The extension does it the next time Safari becomes active.

## Permissions and why

| Permission | Why |
|---|---|
| `tabs` | Read tab titles, addresses and the active tab to keep the recent-tab order and switch tabs. |
| `storage` | Keep the recent-tab order, previews and your settings in Safari's extension storage on this Mac. |
| `activeTab` | Take a small preview of the tab you are looking at. |
| `alarms` | Wake the extension every 30 seconds so a shortcut press is never lost. Safari unloads an idle extension, and the app's key presses cannot wake it. |
| `nativeMessaging` | Read and save the settings you choose in the Tab Switcher app or the toolbar popover, receive shortcut presses from the app, and pass the recent-tab list to the app so it can draw the switcher above Safari (all on this Mac). |
| Access to all websites | Draw the switcher on the page and notice when you release Control. Without it, Tab Switcher falls back to quick-flip mode (below). |

## Privacy

Nothing leaves your Mac. Tab Switcher makes no network requests and has no analytics; the container app cannot make network connections at all. Recent-tab order, site icons and previews live only in Safari's extension storage on this Mac, and nothing is captured or stored for private windows. To draw the switcher above Safari, the extension passes the recent-tab list (titles, sites, icons and previews; for private windows only titles and sites) to the Tab Switcher app on this Mac, which keeps it in memory only and forgets it when Safari quits.

## Known limits

- **Quick-flip mode** (only when "Show the switcher above Safari" is off or the app is not running). Where the in-page switcher cannot appear, each tap switches straight away, and letting go of Control ends the sequence. This happens on the Start Page, Safari's own pages, PDFs, sites Tab Switcher has not been allowed on, and whenever the page itself does not have keyboard focus (for example while you are typing in the address bar).
- Tabs are switched only within the front window.
- macOS only; no iPhone or iPad version.

## Project layout

```
extension/          Web extension (manifest, background, content script, toolbar popover, icons)
TabSwitcher/            The app: setup and all settings (SwiftUI)
TabSwitcher Extension/  Safari web extension target (handler that reads and saves the shared settings)
tests/              node:test unit tests  (run: node --test tests/)
tools/              Developer tools, not shipped (make-icons.swift regenerates all icons)
```
