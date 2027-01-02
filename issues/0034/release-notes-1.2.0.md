`promptwatch` now tells requests for Screen Recording and Input Monitoring apart from Accessibility. Until now it reported all three as Accessibility, and often named the wrong program.

```bash
brew upgrade windows-cli
```

## Fixed

- A request for Screen Recording has the kind `screen-recording`, and one for Input Monitoring `input-monitoring`. Both name the program that asks and the app that macOS holds responsible.
- If the log does not tell which of the three it is, `promptwatch` says so, and names no program.
- A prompt for Accessibility could name `WindowServer` as the requesting program.

## For programs that read the output

The format is still version 1, with these changes:

- **Two new kinds:** `screen-recording` with `kTCCServiceScreenCapture`, and `input-monitoring` with `kTCCServiceListenEvent`. Show a prompt of a kind that you do not know as you show `privacy`, and do not drop it.
- **Accessibility appears in two steps:** first as `privacy` with `certain` and no `permission`, then as an `updated` with `accessibility`, usually about a second later. It used to come as `accessibility` at once.

See [docs/promptwatch-events.md](https://github.com/brennanMKE/Windows/blob/1.2.0/docs/promptwatch-events.md#kinds).

## Known limit

For these three kinds macOS does not log when a prompt has ended. `promptwatch check`, or a `watch` that has just started, can leave one as `privacy` if there was another of them in the last ten minutes.

Tested on macOS 26.6. Not tested against real prompts on macOS 27.

`windows` has no changes other than its version.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
