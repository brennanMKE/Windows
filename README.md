# Windows

Three macOS command-line tools built from one Swift package:

- **`windows`** — lists visible windows with their window ID, process ID, application name, and bundle identifier.
- **`promptwatch`** — tells when macOS shows a permission prompt, and who asks. See [promptwatch](#promptwatch--permission-prompts).
- **`shotd`** — a screenshot agent that runs inside the user's GUI session, so a window can be captured from another machine over SSH. See [shotd](#shotd--remote-screenshot-agent).

## Features

- Query the macOS window server to list all visible windows
- Display window ID, process ID, bundle identifier, application name, and window title
- Filter by bundle identifier (`--bundle-id`) or app name (`--app-name`)
- Tab-separated output (default) for easy parsing with grep and other CLI tools
- JSON output format with `--json` flag
- One third-party dependency, [swift-argument-parser](https://github.com/apple/swift-argument-parser); everything else is standard macOS APIs
- Fast and minimal resource footprint

## Prerequisites

- macOS 26 or later
- Swift 6.2 or later (Xcode 26 or its command line tools)

Install Xcode command line tools if needed:

```bash
xcode-select --install
```

## Installation

### Homebrew

```bash
brew install brennanMKE/tap/windows-cli
```

This builds and installs `windows` and `promptwatch`, but not `shotd`. If you ran
`install.sh` before, the copies in `~/bin` may come first in your PATH.

### Quick Install

Run the install script to build and install `windows` and `promptwatch` to `~/bin/`:

```bash
chmod +x install.sh
./install.sh
```

Ensure `~/bin/` is in your PATH. Add to `~/.zshrc` or `~/.bash_profile` if needed:

```bash
export PATH="$HOME/bin:$PATH"
```

`shotd` is optional and is installed only if it can be signed, because its Screen
Recording permission depends on the signature. Without the maintainer's signing
identity, the script installs the other two and skips `shotd`. To install it too, name
an identity from `security find-identity -v -p codesigning`:

```bash
SHOTD_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./install.sh
```

Use the same identity every time, or macOS asks for the permission again.

### Manual Build

Build the project:

```bash
swift build -c release
```

Copy the executables to your bin folder:

```bash
for tool in windows promptwatch; do
    cp .build/release/$tool ~/bin/$tool.new
    mv -f ~/bin/$tool.new ~/bin/$tool
done
```

## Usage

### List All Windows (Default)

```bash
windows
```

Output:
```
WindowID	PID	BundleID	AppName	Title
12345	5521	com.apple.Safari	Safari	OpenAI
12346	6123	com.apple.Terminal	Terminal	bash
12347	7021	com.apple.finder	Finder	Desktop
```

### Filter by Bundle ID or App Name

Filtering is built in — no need to pipe through `grep`:

```bash
windows --bundle-id com.apple.Safari     # or -b
windows --app-name safari                # or -a, case-insensitive
```

Both combine with `--json`:

```bash
windows -b com.apple.Safari --json
```

Piping still works if you prefer it:

```bash
windows | grep com.apple.Safari
```

### JSON Output

```bash
windows --json
```

Output:
```json
[
  {
    "appName" : "Safari",
    "bounds" : {
      "height" : 900,
      "width" : 1440,
      "x" : 0,
      "y" : 25
    },
    "bundleID" : "com.apple.Safari",
    "layer" : 0,
    "pid" : 5521,
    "title" : "OpenAI",
    "windowID" : 12345
  },
  ...
]
```

`layer` is the window level: 0 for ordinary windows, higher for windows kept in
front of them, and negative for those behind them, such as the desktop. `bounds` is in points from the top left corner of the main
display. Either one is left out if the window server does not report it.

### Using jq with JSON Output

Filter windows by bundle ID:

```bash
windows --json | jq '.[] | select(.bundleID == "com.apple.Safari")'
```

Get window IDs for a specific application:

```bash
windows --json | jq '.[] | select(.appName == "Terminal") | .windowID'
```

Count windows by application:

```bash
windows --json | jq 'group_by(.appName) | map({app: .[0].appName, count: length})'
```

### Screenshot a Specific Window

Works **only in a GUI session that holds Screen Recording permission**. Over
SSH it fails with `could not create image from display` — see
[shotd](#shotd--remote-screenshot-agent) for why, and for the remote case.

Get the window ID and use it with `screencapture`:

```bash
# Find the window ID for Safari
WINDOW_ID=$(windows | grep com.apple.Safari | head -1 | awk '{print $1}')

# Take a screenshot of just that window
screencapture -l $WINDOW_ID safari_screenshot.png
```

Or in one command:

```bash
screencapture -l $(windows --json | jq '.[] | select(.appName == "Safari") | .windowID' | head -1) safari.png
```

### Get Help

```bash
windows --help
```

### Show Version

```bash
windows --version
```

## `promptwatch` — permission prompts

A permission prompt holds up whatever asked for it until someone at the screen answers. On a Mac that is used remotely, nobody sees it. `promptwatch` writes a line of JSON when a prompt appears and when it is gone, with its kind and the program that asks.

```bash
promptwatch watch --json                         # until it is ended
promptwatch watch --json --on-event ~/bin/notify # and run a program for each event
promptwatch check --json                         # what is open now, then exit
```

It covers privacy prompts, keychain and administrator passwords, Accessibility, Screen Recording, Input Monitoring and Gatekeeper. It only looks: it answers nothing, needs no permission and raises no prompt. To name the program it reads the system log, which takes an administrator's account. It never reports window titles or the names of keychain items.

`check` exits with 0 if a prompt is open, 1 if none is, and 2 if that cannot be told. [docs/promptwatch-events.md](docs/promptwatch-events.md) describes the lines, the options and what a locked screen, the login window and other users' sessions mean. It was tested on macOS 26.

## `shotd` — remote screenshot agent

`screencapture` cannot work over SSH. An SSH session has no window server
connection, and macOS attributes the attempt to the SSH ancestry, which holds no
Screen Recording grant and **cannot be prompted headlessly**. `sudo launchctl
asuser <uid> screencapture` fails identically — the grant is the blocker, not
the session.

`shotd` is a long-running agent installed as a **LaunchAgent with
`LimitLoadToSessionType = Aqua`**. launchd starts it when you log in at the
console, so it runs inside the GUI session and is its own responsible process
for TCC. Screen Recording is granted to that binary once, by hand, and remote
captures work from then on.

It is a compiled binary rather than a script on purpose: a TCC grant attaches to
the *executable*, which for a script is the interpreter — granting Screen
Recording to `/usr/bin/python3` would let anything on the host capture the
screen.

### Protocol

Files, not a port: no listener, no authentication to get wrong, and requests
serialize naturally. Both sides write a `.tmp` path and rename, so neither can
read a half-written file.

```
request   ~/.shotd/requests/<id>.json            {"op":"list"}
                                                 {"op":"capture","bundleID":"..."}
response  ~/.shotd/requests/<id>.response.json   (swept after 24h if not collected)
images    ~/.shotd/shots/<id>.png                (swept after 24h)
```

`capture` accepts `windowID`, or `bundleID` optionally narrowed by `title`.
Among several matches the largest window wins. If nothing matches, the response
is `ok: false` with the error `no matching window on screen` and a `windows`
list: that app's windows when only the `title` was wrong, otherwise every window
on screen. A `title` that matches nothing never falls back to another window,
and one that is not a string is an error.
Windows under 40×40 are ignored — a menu bar app's status-item window is never
the intended target and cannot be imaged anyway. A capture that takes longer
than 10 seconds is stopped and fails with a timeout error, so a client that
wants to see that error must wait longer than that.

### Self-test

Proves the grant without a round trip:

```bash
shotd --selftest
```

### Setup

`install.sh` installs the binary but does **not** load it, because loading needs
a plist and the grant needs a human at the machine. When it replaces a version
that is already loaded, the old one runs until you restart the agent with the
command that the script prints. Full instructions, the
client (`shot`), and the security analysis live in the Homelab repo:
`docs/screenshots.md`.

> **Security:** a granted `shotd` can capture *any* window on that host, and
> anything able to write to `~/.shotd/requests` as that user can ask it to.
> Read `docs/screenshots.md` before granting on a machine that runs
> chat-reachable agents.

## Output Format

The default text output is tab-separated with the following columns:

| Column   | Description                        |
| -------- | ---------------------------------- |
| WindowID | CoreGraphics window identifier     |
| PID      | Process ID of the window owner     |
| BundleID | Application bundle identifier      |
| AppName  | Human-readable application name    |
| Title    | Window title text                  |

Each window is exactly one line. A tab or line break inside a field is printed
as a space; `--json` keeps the original text.

## Notes

- Some system windows (Dock, WindowServer, Notification Center) may have `<none>` as the bundle ID
- Window titles may be empty for some applications
- Requires no elevated privileges for normal operation
- Screen Recording permission may be needed to access window titles in some cases

## Use Cases

- Automation scripts for macOS window management
- Finding window IDs for use with `screencapture -l <windowid>`
- Filtering windows by application bundle ID
- Integration with other CLI tools via piping

## Building from Source

Clone the repository and build:

```bash
swift build -c release
```

Run the tests:

```bash
swift test
```

## License

MIT License - see LICENSE file for details

## Technical Details

The tool uses native macOS APIs:

- **CoreGraphics** (`CGWindowListCopyWindowInfo`) - to retrieve window information from the window server
- **AppKit** (`NSRunningApplication`) - to map process IDs to bundle identifiers

`shotd` uses the same two APIs to resolve a window, then shells out to
`/usr/sbin/screencapture -l <windowID> -o -x` for the image itself.

`windows` parses its command line with
[swift-argument-parser](https://github.com/apple/swift-argument-parser), the only
third-party dependency. So does `promptwatch`. `shotd` has none.
