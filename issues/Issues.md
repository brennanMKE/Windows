# Windows

Windows is a Swift package of macOS command-line tools: `windows` lists on-screen windows, and `shotd` captures them for a remote user. Issues here also cover planned permission-prompt detection, for people who use a Mac as a remote server, and the VM test loop that proves it.

This file is the local guide for managing issues in this project. The companion Mac app (Issues.app) watches the `issues/` folder and renders the current state. Markdown files (and `project.json`) are the source of truth — there is no generated artifact or index to keep in sync.

The `# Windows` heading above should match the `name` field in `issues/project.json`. `project.json` is the canonical source for the project's identity (name + repo URL); this guide is the workflow companion.

## Folder layout

```
issues/
├── project.json       # canonical project name + repo URL
├── Issues.md          # this file
├── 0001.md            # one file per issue
├── 0001/              # optional sibling folder for screenshots, crash logs, etc.
│   └── screenshot.png
├── 0002.md
└── …
```

## Project config (`project.json`)

A small JSON file naming the project and its repo. Two required fields:

```json
{
  "name": "Windows",
  "url": "https://github.com/user/repo"
}
```

- `name` — the project's human-readable name. Match the heading at the top of this file.
- `url` — the project's canonical web URL (HTTPS form, not SSH). Typically a GitHub URL; GitLab, Bitbucket, etc. work too.

When the repo moves or renames, edit `project.json` directly. Don't infer the project's name from the parent folder path — `project.json` is authoritative.

## Status values

| File value | Display name | Meaning |
|---|---|---|
| `open` | Open | Filed but not yet started |
| `in-progress` | In Progress | Actively being worked on |
| `resolved` | Resolved | Work is done; awaiting user confirmation |
| `closed` | Closed | User has confirmed the fix |
| `wontfix` | Won't Fix | Acknowledged but won't be addressed |

Use the **file value** (lowercase, hyphenated) in the issue's metadata table. The Mac app converts to the display name when rendering.

## Critical rule: never close without explicit confirmation

The most important rule of this workflow: an issue must **never** be marked `resolved`, `closed`, or `wontfix` based on inference. Only when the user has said so in plain language. Specifically, do not infer resolution from:

- a code change you (or a subagent) just made
- a commit message
- the filing of a related issue
- the user saying "thanks, that looks better"

Leave status at `open` (or `in-progress` if work has started) until the user confirms in words like "close this", "this is fixed", "mark resolved", or "won't fix". When in doubt, ask.

The deliberate exception: a subagent that finishes a fix may set `resolved` (work-is-done-but-not-confirmed). It must not set `closed` — that's the user's call. This separation is the entire reason `resolved` and `closed` are different states.

## Git tracking

This project's choice on whether `issues/` is in git determines whether lifecycle events produce commits. Check on every operation:

```bash
git rev-parse --is-inside-work-tree 2>/dev/null   # is this a git repo?
git check-ignore -q issues/                        # exit 0 = ignored, 1 = tracked
```

- **Not a git repo, or `issues/` is ignored**: edit files only; never commit. The Mac app still tracks changes from the working copy.
- **`issues/` is tracked**: each lifecycle event below produces its own commit.

When tracked:

| Event | What's committed | Commit message |
|---|---|---|
| Initial setup | `project.json` + `Issues.md` together | `Add issue tracker setup` (or bundle with the first `#NNNN` commit) |
| File a new issue | the new `NNNN.md` (and `project.json` / `Issues.md` if newly created) | `#NNNN <issue title>` |
| Edit project config | `project.json` only | `Update project config` (or e.g. `Update project URL`) |
| Resolve — code commit | code changes only | `#NNNN <verb> <title>` |
| Resolve — resolution commit | markdown update (status + Closed + Commit + summary) | `#NNNN Resolve: <title>` |
| Bail with notes | markdown only | `#NNNN Notes: <brief>` |
| User-confirmed close | markdown only | `#NNNN Close` |
| Won't fix | markdown only | `#NNNN Won't fix` |

**Working-copy-only changes (no commit):**

- Setting status to `in-progress` at the start of work — transient; the resolve commits supersede it. Committing every status flip would create noise.

**Why two commits to resolve, not one:** the **Commit** metadata row records the hash of the code-fix commit, and that hash isn't known until *after* the code commit lands. Splitting resolution into a code commit and a resolution commit keeps each commit single-purpose ("fix the code", "document the fix") and lets the resolution commit reference the hash cleanly.

## Issue file format

Each issue is `NNNN.md` (4-digit zero-padded) with this structure:

```markdown
# NNNN — Title

| | |
|---|---|
| **Status** | open |
| **Module** | <module name(s)> |
| **Platform** | iOS · macOS · iPadOS · All |
| **First seen** | YYYY-MM-DD |
| **Milestone** | M1 — Testable core and shotd fixes |

## Description

What is wrong. Lead with the punchline — the first paragraph shows in the Mac app summary.

## Steps to reproduce

1. …
2. …

## Expected behavior

What should happen.

## Actual behavior

What actually happens.

## Attachments

![caption](NNNN/screenshot.png)

## Notes

Any additional context, guesses at root cause, related code locations.
```

### Format details that matter

- **Title separator** is an em-dash (U+2014, `—`), not a hyphen.
- **Metadata field rows** must keep the field name in `**bold**` exactly.
- **Dates** are `YYYY-MM-DD`.
- **Module** can list multiple modules separated by ` / ` (e.g. `BlueskyFeed / BlueskyDataStore`).
- **Platform** is `iOS`, `macOS`, `iPadOS`, `All`, or any other string. `All` is treated as matching every platform filter.
- When status moves to `resolved` or `closed`, add a `**Closed**` row with today's date. When the move to `resolved` is the result of a fix commit, also add a `**Commit**` row with the short hash (`git rev-parse --short HEAD`).
- Steps / Expected / Actual / Attachments / Notes are conventional but not all required — for design-refinement or feature-gap issues, Description alone is fine.

## Milestones and order

Every issue has a `**Milestone**` row and, where needed, a `Blocked by` line under `## Relation`. Take the lowest-numbered `open` issue whose blockers are all `resolved` or `closed`. That order wins over milestone order, so M1's 0007 waits for M3's 0013.

| Milestone | Issues |
|---|---|
| M1 — Testable core and shotd fixes | 0001, 0002, 0003, 0004, 0005, 0006, 0007, 0008, 0030, 0031, 0032 |
| M2 — windows output and docs | 0009, 0010, 0011, 0012 |
| M3 — VM test loop | 0013, 0014, 0015, 0033 |
| M4 — Mock prompts and fixtures | 0016, 0017, 0018, 0019, 0020, 0035 |
| M5 — Prompt detection | 0021, 0022, 0023, 0024, 0025, 0026, 0036, 0037, 0038, 0040 |
| M6 — Research: answering prompts with approval | 0027, 0028, 0029 |
| M7 — Distribution | 0034 |
| M8 — Server screenshots | 0039 |

M6 is research only. The user gave the go-ahead for its issues on 2026-12-29. That covers the research in a disposable VM, not answering a prompt on any Mac. M7 also needs a go-ahead, because it publishes a release. The user approved M8's experiments on 2027-01-01. The rest of it waits for Belfry's helper.

A bug found while working a milestone is filed in that milestone. Update this table when filing.

## Filing a new issue

1. Confirm `issues/project.json` exists. If missing, create it (see schema above) before filing the first issue — `name` should match this guide's heading; `url` is the project's canonical web URL (HTTPS, not SSH).
2. Find the highest existing `NNNN.md` and increment. Start at `0001` if the folder is empty. Skip past reserved high numbers (e.g. `8888`, `9999` for test issues).
3. Create `issues/NNNN.md` from the template.
4. Set status to `open`.
5. Use today's date for First seen.
6. Phrase the title as a single declarative sentence describing the bug, not a question or a fix description.
7. **If `issues/` is tracked by git**, commit the new file with message `#NNNN <issue title>` so the issue enters git history with its `open` status. If ignored, skip.

## Updating an issue

Edit the file in place. The Mac app picks up changes automatically — no follow-up command. Touch only the rows or sections that changed; don't reformat the rest.

When status moves to `resolved` or `closed`, add a `**Closed**` row with the date. When the move to `resolved` was driven by a fix commit, also add a `**Commit**` row with the short hash. For any move toward `resolved`, `closed`, or `wontfix`, the "Critical rule" near the top of this file applies — those transitions require explicit user confirmation, not inference.

## Resolving an issue (the standard workflow)

Each open issue is handled by a fresh subagent. The orchestrator picks the issue; the subagent does the work in isolation and returns when done.

### Orchestrator: pick and dispatch

1. **Get the queue from the script, not by reading issue files.** Reading every `NNNN.md` to find the next one is the most expensive mistake the orchestrator can make — it burns context on files the subagent will read again anyway.

   ```bash
   ~/.claude/skills/issues/scripts/list-issues.py                       # open, in-progress, recently resolved
   ~/.claude/skills/issues/scripts/list-issues.py full -n 0 --no-color \
     | awk '$2=="open" || $2=="in-progress"'                            # every candidate, by number
   ```

   Filter on the status *column* with `awk` — `grep 'open'` also matches titles containing the word.

   Pick **`in-progress` strays first**: one with nobody working it is abandoned work, closer to done than anything `open`, and invisible until someone resumes it. Otherwise take the lowest-numbered `open` issue, unless this file defines a dependency or phase order — then that order wins, since the issue number is only a filing order.
2. Spawn a fresh subagent with the issue id and instructions to follow the resolve workflow below.
3. When the subagent returns, move on to the next open issue (or stop if only one was requested).

If the user names a specific issue ("fix 0046"), dispatch to that id directly.

### Subagent: claim → fix → build → commit → resolve

A subagent starts with fresh context, so its first job is loading the project's conventions before touching anything.

1. **Orient in the project.** Read these in order, every time:
   - **`issues/Issues.md`** (this file) — status vocabulary, module conventions, build/verify command, commit conventions, project-specific rules. **Authoritative for issue-tracking workflow.**
   - **`CLAUDE.md`** at the repo root, if it exists — project-wide guidance, code conventions, restricted areas, build/test commands. **Treat its instructions as binding.**
   - **`issues/NNNN.md`** — the issue you're working on, in full, including attachments in `issues/NNNN/`.

   If the two project guides disagree, prefer `CLAUDE.md` for code/repo conventions and this file for issue-tracking specifics.

2. **Set status to `in-progress`** in the markdown — working copy only, no commit. The Mac app picks it up immediately.
3. **Make the code changes** required to fix the bug.
4. **Build *and* run the project's verification command, and confirm tests actually executed and passed.** This step is mandatory and cannot be shortcutted.

   - **Compilation is not verification.** "It builds" / "it compiles" / "no type errors" does not count. Tests must actually run — unit tests execute, UI tests run on a simulator, the app launches, whatever the project defines as proof. A green build with zero tests run is a failure of this step.
   - **If you wrote or modified tests as part of the fix, you MUST execute those specific tests and observe them pass.** Confirm the test names you added appear in the run output, the counts increased, and the result was success. A test that compiles but never ran proves nothing.
   - **Read the output, don't just check the exit code.** "0 tests run", "skipped", "no tests found", or a "build succeeded" line with no test summary are red flags even when the exit code is 0. iOS in particular will report `xcodebuild` success when no tests actually executed.
   - **If verification cannot be run in your environment** (no simulator, missing credentials, hardware required, sandbox), you have not verified the fix. Do not mark the issue `resolved` — bail per "When the subagent can't finish" below, naming the verification step you couldn't run.
   - **If the build was already failing before you started**, note it on the issue and bail — don't fix unrelated breakage.

5. **Make the code commit.** Stage *only the code changes* (not the issue markdown yet). The message starts with `#NNNN` and a short, declarative title — pick the verb that actually fits (`Fix`, `Add`, `Refactor`, `Update`, `Remove`, etc.); not every issue is a bug fix. Leave a blank line after the title, then add a paragraph of details. Example:

   ```
   #0046 Add navigation from avatar tap to profile

   The avatar tap on PostCardView was not wired to any NavigationLink.
   Threaded the author DID through the cell and connected onTapGesture
   to push ProfileView.
   ```

6. **Capture the commit hash** with `git rev-parse --short HEAD`.

7. **Update the issue markdown** to mark it resolved. **Precondition:** step 4 actually executed and passed. If it didn't, bail — don't resolve.

   - Change Status to `resolved`.
   - Add a `**Closed**` row with today's date.
   - Add a `**Commit**` row with the short hash from step 6.

   Then add a structured summary in this order so the issue becomes a primary-source record:

   - **`## Root cause`** — what was actually wrong (often different from the original report).
   - **`## Fix`** — the approach taken.
   - **`## Verification`** — the exact command(s) run and what was observed (e.g. "`xcodebuild test -scheme MyAppUITests` — 14 tests passed including the 3 new tests in `ReplyButtonUITests`"). If new tests were added, name them and confirm they ran. Mandatory — this is the audit trail that distinguishes "verified" from "compiled and hoped".
   - **`## Files changed`** — bulleted list, one bullet per file, with a short note describing what changed in each.
   - **`## Gotchas`** *(optional)* — surprises, dead ends, non-obvious behavior, or anything a future engineer working on similar code should know. Skip if nothing is notable. Be specific — these notes accumulate across issues and feed future "common pitfalls" docs.

8. **If `issues/` is tracked by git, make the resolution commit.** Stage `issues/NNNN.md` and commit with message `#NNNN Resolve: <title>`. Body briefly notes which code commit it pairs with (the hash from step 6). If `issues/` is ignored or there's no repo, skip — the markdown change from step 7 is the entire record.

Status flow: `open` → `in-progress` → `resolved`. **Never set `closed`** — the user does that after verifying the fix.

### Build / verify command for this project

- Unit tests: `swift test`. There are none until 0001 lands, and a run with zero tests is a failure.
- The same tests in a disposable VM clone: `scripts/run-tests-vm.sh`, about a minute and a half. It tests the last commit; add `--working-tree` to test uncommitted files. A command after the options replaces `swift test`. Results go to `build/vm/<run ID>/`. Exit code 125 means that the VM failed, not the code. It needs `tart`, `tart-golden` and `tart-lease`, and may wait up to 30 minutes for a turn.
- Prompts need System Integrity Protection, which the image has off: add `--sip`, about two minutes more. Prove that prompts can appear with `scripts/run-tests-vm.sh --sip -- scripts/guest/control-prompt.sh`, about four minutes. Without `--sip`, the same command exits 1, because no prompt appears.
- Prompt scenarios: `scripts/verify.sh`, about ten minutes for all of them, or `scripts/verify.sh NAME` for one. It tests the last commit; add `--working-tree` to test uncommitted files, and `--detector CMD` to test another detector than `PromptProbe`, which prints what PromptKit finds. `PromptProbe` is for these tests only, and `install.sh` leaves it out. It prints one PASS, FAIL or INFRA line per scenario. Exit code 0 means that all passed, 1 that something failed or nothing ran, 125 that the VM failed, and 64 wrong usage. Results go to `build/vm/<run ID>/<scenario>/`. They run only in a disposable VM clone.
- To add a scenario, add `scripts/scenarios/NAME.scenario`. `scripts/verify.sh --help` lists the keys. A case that takes several steps, such as those with a locked screen, has `test: COMMAND` instead of a trigger and a kind. Its script sources `scripts/guest/test-lib.sh`. The `promptwatch-*` scenarios test `promptwatch` this way. `scripts/verify.sh --dir scripts/scenarios/long` measures its CPU time and memory, in a bit over an hour. `promptwatch-idle-short` and `promptwatch-many` in that folder take about 15 minutes each. If a scenario raises a prompt, set `reset` to the service for `tccutil reset`, or `fresh-clone: yes` if that does not clear the answer, as for Local Network. Keychain, administrator password and Gatekeeper prompts need neither. Never reset `Accessibility` or `ScreenCapture` without a bundle ID: the script itself uses those grants of the guest agent.
- `PromptLab` is a test app that asks macOS for one permission. The `promptlab-*` scenarios start it through `scripts/guest/promptlab.sh KIND`, only in a VM. With `KIND by-tool`, as in the `hosted-*` scenarios, a small app called LabHost starts it as a command, as a terminal would. Never start it on the host, not even to see it refuse: unit tests cover that. To add a kind, add a case to `PromptKind`, the request to `Sources/PromptLab/Requests.swift`, any usage description to its `Info.plist`, and a scenario. Give the scenario `text` and, where macOS logs the cause, `cause`, because they come from macOS and not from the detector. A kind that raises no prompt gets no scenario.
- `scripts/guest/gatekeeper.sh KIND` raises Gatekeeper's dialogs, also only in a VM. It is a script and not a kind of PromptLab, because the dialog is about an app that is being opened, not about a request that an app makes. Never turn Gatekeeper off, and never press Open or Move to Trash.
- `scripts/record-samples.sh` records the window list and the log around every prompt, in two VM clones, ten to fifteen minutes. The samples are the fixtures in `Tests/WindowKitTests/PromptSamples`, and `docs/prompt-kinds.md` sums them up. Record again after adding a kind or when the image has a new macOS, and update the table. Never edit a sample by hand. The script removes personal data and a unit test looks for it, but read the samples before committing them.
- Never enter a password into a prompt, not even the dummy one of the test keychain. The scripts only refuse.
- After a change to the scripts themselves, `scripts/verify.sh --dir scripts/scenarios/selftest` must report FAIL for all of its scenarios and exit with 1.
- `scripts/run-tests-vm.sh -- scripts/guest/test-install.sh` tests `install.sh` in a VM. `scripts/run-tests-vm.sh -- scripts/guest/test-release-build.sh` builds the released tools as the Homebrew formula does. Never run `install.sh` on the host as part of an issue.
- Never run `promptwatch watch` on the host as part of an issue.
- **Never trigger a permission prompt, lock the screen, or run UI tests on the host Mac.** Never change the shared VM image.
- Do not reset privacy permissions, change SIP, or replace `~/bin/windows` on the host. Homelab's `dialog-watch` depends on that binary.
- Never answer a prompt automatically outside the VM.
- Do not install or restart `shotd` on any Mac as part of an issue. That is a separate step for the user.
- This repository is public. Keep personal data, private host addresses and secrets out of issues and fixtures.

### When the subagent can't finish

If the bug is unreproducible, out of scope, or the build won't pass after reasonable effort:

1. **Discard or stash any partial code changes** so the bail doesn't accidentally include half-done work.
2. **Revert status to `open`** in the issue markdown so the issue goes back into the queue.
3. **Add a `## Notes` section** describing what was tried, why work stopped, and what you'd try next. Be specific.
4. **If `issues/` is tracked by git**, commit the markdown change with message `#NNNN Notes: <one-line bail summary>`. If ignored, skip.
5. Return with a one-line summary of why work stalled.

Never use `wontfix` or `closed` to escape a stuck issue.

## Attachments

Screenshots, crash logs, console output, sample data, etc. live in a sibling folder `issues/NNNN/`. Reference them with paths *relative to the issue's `.md` file* — that means the folder prefix `NNNN/` is part of the link target. The bytes that ship are `1335/screenshot.png`, not `screenshot.png` and not `issues/1335/screenshot.png`.

```
issues/1335.md           ← the markdown that contains the link
issues/1335/screenshot.png   ← the file being linked

# inside 1335.md the link reads:
![caption](1335/screenshot.png)
```

Concrete example with both image and video attachments:

```markdown
## Attachments

![Reply button does nothing when tapped](1335/screenshot.png)
![Crash log](1335/crash.log)
[![Sidebar resize jitter](1335/sidebar-resize-jitter.poster.png)](1335/sidebar-resize-jitter.mov)
```

### Videos (`.mov`, `.mp4`, etc.)

Videos can't be embedded as `![…](…)` — markdown renderers treat that as an `<img>` and a `.mov` won't load. Instead, generate a poster frame with `qlmanage` and emit an image-inside-a-link (shown in the example above). Quick recipe — copy the video into `issues/NNNN/` first, then:

```bash
qlmanage -t -s 1280 -o issues/NNNN issues/NNNN/<basename>.<ext>
mv issues/NNNN/<basename>.<ext>.png issues/NNNN/<basename>.poster.png
```

`qlmanage` ships with macOS — no install. It reliably produces posters for AVFoundation-supported formats: `.mov`, `.mp4`, `.m4v`, `.qt`. For `.avi` it usually works; for `.mkv` and `.webm` it generally fails on stock macOS unless a third-party Quick Look generator is installed. If the rename step doesn't produce the `.poster.png`, fall back to the plain `![alt](NNNN/file.mov)` form with a `<!-- poster generation failed -->` HTML comment in the Attachments section. Don't apply the link wrapper to plain images, and don't generate posters for animated GIFs.

### macOS screenshot / screen recording filename gotcha

macOS Screenshot and Screen Recording filenames both use a **narrow no-break space** (U+202F) before AM/PM, visually identical to a regular space. A literal `cp` of the quoted filename will fail with "No such file or directory". Use a glob to skip past it:

```bash
mkdir -p issues/NNNN
cp ~/Desktop/Screenshot\ YYYY-MM-DD\ at\ H.MM.SS*PM.png issues/NNNN/screenshot.png
cp ~/Desktop/Screen\ Recording\ YYYY-MM-DD\ at\ H.MM.SS*PM.mov issues/NNNN/recording.mov
```

The `*` matches the U+202F. Substitute the actual timestamp; if you don't know which file the user means, list `~/Desktop/Screenshot*` or `~/Desktop/Screen\ Recording*` by mtime and pick the most recent.

## Module conventions for this project

`windows`, `shotd`, `WindowKit`, `PromptKit`, `promptwatch`, `PromptLab`, `TestVM`, `Tests`, `Installer`, `Docs`. Names for targets that do not exist yet are working names.
