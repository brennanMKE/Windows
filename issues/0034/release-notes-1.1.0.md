Adds `promptwatch`, a new command that tells when macOS shows a permission prompt, and when it is gone.

Install with Homebrew. It builds from source, and needs macOS 26 and Swift 6.2 or later:

```bash
brew install brennanMKE/tap/windows-cli
```

## promptwatch

- `promptwatch watch --json` writes a line for each prompt that appears, changes or clears. `promptwatch check --json` lists the open ones and ends.
- It recognizes prompts for folders, Contacts, Calendar, camera, microphone, controlling another app, Accessibility, Local Network, keychain items and administrator passwords, and Gatekeeper dialogs.
- Where the macOS log says so, it names the program that asks and the app that is responsible. Reading the log needs an administrator account.
- It never answers a prompt, and needs no permission of its own.

Tested on macOS 26.6. Not tested against real prompts on macOS 27. The output is described in [docs/promptwatch-events.md](https://github.com/brennanMKE/Windows/blob/1.1.0/docs/promptwatch-events.md).

## windows

- `--json` now also has each window's `layer` and `bounds`, and its keys are sorted.
- Tabs and line breaks in titles become spaces in the text output, so each window stays on one line.
- `--json` exits with an error code if the output cannot be written as JSON.

## From source only

`shotd`, the optional screenshot agent, is not in the Homebrew formula. It no longer crashes on a window number out of range, hangs on a stuck capture, or grows in memory while idle. `install.sh` works without the maintainer's signing identity.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
