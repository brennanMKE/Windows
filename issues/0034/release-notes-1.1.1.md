Fixes cases in which `promptwatch` named the wrong program, or none, and cases in which it said that no prompt was open although it could not see the screen.

```bash
brew upgrade windows-cli
```

## Fixed

- With several users logged in, a prompt could be given the program of another user. Now it has that name only if both are of the same session, and otherwise none.
- As a daemon, `promptwatch` took the login window for a password prompt.
- When the screen shows another user's session or the login window, `promptwatch` now says that it cannot tell, instead of that there are no prompts.
- If the Mac's clock was set back at the wrong moment, as can happen just after a start, a prompt never got its kind and program, or the program had no start time and parents.

## For programs that read the output

The format is still version 1. `reason` has two new values, `session-not-in-front` and `login-window`. When its session goes behind another one, `watch` writes `blind`, lists the prompts of its own session, and writes `ready` with `"complete":false`. See [docs/promptwatch-events.md](https://github.com/brennanMKE/Windows/blob/1.1.1/docs/promptwatch-events.md#other-sessions-and-the-login-window).

Tested on macOS 26.6. Not tested against real prompts on macOS 27.

`windows` has no changes other than its version.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
