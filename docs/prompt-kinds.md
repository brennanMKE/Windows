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
- **Locked screen:** prompts keep their windows, and new ones get windows too. The window list and the log both still work. Accessibility does not. Do not count on this for other versions of macOS: see [the rule](#what-promptkit-concludes).
- **Several users:** each session lists only its own windows. In a session that is not in front, macOS refuses privacy requests by itself, while passwords, keychain items and Accessibility wait. See [Other sessions](#other-sessions-and-the-login-window).
- **The login window looks like a password prompt:** `SecurityAgent` draws it.
- **A prompt has ended when its window ID has left the window list.** In the VM that holds behind a locked screen too. Nearly every kind also logs a line, which says how. Accessibility logs none.

## Windows

Sizes are in points. "Locked" is the size when the prompt was raised behind a locked screen whose display was off. With the display on, it has its full size there too (found on 2027-01-01, see [screen-pictures.md](screen-pictures.md)). A prompt that was up before the lock keeps its size.

| Kind | Owner | Layer | Title | Size | Locked | Sample |
|---|---|---|---|---|---|---|
| Documents folder | `UserNotificationCenter` | 8 | empty | 260 × 234 | 4 × 4 | `documents` |
| Desktop folder | `UserNotificationCenter` | 8 | empty | 260 × 234 | 4 × 4 | `desktop` |
| Desktop folder, for a command-line tool | `UserNotificationCenter` | 8 | empty | 260 × 208 | 4 × 2 | `desktop-by-ls` |
| Contacts | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `contacts` |
| Calendar | `UserNotificationCenter` | 8 | empty | 260 × 252 | 4 × 4 | `calendar` |
| Camera | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `camera` |
| Microphone | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `microphone` |
| Automation (Apple Events) | `UserNotificationCenter` | 8 | empty | 260 × 298 | 4 × 4 | `apple-events` |
| Local Network | `UserNotificationCenter` | 8 | empty | 260 × 218 | 4 × 4 | `local-network` |
| Screen recording reminder | `UserNotificationCenter` | 8 | empty | 260 × 348 | not tested | `screen-recording-reminder` |
| Accessibility | `universalAccessAuthWarn` | 0 | `Accessibility Access` | 461 × 181 | 453 × 179 | `accessibility` |
| Screen Recording | `universalAccessAuthWarn` | 0 | `Screen Recording` | 461 × 181 | 453 × 179 | `screen-recording` |
| Input Monitoring | `universalAccessAuthWarn` | 0 | `Keystroke Receiving` | 461 × 181 | 453 × 179 | `input-monitoring` |
| Keychain item | `SecurityAgent` | 1000 | empty | 434 × 202 | the same | `keychain` |
| Administrator password | `SecurityAgent` | 1000 | `Untitled` | 260 × 328 | the same | `admin-password` |
| Gatekeeper, first start | `CoreServicesUIAgent` | 8 | empty | 260 × 246 | 4 × 4 | `gatekeeper-first-open` |
| Gatekeeper, blocked | `CoreServicesUIAgent` | 8 | empty | 260 × 300 | 4 × 4 | `gatekeeper-blocked`, `gatekeeper-blocked-again` |
| Gatekeeper, damaged | `CoreServicesUIAgent` | 8 | empty | 260 × 280 | 4 × 4 | `gatekeeper-damaged` |

Most of these heights depend on the text, which includes the app's name and its own explanation. Do not tell kinds apart by them. A lower limit on the size would miss prompts while the display is off.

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
| `universalAccessAuthWarn` | `privacy` | `certain`, because it drew nothing else in any test. Which of the three kinds it is, only the title and the log tell |

`PromptDetector` then asks the log. A matching line makes the prompt `certain` and gives its kind, permission and processes. Without one, all stays as in the table. The screen recording reminder stays `privacy` and `possible`, because PromptKit does not read its line, which names no program.

The confidence says whether the window is a prompt at all. How much is known about the prompt is in its kind. `privacy` with `possible` therefore means "a prompt or an alert", and a reader can treat it with less urgency.

## Log lines

Read them with `log show --info` or `log stream --level info`: the lines marked Info are missing otherwise. In the table, `N` is the number or ID that connects the start with the end.

| Kind | Process | While the prompt is up | When it ends |
|---|---|---|---|
| Folders, Contacts, Calendar, Camera, Microphone | `tccd` | `AUTHREQ_PROMPTING: msgID=N, service=kTCCService…, subject=Sub:{…}` | `AUTHREQ_RESULT: msgID=N, authValue=…, authReason=…` |
| Apple Events | `tccd` | `REQUEST: … function=TCCAccessRequestIndirect, msgID=N`, then on the same thread `Prompting for access to indirect object Finder by PromptLab` | `REPLY: … function=TCCAccessRequestIndirect, msgID=N` |
| Local Network | `nehelper` | `Local network preference not yet set, prompting for PromptLab (co.sstools.PromptLab)` (Info) | `User responded with local network: 0` (Info). It names no app |
| | `mDNSResponder` | `Local network alert for (co.sstools.PromptLab) query(…)` (Info) | `Local network alert policy status 'denied' for (co.sstools.PromptLab)` (Info) |
| Accessibility | the asking program itself | `… activating connection: mach=true listener=false peer=false name=com.apple.universalaccessAuthWarn` (subsystem `com.apple.xpc`), twice | nothing |
| Screen Recording, Input Monitoring | `tccd` | on one thread: `AUTHREQ_CTX: msgID=N, … service=kTCCServiceScreenCapture` or `…ListenEvent`, `preflight=no`, then `AUTHREQ_ATTRIBUTION: msgID=N`, then `… name=com.apple.universalaccessAuthWarn` as for Accessibility | nothing. `AUTHREQ_RESULT: msgID=N` comes at once, while the prompt stays |
| Keychain item | `securityd` | `displaying keychain prompt for /…/PromptLab.app(PID)` | `user did not approve 'allow' for /…/PromptLab.app(PID)` |
| Administrator password | `authd` | `Process /…/PromptLab.app (PID …) evaluates 1 rights with flags … (engine N, …)` (Info) with the rights on lines of their own, then `engine N: running mechanism builtin:authenticate (1 of 3)` | `Evaluate cancelled or failed -60006 (engine N)` and `Failed to authorize right 'system.privilege.admin' by client '…'` |
| Gatekeeper | `syspolicyd` | `present prompt: … type=T, op.ident=N, …` (Info), then on the same thread `Prompt shown (…), waiting for response: PST: … (id: …), (bundle_id: …)` | `handle prompt response=…, op.ident=N, …` (Info) |
| Screen recording reminder | `replayd` | `+[SCAlert showAlertWithTitle:…]`, half a second before the window. It names neither the program nor the reminder, and whether other alerts log it is not known | not looked for |

| Any privacy prompt that has to wait | `tccd` | `Delaying prompt for …` (Info), on the thread of its `AUTHREQ_PROMPTING` | `AUTHREQ_PROMPTING` again, with the same `msgID`, when its turn comes |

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
- **A second request is logged before it is shown.** `tccd` shows one privacy prompt at a time. The next one logs `AUTHREQ_PROMPTING` at once, waits, and logs it again with the same `msgID` when it appears. Sample: `two-at-once`. So of two open requests, the one on the screen is the older. Three at once behave the same.
- **Automation does not wait in that queue.** Its prompt is up together with one for the camera, in two windows. Sample: `two-on-the-screen`.
- For Accessibility, `Handling access request to kTCCServiceAccessibility` and `Service kTCCServiceAccessibility does not allow prompting` name the app, but come with every check that finds no permission, with or without a prompt. They prove nothing alone. The connection to `com.apple.universalaccessAuthWarn` does: it comes only when a program wants the prompt.

## Which program is named

macOS tells up to three processes apart. They are the same when an app asks for itself. They differ when a command asks that another app started, as in a terminal. The table is for that case: an app, `LabHost`, starts a shell, which starts the command `lab-tool` or `ls`. The samples are those that end in `-by-tool`.

| Kind | Accessing | Requesting | Responsible | The prompt names |
|---|---|---|---|---|
| Folder | the command | `sandboxd` | LabHost | LabHost |
| Contacts, Camera, Microphone | the command (see below) | the command | LabHost | LabHost |
| Calendar | the command | `calaccessd` | LabHost | LabHost |
| Automation | the command | the app to be controlled, here Finder | LabHost | LabHost |
| Accessibility | the command | the command | LabHost | LabHost |
| Keychain item | the command | **not logged** | **not logged** | the command |
| Administrator password | the command | **not logged** | **not logged** | the command |
| Gatekeeper | the app that is opened | **not logged** | **not logged** | the app that is opened |
| Local Network, for an app | not logged | not logged | name and bundle ID, **no PID** | the app |
| Local Network, for a command of another app | **no prompt came**, see below | | | |
| Screen recording reminder | not known | not known | not known | the program |

- For Contacts, Camera and Microphone, `tccd` logs no accessing process, because the requesting one asks for itself. PromptKit gives the same process for both.
- `tccd` leaves out the responsible process when the asking one is responsible for itself. In the samples, `AUTHREQ_PROMPTING` named the asking process in all 17 cases without that role, and the process in that role in the other 10. PromptKit then gives the same process for both.
- **An accessibility request does not wait.** The program can have ended while its prompt stays up. Then its PID, name and path are known, but neither its start time nor its parents.
- The log never says that an accessibility request has ended. A single check that finds two of them and one window names no program. A check that has watched since before the first one is not affected.
- Gatekeeper's app can be a script, like the sample that is blocked. The process is then `/bin/sh`, so PromptKit gives the app's ID and no name.
- For keychain items and passwords, macOS does not say which app started the command. The parents of the accessing process show it, as long as the command runs. An empty responsible process means "not known", and never "no other app".
- **Local Network:** `lab-tool`, started by LabHost, got no prompt in three tries of 45 to 86 seconds, and no refusal either. Neither `nehelper` nor `mDNSResponder` logged anything about it. An app that asks for itself gets the prompt at once. Whether a real terminal behaves the same is not known.
- The names, IDs and paths come from the log or the running process. They are claims, not proof.

A PID in the log can belong to another process by the time that it is looked up. The start time that the kernel gives (`p_starttime`) is by the clock of that moment, and stays when the clock is set. So after a change it does not tell which came first. PromptKit takes the start time and the parents only if the process is known to have started before its request:

| What is compared | Known for |
|---|---|
| `ri_proc_start_abstime` of `proc_pid_rusage` with the log's `machTimestamp`. Neither changes with the clock. The first does not count the time asleep, so after a sleep it is a range | the user's own processes. For others it fails with `EPERM` |
| the start time with the log's time of day, unless the clock was set after the request | all |
| the kernel's number of the process (`PROC_PIDUNIQIDENTIFIERINFO`, not in the public headers) with the numbers of those that started before the request, going by the first row. A process with a lower number than one of these is older | all, also of root and other users |
| for a parent, the number that the child has for it | all |

The number goes up by one with each process, stays after an `exec`, and no other process gets it again until the next start of the Mac. That was so for all processes on macOS 26.6.2 and macOS 27.0, and their order was the order of `ri_proc_start_abstime`.

Where the processes are in the log:

| Kind | Line |
|---|---|
| Folder, Contacts, Calendar, Camera, Microphone | `AUTHREQ_ATTRIBUTION: msgID=N, attribution={responsible={…}, accessing={…}, requesting={…}, }`, just before `AUTHREQ_PROMPTING`, each with identifier, PID and path. It is not logged again for a prompt that had to wait. `AUTHREQ_PROMPTING` has only the responsible process |
| Automation | `AttributionChain: responsible={…}, accessing={…}, requesting={…}` (**Info**), between the request and `Prompting for access …` on the same thread. An earlier such line is about the controlled app. Without it, only the name of the responsible app is left |
| Accessibility | The PID that logs the connection. `AUTHREQ_ATTRIBUTION` with that PID, just before, has the rest |
| Keychain item | path and PID in the line. The longer form of the line goes on with the item's name, which PromptKit does not pass on |
| Administrator password | path and PID in `Process … evaluates` (**Info**). Without it, nothing |
| Local Network | the line itself (**Info**) |
| Gatekeeper | `id` and `bundle_id`. From the second start on, one or both are `(null)`. The path is a hash. `CoreServicesUIAgent` logs the PID in `LAUNCH: Successful launched … pid=… BUNDLE_ID (quarantined)` (**Info**). The name in the dialog is the file's name, which is not logged |

## What reading the log costs

One `log show --info` with PromptKit's predicate, on a busy Mac with macOS 27.0, on 2026-12-28. Two runs each:

| Stretch | Time | CPU time |
|---|---|---|
| 10 s | 1.1 and 2.6 s | 0.5 and 0.7 s |
| 30 s | 1.2 and 1.3 s | 0.6 and 0.7 s |
| 1 min | 1.2 and 1.4 s | 0.7 s |
| 10 min | 3.9 and 4.4 s | 3.3 and 3.6 s |
| 1 h | 22 and 34 s | 21 and 25 s |

- About a second is the price of starting, also when nothing matches. Up to a minute, the stretch hardly matters. After that the cost grows with it.
- These runs came before the predicate began with a list of processes. For 10 minutes, that saved about a sixth: 2.8 instead of 3.3 seconds in one run each. The hour was not measured again.
- Memory was measured with an earlier predicate: at most 59 MB up to 10 minutes, 180 MB for an hour.
- **On that Mac, lines marked Info were gone after three to four minutes.** Others stay longer; Homelab found them gone within a day. So a prompt that is found late can have a kind, but no program or only a part of it.
- Only an administrator can read the log. For another user, `log show` ends with `Operation not permitted`, and prompts keep the kind of their window.

So PromptKit reads only while a window is up that it cannot name yet: 30 seconds back at once, and again after 1, 4 and 15 seconds, the last time 10 minutes back. For a window that was there from the start, it reads one minute and then 10 minutes. After that it stops, because an ordinary alert can stay for days.

Whether a request can belong to a window depends on which came first. PromptKit goes by the log's `machTimestamp` for that, not by the time of day: macOS can set the clock back, by about 20 seconds in the VM, soon after a start.

## Locked screen

- `CGSSessionScreenIsLocked` is set in the session, and `loginwindow` adds windows with the layers 2004 and 2001.
- When the display is turned off, within a minute, a window titled `Display 1 Shield` follows, with the layer 2147483646. **Its owner is `Window Server`.**
- `loginwindow` has those two windows only while the screen is locked. They were there 0.3 seconds after the lock, and gone after an unlock. Its log-out dialog has the layer 1000.
- Prompts stay in the on-screen list: the five of `locked/raised-before` keep window ID, size and layer. So do the windows of ordinary apps, such as TextEdit, also with the display off. Only the Dock's bar leaves the list.
- A prompt raised behind the lock gets its window and its log lines as usual. Windows of `UserNotificationCenter` and `CoreServicesUIAgent` stay tiny, as the table shows, until the display is on.
- Accessibility returns the application itself instead of its windows, so the text and the buttons cannot be read and nothing can be refused.
- These samples were ended by killing the programs that draw prompts, as `endedBy` says.
- **Turning the display off locks the screen at once** in the VM (`pmset displaysleepnow`), with the same signs. The VM asks for no password after sleep, so waking the display (`caffeinate -u`) unlocks it again. A lock by `vm-screen lock` stays, and only a password would end it.

### What PromptKit concludes

On macOS 26.6.2, every kind that can be raised in the VM was seen, named and seen to end behind the lock. So **no kind is known that cannot be checked there**. Other Macs were once seen with a list that held nothing but the lock. On macOS 27.0, one look at one locked Mac found ordinary windows and the desktop still in the list, but no prompt was up then, so it is not known what becomes of one. So a prompt that is missing from a list proves less while the screen is locked:

| A known prompt is no longer in the list, and | Then it is |
|---|---|
| the program that drew it has ended | gone |
| the screen is not locked | gone |
| the screen is locked, and less than 10 seconds ago it was locked or the display went off or on | unknown |
| the screen is locked, and the list holds nothing but the lock (`loginwindow`, `Window Server`) | unknown |
| the screen is locked, and it was still in the list more than 10 seconds after the last such change | gone |

- An unknown prompt becomes visible when its window is back. It is gone if the window is still missing 10 seconds after the unlock.
- In the VM the list changes within a second of the lock. The 10 seconds are a margin for other Macs, not a measurement.
- A new prompt that such a Mac hides from the start is not seen until the unlock. So as long as the screen is locked, PromptKit says that its list may be incomplete (`isComplete`), whether prompts are in it or not.
- **Every prompt that was up in a tested state had a window**, so PromptKit reports only those with a window. A request that is only in the log waits behind another prompt, and gets a window when its turn comes.

### Two signals that are not used

Homelab's `dialog-watch` has two more signs of a waiting prompt. Both were tried in the VM, with SIP on.

| | Camera prompt, unlocked | Camera prompt, locked | No prompt | Permission | Cost |
|---|---|---|---|---|---|
| `sample` of the user's `tccd` shows `CFUserNotificationReceiveResponse` | yes | yes | no | none, also when an app without any grant starts it, and with developer mode off | 1.2 s and 0.15 to 0.2 s of CPU time each, but 7 s and 3 s the first time |
| Number of `sandboxd`'s threads | 2 | 2, and 4 with a folder request waiting | 2 | none | next to nothing |

Neither fills a gap. The first tells that some privacy prompt waits, which the window tells as well and more cheaply, and it does not cover passwords or Gatekeeper. The second did not react to a prompt. The first may be worth another look if a macOS version turns up that hides the windows of prompts.

## Other sessions and the login window

Tested on 2026-12-29 with macOS 26.6.2, by hand: nobody logged in after a start, one user behind the login window, and two users with either one in front. The scenario `promptwatch-sessions` repeats what needs no typing, which is one user's session behind the login window.

### What each process can list

| Process | Session dictionary (`CGSessionCopyCurrentDictionary`) | Windows |
|---|---|---|
| Program or agent in a user's session | `kCGSessionOnConsoleKey` is 1 in front and 0 behind | those of its own session, in front or not |
| SSH login of a user who is also logged in on the screen, with `sudo` too | the same as above | the same as above |
| SSH login of any other user, with `sudo` too | none | **no list** |
| Daemon that launchd starts outside of any session, whatever its account | none | those of the session that is in front when it first asks. While that one is behind, **no list**. If it started at the login window, it follows the user who logs in there |
| Agent of the login window (`LimitLoadToSessionType` `LoginWindow`) | `kCGSessionLoginDoneKey` is 0 | those of the login window |

So nobody sees the windows of two sessions, and a daemon has to be started anew to see another one. For a process without a session dictionary, the console's user (`SCDynamicStoreCopyConsoleUser`) tells what is in front: it is `loginwindow` at the login window.

### The login window

- It is one window of `SecurityAgent` with the layer 0, and the desktop's backstop. Prompts of `SecurityAgent` have the layer 1000.
- **By its owner alone it is a password prompt.** `promptwatch` reported it as one, with `certain`, to a daemon, and once even named a program that waited for a password in a session behind. PromptKit now takes nothing at the login window for a prompt, and says that its list is incomplete.
- With nobody logged in, only a daemon and the login window's agent get a list at all.

### Prompts in a session that is not in front

| | Open at the switch | Asked for behind |
|---|---|---|
| Camera | ended by macOS, as refused, within about two seconds | refused after 0.7 s, once after 10 s |
| Contacts, Desktop folder | not tried | refused after 0.3 to 0.5 s |
| Administrator password | stays, with the same window | gets a window, in the list of its own session |
| Keychain item, Accessibility | not tried | the same |
| Gatekeeper, Automation, Calendar, Microphone, Local Network | not tried | not tried |

- macOS remembers such a refusal, although nobody pressed a button. The app is not asked about again.
- The password prompt was back on the screen, with the same window ID, when its session was in front again.
- The log has the requests of all sessions. The next section has how PromptKit tells them apart.

### Whose request it is

Tested on 2026-12-29 with macOS 26.6.2, by hand in a VM with two users logged in, each asking at the same time. The windows of a prompt belong to a program of macOS that runs as the user of its session. So a request is of that session if the log names the same user:

| Kind | What names the user of the session | Tried with |
|---|---|---|
| Administrator password | `authd`: `Validating session owner anna (502) for system.privilege.admin (engine N)` (Info), before the prompt. It was there for all eight rights tried that led to a prompt | programs of both users, one of root in the other user's session, one that runs as the other user |
| Keychain item | `securityd`: `Retrieved UID 502 for this session`, by the same thread, just after `displaying keychain prompt` | programs of both users, one of root in the other user's session |
| Camera, Contacts, folders and the like | the account of the `tccd` that logs the request, as each user has one. Also `auid=` of the asking process | the user in front: behind, macOS refuses these itself |
| Automation | the account of its `tccd` | the user in front |
| Accessibility | `auid=` of the asking process in the check just before it. The system's `tccd` logs that, as root | programs of both users, one that had ended, one of root |
| Gatekeeper | `syspolicyd`: `present prompt: uid=502` (Info) | the user in front |
| Local Network | **nothing.** `nehelper` logs the app's name and bundle ID only | the user in front |

- **The account of the asking program is no good sign.** `sudo` in a session runs as root, and `sudo -u` as somebody else, yet the prompt is in the session where they were started. `auid` stays that of the session: such a program has `auid=502, euid=0`. All of these signs stay in the log when the program has ended.
- The audit session ID would be as good, but only root may ask for it (`auditon` fails with `EPERM`).
- `responsible=` can be a program of another session, so its `auid` does not count.
- A daemon outside of every session gets no password prompt: `Fatal: interaction not allowed (session has no ui access)`.
- PromptKit gives a prompt nothing of a request that is known to be another user's. If the request has no sign, or the signs differ, it is used only if nobody else was logged in when it was made. The login records (`getutxent`) tell that. The record of a login that has ended has no name any more, but still its time, and an ID that begins with `/` for the screen.
- So with two users logged in, a Local Network prompt is only `privacy` and `possible`. While such a request may be the one of a window, the other prompts of `UserNotificationCenter` that came up at the same time get no name either.
- macOS keeps Info lines for only some minutes. The one of Gatekeeper was gone within eight. With two users, a `promptwatch` that is started later than that names nobody for such a prompt.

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
| Unlocking with a password while a prompt is up | Passwords are never entered. Unlocking by waking the display was tested. |
| Reminder behind a locked screen | It comes once in a clone, before the lock is possible: answering it is part of setting the clone up. |
| Other privacy kinds, such as Photos, Reminders, Bluetooth, Downloads folder | PromptLab has no request for them. |
| Other apps that start commands, such as Terminal | LabHost stands for them. |
| Gatekeeper for disk images, installer packages and command-line tools | Not tried. |
| More than one display, another language | The VM has one display and is in English. |
| Logging out with prompts open, a locked session behind another one, and switching from one user straight to another | Only switches by way of the login window were tried. Going by the code, all three are covered by the rules above. |
| Screen Sharing as another user, which gives that user a session without a screen | Not tried. |
| Other sessions on macOS 27 | There is no image. The two keys of the session dictionary are there and were read once on such a Mac, in front. |
| A Mac that has slept | The VM does not sleep. PromptKit relies on the log's `machTimestamp` counting the time asleep, as its own clock does. On macOS 26 and 27.0 it does: entries are stamped with `mach_continuous_time`, as [a test with a shifted clock](../issues/0036.md) showed on both. |
| A clock that is set after the Mac has slept | Going by the code, a program that started before that can lose its start time and parents, as only a range is known for its start. The kind and the logged name stay. |
| An ordinary alert behind a locked screen, and Gatekeeper's first start and damaged dialogs there with the live detector | The scenarios raise only the blocked dialog there. The other two are covered by recorded samples. |
