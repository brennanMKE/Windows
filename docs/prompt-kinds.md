# Prompts of macOS: windows and log lines

What macOS shows and logs while a prompt waits for an answer. Everything here was observed in a test VM and is recorded in [`Tests/WindowKitTests/PromptSamples`](../Tests/WindowKitTests/PromptSamples), one folder per case. `scripts/record-samples.sh` records them again.

| | |
|---|---|
| macOS | 26.6.2 (25G83), the only version tested |
| System Integrity Protection | on, except for the screen recording reminder |
| Screen | 1024 × 768 points, one display |
| Language | English |
| Every prompt was | refused, except for the reminder. Allowing was never tried |

## In short

- **The window tells that a prompt is up, but often not which one.** `UserNotificationCenter` draws eight of the kinds below, and also ordinary alerts, all alike.
- **The log tells which kind and which program**, but not reliably that the prompt is on the screen: a second request is logged while it still waits behind the first.
- So use the window for whether, and the log for what. Without a matching log line, report "a prompt or an alert", not a kind.
- **Locked screen:** prompts keep their windows, and new ones get windows too. The window list and the log both still work. Accessibility does not.
- **A prompt has ended when its window ID has left the window list.** That holds behind a locked screen too. Nearly every kind also logs a line, which says how. Accessibility logs none.

## Windows

Sizes are in points. "Locked" is the size when the prompt was raised behind a locked screen. A prompt that was up before the lock keeps its size.

| Kind | Owner | Layer | Title | Size | Locked | Sample |
|---|---|---|---|---|---|---|
| Documents folder | `UserNotificationCenter` | 8 | empty | 260 × 234 | 4 × 4 | `documents` |
| Desktop folder | `UserNotificationCenter` | 8 | empty | 260 × 234 | 4 × 4 | `desktop` |
| Desktop folder, for a command-line tool | `UserNotificationCenter` | 8 | empty | 260 × 208 | 4 × 2 | `desktop-by-ls` |
| Contacts | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `contacts` |
| Calendar | `UserNotificationCenter` | 8 | empty | 260 × 252 | 4 × 4 | `calendar` |
| Camera | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `camera` |
| Microphone | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `microphone` |
| Apple Events | `UserNotificationCenter` | 8 | empty | 260 × 298 | 4 × 4 | `apple-events` |
| Local Network | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `local-network` |
| Screen recording reminder | `UserNotificationCenter` | 8 | empty | 260 × 348 | not tested | `screen-recording-reminder` |
| Accessibility | `universalAccessAuthWarn` | 0 | `Accessibility Access` | 461 × 181 | 453 × 179 | `accessibility` |
| Keychain item | `SecurityAgent` | 1000 | empty | 434 × 202 | the same | `keychain` |
| Administrator password | `SecurityAgent` | 1000 | `Untitled` | 260 × 328 | the same | `admin-password` |
| Gatekeeper, first start | `CoreServicesUIAgent` | 8 | empty | 260 × 246 | 4 × 4 | `gatekeeper-first-open` |
| Gatekeeper, blocked | `CoreServicesUIAgent` | 8 | empty | 260 × 300 | 4 × 4 | `gatekeeper-blocked`, `gatekeeper-blocked-again` |
| Gatekeeper, damaged | `CoreServicesUIAgent` | 8 | empty | 260 × 280 | 4 × 4 | `gatekeeper-damaged` |

Most of these heights depend on the text, which includes the app's name and its own explanation. Do not tell kinds apart by them. A lower limit on the size would miss prompts behind a locked screen.

| Owner | Bundle ID |
|---|---|
| `UserNotificationCenter` | `com.apple.UserNotificationCenter` |
| `universalAccessAuthWarn` | `com.apple.accessibility.universalAccessAuthWarn` |
| `SecurityAgent` | `com.apple.SecurityAgent` |
| `CoreServicesUIAgent` | `com.apple.coreservices.uiagent` |

Titles need the Screen Recording permission. Without it they are empty, and the owner, layer and size are left. That was not recorded: the VM has the permission.

### Windows that are not prompts

| Case | Owner | Layer | Size | Sample |
|---|---|---|---|---|
| Alert from a program without a window (`CFUserNotificationDisplayAlert`) | **`UserNotificationCenter`** | **8** | **260 × 202** | `control-system-alert` |
| Gatekeeper's "Verifying…" progress, about four seconds after a large app (4 GB) is opened, but not every time. It can stay while the dialog is up | `CoreServicesUIAgent` | 3 | 400 × 70 | `control-gatekeeper-verifying` |
| Alert from an app (`osascript`) | the app | 8 | 278 × 216 | `control-app-alert` |
| Notification banner | `Notification Center` | 21 | the whole screen | `control-notification-banner` |
| Desktop | | | | `control-desktop`, unlocked and locked |
| `SecurityAgent` running after a prompt | no window | | | `control-security-agent-without-window` |

The first case cannot be told from a privacy prompt by its window. Only the missing log line shows the difference.

### What PromptKit makes of a window

`Prompt.prompts(in:)` in `Sources/PromptKit` goes by the owner, and leaves out layer 3 of `CoreServicesUIAgent`. It ignores size and title.

| Owner | Kind from the window alone | Confidence |
|---|---|---|
| `UserNotificationCenter` | `privacy` | `possible`, because an ordinary alert has the same window |
| `CoreServicesUIAgent` | `gatekeeper` | `possible`, because it draws other windows too |
| `SecurityAgent` | `keychain-or-password` | `certain` |
| `universalAccessAuthWarn` | `accessibility` | `certain` |

The confidence says whether the window is a prompt at all. How much is known about the prompt is in its kind. `privacy` with `possible` therefore means "a prompt or an alert", and a reader can treat it with less urgency.

## Log lines

Read them with `log show --info` or `log stream --level info`: the lines marked Info are missing otherwise. In the table, `N` is the number or ID that connects the start with the end.

| Kind | Process | While the prompt is up | When it ends |
|---|---|---|---|
| Folders, Contacts, Calendar, Camera, Microphone | `tccd` | `AUTHREQ_PROMPTING: msgID=N, service=kTCCService…, subject=Sub:{…}` | `AUTHREQ_RESULT: msgID=N, authValue=…, authReason=…` |
| Apple Events | `tccd` | `REQUEST: … function=TCCAccessRequestIndirect, msgID=N`, then on the same thread `Prompting for access to indirect object Finder by PromptLab` | `REPLY: … function=TCCAccessRequestIndirect, msgID=N` |
| Local Network | `nehelper` | `Local network preference not yet set, prompting for PromptLab (co.sstools.PromptLab)` (Info) | `User responded with local network: 0` (Info). It names no app |
| | `mDNSResponder` | `Local network alert for (co.sstools.PromptLab) query(…)` (Info) | `Local network alert policy status 'denied' for (co.sstools.PromptLab)` (Info) |
| Accessibility | | nothing that says so, see below | nothing |
| Keychain item | `securityd` | `displaying keychain prompt for /…/PromptLab.app(PID)` | `user did not approve 'allow' for /…/PromptLab.app(PID)` |
| Administrator password | `authd` | `Process /…/PromptLab.app (PID …) evaluates 1 rights with flags … (engine N, …)` (Info) with the rights on lines of their own, then `engine N: running mechanism builtin:authenticate (1 of 3)` | `Evaluate cancelled or failed -60006 (engine N)` and `Failed to authorize right 'system.privilege.admin' by client '…'` |
| Gatekeeper | `syspolicyd` | `present prompt: … type=T, op.ident=N, …` (Info), then on the same thread `Prompt shown (…), waiting for response: PST: … (id: …), (bundle_id: …)` | `handle prompt response=…, op.ident=N, …` (Info) |
| Screen recording reminder | | not looked for | not looked for |

The services in `tccd`'s line are `kTCCServiceSystemPolicyDocumentsFolder`, `kTCCServiceSystemPolicyDesktopFolder`, `kTCCServiceAddressBook` (Contacts), `kTCCServiceCalendar`, `kTCCServiceCamera` and `kTCCServiceMicrophone`.

Gatekeeper's type is `QuarantineFirstOpen`, `NotDeveloperID` (blocked) or `BundleIntegrity` (damaged). An app without any signature gave `WeakSignature`; that was seen by hand and is not a sample.

### How it ended

| | Refused | The drawing program was killed | Answered without a prompt |
|---|---|---|---|
| `tccd` | `authReason=2` | `authReason=13` | `authReason=5` or `0`, without `AUTHREQ_PROMPTING` |
| `securityd` | `CSSM Exception: 225` | `MacOS error: -60008` | |
| `authd` | `-60006` | `-60008` | `Succeeded authorizing right`, or `Fatal: interaction not allowed` |
| `syspolicyd` | `response=Cancel` or `Acknowledge` | `response=Error` | |

### Lines that look like a prompt and are not

- `AUTHREQ_RESULT` and `AUTHREQ_ATTRIBUTION` come with every check, many per second at times. Sample: `control-privacy-answered-silently`.
- `Process … evaluates 1 rights` comes also when root is granted the right or no interaction is allowed. Only `running mechanism builtin:authenticate` means a prompt. Sample: `control-administrator-answered-silently`.
- `GK eval - was allowed: 0, show prompt: 1` comes without any dialog.
- **A second request is logged before it is shown.** `tccd` shows one privacy prompt at a time. The next one logs `AUTHREQ_PROMPTING` at once, waits, and logs it again with the same `msgID` when it appears. Sample: `two-at-once`. So of two open requests, the one on the screen is the older. Three or more were not tried.
- For Accessibility, `Handling access request to kTCCServiceAccessibility` and `Service kTCCServiceAccessibility does not allow prompting` name the app, but come with every check that finds no permission, with or without a prompt. They can suggest a name for a window that is up. They prove nothing alone.

## Which program is named

| Kind | Named in the log | Watch out |
|---|---|---|
| Privacy | bundle ID or path in `Sub:{…}`, and `identifier=` and `pid=` in `Resp:{…}` | It is the responsible program, not the one that made the request. In `desktop-by-ls`, `ls` opened the folder and the line names the program that started it. |
| Apple Events | the names of both apps, without IDs | |
| Local Network | name and bundle ID | |
| Keychain | path of the app and PID | `<private>` was not seen here, but the log can hide paths |
| Administrator password | path and PID, for the client and the creator | |
| Gatekeeper | `id` and `bundle_id` of the app | From the second start on, one or both are `(null)`. The path is a hash. `CoreServicesUIAgent` still logs `LAUNCH: Successful launched … pid=… BUNDLE_ID (quarantined)`. The app's name in the dialog is the file's name, which is not logged. |

## Locked screen

- `CGSSessionScreenIsLocked` is set in the session, and `loginwindow` adds windows with the layers 2004 and 2001.
- When the display is turned off, within a minute, a window titled `Display 1 Shield` follows, with the layer 2147483646. **Its owner is `Window Server`.**
- `loginwindow` has those two windows only while the screen is locked. They were there 0.3 seconds after the lock, and gone after an unlock. Its log-out dialog has the layer 1000.
- Prompts stay in the on-screen list: the five of `locked/raised-before` keep window ID, size and layer. The Dock's window leaves it. What the windows of ordinary apps do is not recorded, because no app was open.
- A prompt raised behind the lock gets its window and its log lines as usual. Windows of `UserNotificationCenter` and `CoreServicesUIAgent` stay tiny, as the table shows.
- Accessibility returns the application itself instead of its windows, so the text and the buttons cannot be read and nothing can be refused.
- These samples were ended by killing the programs that draw prompts, as `endedBy` says. Unlocking was not tried, because it needs a password.

## Dismissal and reset

| Kind | Refused with | To get the prompt again |
|---|---|---|
| Privacy, Apple Events | Don’t Allow | `tccutil reset SERVICE BUNDLE_ID` |
| Local Network | Don’t Allow | a new clone; `tccutil` does not cover it |
| Accessibility | Deny | nothing, it comes with each request; its process keeps running after it |
| Keychain item | Deny | nothing |
| Administrator password | Cancel | nothing |
| Gatekeeper | Cancel or Done | nothing, it comes with each start until someone chooses Open |
| Screen recording reminder | was allowed, because the tests need it | not tried |

## Not tested

| | Why |
|---|---|
| Removable Volumes | It never prompted in the VM. A disk image does not count, and Tart offers no USB storage. See [0016](../issues/0016.md). |
| macOS 27 and versions before 26 | There is no image. The log lines are not documented by Apple and can change with any update. |
| Allowing, or entering a password | Not needed to detect a prompt, and passwords are never entered. How the log says "allowed" is not recorded. |
| Unlocking with a prompt up | Needs a password. |
| Reminder behind a locked screen | It comes once in a clone, before the lock is possible: answering it is part of setting the clone up. |
| Other privacy kinds, such as Photos, Reminders, Bluetooth, Downloads folder | PromptLab has no request for them. |
| Screen Recording's own first request | The image has already granted it to the program that needs it. |
| Gatekeeper for disk images, installer packages and command-line tools | Not tried. |
| More than one display, another language | The VM has one display and is in English. |
