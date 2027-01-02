# What promptwatch writes

The reference for the output of `promptwatch`, format version 1. It began as the draft in [issue 0024](../issues/0024.md), agreed with its first readers, Belfry and Batty. Three files of made-up events are there for testing a reader: [sample-events.jsonl](../issues/0024/sample-events.jsonl), [sample-events-confidence.jsonl](../issues/0024/sample-events-confidence.jsonl) and [sample-events-sessions.jsonl](../issues/0026/sample-events-sessions.jsonl). The last one has a session that goes behind and comes back, and then the login window. One run would not give both, but each part is in the order that `promptwatch` writes. [sample-events-kinds.jsonl](../issues/0040/sample-events-kinds.jsonl) is from a real run: Screen Recording for an app that runs on, and Input Monitoring for one that has ended.

`promptwatch` tells when macOS shows a permission prompt, what it is about and who asks. It only looks. It answers no prompt, needs no permission and raises no prompt. What macOS shows and logs for each kind is in [prompt-kinds.md](prompt-kinds.md).

## Command line

| Command | |
|---|---|
| `promptwatch watch --json` | Runs until it is ended, and writes a line for each event |
| `promptwatch check --json` | Lists the prompts that are open now, and ends |

| Option of `watch` | |
|---|---|
| `--interval SECONDS` | Time between two looks at the windows, from 0.1 to 3600. The default is 1. A prompt that is answered sooner than that can be missed |
| `--on-event PROGRAM` | Runs this program for each event. See [below](#a-program-for-each-event) |

`--json` is required. There is no other format yet.

It needs no environment variables, no home folder and no terminal, but it must run as the user whose screen it looks at, while that user is logged in there. An SSH login of that user will do. [Other sessions](#other-sessions-and-the-login-window) has the details. The windows need no permission. The log, which tells who asks, needs an administrator's account. For other users, prompts have only what the window tells.

### Exit codes

| `check` | |
|---|---|
| 0 | At least one prompt is open. It can be one with the confidence `possible` |
| 1 | None is open |
| 2 | That cannot be told: the windows could not be listed, or no prompt is seen and the screen is locked or shows another session or the login window |
| 64 | Wrong usage |

| `watch` | |
|---|---|
| 0 | Nobody reads its output any more |
| 64 | Wrong usage |
| 74 | Its output could not be written |

Both end on SIGTERM, SIGINT and SIGHUP, with 128 and the signal's number, so 143 for SIGTERM.

`check` takes a moment if no prompt is open. Otherwise it reads the log, which takes a second or two for most prompts, about six for an ordinary alert, and longer on a slow Mac.

### Its processes

`promptwatch` starts `/usr/bin/log` for a second or so when a prompt appears, and never lets it run on. That and the program of `--on-event` stay in its process group. It ends them when it ends by itself, by a signal or because nobody reads. After a SIGKILL it cannot, so send that to the whole group.

## Lines

Each event is one JSON object on a line of its own, in UTF-8 and under 64 KiB. It is written at once. Only events go to stdout, and messages for people go to stderr. The order of the fields means nothing.

- **A field that is missing is unknown.** It never means "none" or "not this app".
- **Ignore what you do not know:** fields, events, and values of `kind`, `permission` and `reason`. Later versions may add some without a new `v`.
- **All names, identifiers and paths are claims** from the log or the running process, not proof.
- Window titles and names of keychain items are never in it.

| Field | In | |
|---|---|---|
| `v` | all | `1` |
| `event` | all | `appeared`, `updated`, `cleared`, `ready` or `blind` |
| `time` | all | When it was noticed: `2026-12-28T20:15:04.120Z`, always UTC with milliseconds |
| `id` | `appeared`, `updated`, `cleared` | [The prompt's ID](#ids) |
| `firstSeen` | `appeared` | When this run first saw the prompt. After a restart that is a later time |
| `kind` | `appeared`, `updated` | [What it is about](#kinds) |
| `confidence` | `appeared`, `updated` | `certain`, or `possible` if it can also be an ordinary alert |
| `permission` | `appeared`, `updated` | macOS's own name for what is asked for |
| `state` | `appeared`, `updated` | `visible`, or `unknown` if it cannot be told whether the prompt is still open |
| `reason` | with the state `unknown`, `blind`, and `ready` if not complete | `screen-locked`, `cannot-list-windows`, `session-not-in-front` or `login-window` |
| `window` | `appeared` | `number`, `ownerPid` and `ownerStart` of the window and the program that draws it |
| `accessing`, `requesting`, `responsible` | `appeared`, `updated` | [Who asks](#processes) |
| `complete` | `ready` | `false` if there can be prompts that are not listed. Missing otherwise |

### Events

- **`appeared`**: a prompt is open. This has all that is known about it. The first one for a prompt often names no program, because the log is read only then.
- **`updated`**: more is known about a prompt, or its state has changed. It has only the fields that changed. A process is always sent whole. With `"state":"visible"`, an earlier `reason` no longer counts.
- **`cleared`**: the prompt was seen to be gone, whatever the answer was. It is never sent only because the screen was locked.
- **`ready`**: every prompt that is open has just been listed as `appeared`. An ID that was not listed is gone, and may get no `cleared`: nobody saw it go. With `"complete":false` that does not hold: unlisted ones may still be open.
- **`blind`**: the windows cannot be listed, so nothing is known until the next `ready`. An empty screen is not `blind`. With the reason `session-not-in-front` or `login-window`, the windows on the screen are now those of another session, and a `ready` with `"complete":false` follows at once.

Everything is listed again, with the same IDs, before each `ready`. That comes at the start, after `blind`, and when an incomplete state ends, which is at the unlock or when the session is in front again. So `appeared` with an ID that you know replaces what you have and is not a new prompt.

**What was listed** is the unbroken run of `appeared` lines right before `ready`. Do not count from the previous `ready`: a prompt can have appeared since then, become `unknown` and be gone.

If one prompt takes the place of another between two looks, `cleared` for the first comes before `appeared` for the second.

### Example

```json
{"v":1,"event":"ready","time":"2026-12-28T21:00:00.000Z"}
{"v":1,"event":"appeared","time":"2026-12-28T21:01:00.000Z","id":"p-a10000000001","firstSeen":"2026-12-28T21:01:00.000Z","kind":"privacy","confidence":"possible","state":"visible","window":{"number":4801,"ownerPid":402,"ownerStart":1798470000000000}}
{"v":1,"event":"updated","time":"2026-12-28T21:01:01.200Z","id":"p-a10000000001","kind":"contacts","confidence":"certain","permission":"kTCCServiceAddressBook","accessing":{"pid":920,"start":1798491660000000,"name":"sample-tool","path":"/usr/local/bin/sample-tool","parents":[{"pid":790,"start":1798488000000000},{"pid":655,"start":1798481000000000}]},"requesting":{"pid":920,"start":1798491660000000,"name":"sample-tool","path":"/usr/local/bin/sample-tool"},"responsible":{"pid":655,"start":1798481000000000,"name":"Example","path":"/Applications/Example.app/Contents/MacOS/Example","identifier":"com.example.host"}}
{"v":1,"event":"cleared","time":"2026-12-28T21:01:30.000Z","id":"p-a10000000001"}
```

### Kinds

| `kind` | `permission` |
|---|---|
| `folder` | `kTCCServiceSystemPolicyDesktopFolder`, `…DocumentsFolder` or `…DownloadsFolder` |
| `removable-volumes` | `kTCCServiceSystemPolicyRemovableVolumes` |
| `contacts`, `calendar`, `camera`, `microphone` | `kTCCServiceAddressBook`, `kTCCServiceCalendar`, … |
| `automation` | `kTCCServiceAppleEvents` |
| `accessibility` | `kTCCServiceAccessibility` |
| `screen-recording` | `kTCCServiceScreenCapture`. Since 1.2.0. Only the first request, not the reminder that macOS shows later |
| `input-monitoring` | `kTCCServiceListenEvent`. Since 1.2.0 |
| `local-network` | missing |
| `gatekeeper` | Gatekeeper's type, such as `QuarantineFirstOpen`, `NotDeveloperID` or `BundleIntegrity` |
| `keychain` | missing |
| `password` | the right, such as `system.privilege.admin` |
| `keychain-or-password` | missing: one of the last two, and it is not known which |
| `privacy` | any other service, or missing if the kind is not known |

`privacy` with `possible` means "a privacy prompt or an ordinary alert", because macOS draws both alike. A matching line in the log makes it `certain`, usually about a second later. `gatekeeper` starts as `possible` as well.

`privacy` with `certain` and without `permission` means "a permission prompt, and it is not known which". Accessibility, Screen Recording and Input Monitoring start like this, because macOS draws them in the same window, and an `updated` with the kind follows, usually about a second later. Up to 1.1.1 all three were reported as `accessibility`, at once and as `certain`.

If the log is late, the `updated` is late too: the log is read when the window appears and again 1, 4 and 15 seconds later, until it tells the kind. For these three kinds the log does not say when a prompt has ended. So `check`, or a `watch` that has just started, can leave one as `privacy` if there was another of them in the last ten minutes. A `watch` that saw the earlier one end is not affected.

A later version can add kinds. Show a prompt of a kind that you do not know as you show `privacy`, and do not drop it.

### Processes

| Field | |
|---|---|
| `accessing` | The program that wants something. For Gatekeeper, the app that is being opened |
| `requesting` | The program that passed the request on. Often a part of macOS, such as `sandboxd` for folders |
| `responsible` | The app that macOS holds responsible, and names in privacy prompts. For a command, the app that it runs in. Never known for `keychain`, `password` and `gatekeeper` |

| Field of a process | |
|---|---|
| `pid`, `start` | `start` is in microseconds since 1970. Without it the PID proves nothing, because the process had ended or another one has its PID now |
| `name` | Plain text of at most 128 bytes, without control characters |
| `identifier` | The bundle or signing ID, as the log gives it |
| `path` | The program's file |
| `parents` | Only for `accessing`: `pid` and `start` of each parent, from the nearest up to, but not including, launchd. At most 64 |
| `parentsComplete` | `false` if `parents` stopped early. Missing otherwise |

### IDs

An ID is 1 to 64 characters of `A-Z a-z 0-9 - _`. It stays the same when `promptwatch` restarts, is the same for `watch` and `check`, and is never used again.

It is `p-` and the first 12 hexadecimal digits of the SHA-256 of this text, with the numbers in decimal:

```
<kern.bootsessionuuid>/<window.ownerPid>/<window.ownerStart>/<window.number>
```

`4F2C5C1E-8E0B-4C53-9A67-0D3E5B1C7A21/402/1798470000000000/4711` gives `p-c8482d8d3f01`. Do not rely on the recipe, except to check an ID.

**Only prompts with a window are reported.** In every state that was tested, locked ones included, each prompt that was up had one. A request that is only in the log waits behind another prompt and is not on the screen. It appears when its turn comes. So an ID never has to be made from anything else.

## Locked screen

On macOS 26, prompts stay in the window list when the screen locks or the display is turned off, and new ones are seen, named and cleared as usual. So a lock alone writes no line. Other versions may hide them. On macOS 27.0, only `check` was run, once and without a prompt. That is why:

- A prompt that leaves the list because of the lock becomes `updated` with `"state":"unknown","reason":"screen-locked"`, and not `cleared`. [prompt-kinds.md](prompt-kinds.md#what-promptkit-concludes) has the exact rule.
- A `ready` that is written while the screen is locked has `"complete":false,"reason":"screen-locked"`.
- At the unlock everything is listed again, and then comes a `ready` without `complete`. If a prompt is still missing then, that takes up to 10 seconds, in case its window comes back.

The screen saver counts as a lock if macOS says so, and so does a display that sleeps.

## Other sessions and the login window

With fast user switching, several users are logged in and the screen shows one of their sessions. Each session has windows of its own, and `promptwatch` sees only those of one session. Tested on macOS 26.6.2:

| `promptwatch` runs | While | It sees | `check` without a prompt |
|---|---|---|---|
| in a user's session, or over SSH as that user | the session is in front | all prompts of that session | 1 |
| the same | another session or the login window is in front | the prompts of its own session, not those on the screen | 2, `session-not-in-front` |
| over SSH as a user who is not logged in on the screen, also with `sudo` | always, also if nobody is logged in | nothing | 2, `blind` with `cannot-list-windows` |
| as a daemon that launchd starts outside of any session, of root or of another account | a user's session is in front | all prompts of that session | 1 |
| the same | the login window is in front, whether anyone is logged in or not | nothing | 2, `login-window` |
| the same, started before the switch | another session is in front | nothing, until its first session is in front again | `watch` writes `blind` with `cannot-list-windows` |

- **When its session goes behind,** `watch` writes `blind` with the reason `session-not-in-front`, lists its own prompts that are still open, and writes `ready` with `"complete":false` and the same reason. It goes on to tell of its own prompts. When the session is in front again, everything is listed once more, and then comes a `ready` without `complete`.
- **In a session behind, macOS answers privacy requests itself,** with a refusal. That was tried for the camera, contacts and the Desktop folder. One that was open gets a `cleared` at the switch. Passwords, keychain items and Accessibility wait on, and are `visible`, although nobody can see them until the session is back.
- **`complete` is about one session.** Without `"complete":false`, no prompt is missing of the session on the screen. A prompt that waits in a session behind it is not reported, and nothing says so. To cover each user, run it once for each.
- A user's session behind the login window counts as behind, not as `login-window`.
- **While two or more users are logged in, a prompt has names only if the log tells that the request is of its session.** It does so for all kinds but Local Network, which then stays `privacy` with `possible`, for as long as it is up.

## A program for each event

`--on-event /path/to/program` starts that program for every event, `ready` and `blind` included.

- It gets the event's line as its standard input, and **no arguments**. No shell is involved, so no name in an event can turn into a command. Treat what you read as text from strangers all the same.
- The runs come one after the other, in the order of the events. A slow program delays only itself. After 30 seconds it is ended, and while 100 events wait, further ones are left out. Both are noted on stderr.
- It has the environment of `promptwatch`, and what it prints goes to stderr.
- It should not do anything that raises a prompt itself.

```sh
#!/bin/sh
# Notify when a prompt appears.
line=$(cat)
[ "$(printf '%s' "$line" | jq -r .event)" = appeared ] || exit 0
printf '%s' "$line" | jq -r '"A prompt is waiting: " + .kind' | /usr/local/bin/notify
```
