# Can a prompt be read, and answered, by a helper?

Research for milestone M6. It is no decision to build anything. No tool of this repository answers a prompt, and no agent answers a real one on any Mac. Whether that should change is for the user to decide after [issue 0029](../issues/0029.md).

| Part | Issue | State |
|---|---|---|
| [Reading](#reading) the text and the buttons | [0027](../issues/0027.md) | done |
| [Pressing](#pressing) the buttons | [0028](../issues/0028.md) | done |
| A safe design | [0029](../issues/0029.md) | [written](prompt-answering-design.md), for the user to decide on |

## Reading

Tested on 2026-12-31 in a VM with macOS 26.6.2, in English, with SIP on and one display without Retina. Each of the 14 prompts was real and was raised once in each state.

**On a clear screen everything can be read. Behind a lock Accessibility reads nothing, and the log still says what it says.**

> **Corrected on 2027-01-01:** this run found no picture behind a lock, and said that the lock was the reason. It was most likely the display, which goes off soon after the lock. With the display on, pictures of prompts behind a lock work. See [screen-pictures.md](screen-pictures.md).

| | Screen unlocked | Screen locked |
|---|---|---|
| Accessibility | full text and every button, for all 14 | nothing: the application comes back in place of its windows |
| Picture of the prompt's window | all 14 | none in this run: `could not create image from window`. With the display on it works |
| Text recognition (Vision) | right for all 14 with the picture doubled and no language correction | nothing to read in this run |
| System log, through PromptKit | kind for all 14, and the name in the prompt for 12 | the same |

### By kind, unlocked

"Right" means the same text as from Accessibility, apart from kinds of quotation marks and line breaks, with the picture doubled and no correction.

| Kind | Buttons, as Accessibility names them | Recognition | Program in the log and in the prompt |
|---|---|---|---|
| Camera, Microphone, Contacts | Don’t Allow, Allow, Help | right | the same |
| Calendar | Allow Full Access, Don’t Allow, Help | right | the same |
| Folder, for an app and for `ls` started by an app | Don’t Allow, Allow, Help | right | the same: for `ls`, both name the app |
| Automation | Don’t Allow, Allow, Help | right | the same. The app to be controlled is only in the text |
| Local Network | Don’t Allow, Allow | right | the same |
| Accessibility request | Open System Settings, Deny, Help | right | the same. No button grants it |
| Keychain item | Always Allow, Deny, Allow, Help, and a password field | right | the same. The item's name is in the text |
| Administrator password | Cancel, OK, a name field and a password field | right | the same |
| Gatekeeper, first start | Cancel, Open, Help | right | the same |
| Gatekeeper, blocked | Move to Trash, Done, Help | right | **differs:** the log has the bundle ID, the prompt the file's name |
| Gatekeeper, damaged | Move to Trash, Cancel, Help | right | **differs**, as above |

- The Help button has no title, only the description `Help`. Recognition mostly reads it as `?`.
- **The order of the buttons changes** with the kind: Calendar has the allowing one first. So a button goes by its name, never by its number.
- The second text of a privacy prompt is **written by the app that asks**. It can say anything, also the name of another app.
- Accessibility marks password fields as secure. Their content was never asked for.

### Where text recognition is wrong

Confidence does not help: **every wrong reading of a real word below had the confidence 1.0.**

| Settings | Differs from Accessibility, of 14 prompts |
|---|---|
| as it is | 2: `Don'tAllow` for `Don’t Allow`, twice |
| **doubled** | **0** |
| tripled | 2: an extra `C`, and `.*.*. *` from an icon |
| as it is, with language correction | 0 |
| doubled, with language correction | 2: `co.sstools PromptLab.sample` for `co.sstools.PromptLab.sample`, and a `!` from an icon |

That is one run, so 0 of 14 does not prove that a setting is always right. One reading takes 0.3 to 1.5 seconds.

Names made to be confused were drawn in the font of a prompt and read on macOS 27.0 (`PROMPT_READING_NAMES=1 swift test --filter NameRecognitionTests`). These are not real prompts. At both sizes, with and without correction:

| Name | Read as | Found by the other checks |
|---|---|---|
| `TerminaI` and `PayPaI`, with a capital i at the end | `Terminal`, `PayPal` | only by comparing with Accessibility |
| `Sаfari` and `Сhrome`, with one Cyrillic letter | `Safari`, `Chrome` | mixed alphabets |
| `PromptLab` with a character of no width in it | `PromptLab` | hidden characters |
| `iTerm2` | `¡Term2` | comparing. Here nobody deceives: an ordinary name is read wrong |
| `Z00m`, with zeros | right at the small size, `ZO0m` at the large one | comparing |

A person looking at the picture would be deceived by the first three rows too. So **the picture beside the text does not protect against a name that only looks right.**

### How the three sources compare

| | Accessibility | Picture and recognition | Log |
|---|---|---|---|
| Gives | exact text, buttons and their places | what a person sees | who asks for what, with process, path and start time |
| Needs | Accessibility, which also lets its holder press buttons and read other apps | Screen Recording, such as `shotd` has | an administrator's account |
| Behind a lock | nothing | the same, but only while the display is on | everything it has otherwise |
| Can be wrong | the app's own sentence is part of it | lookalikes, lost spaces, extra signs | names are claims. It may name nobody, or only an ID. It comes a second or two after the window |

### Which source to rely on

1. **Who asks, and for what: the log**, as `promptwatch` tells already. It is the only source that works behind a lock with the display off, and the only one that tells the process.
2. **What the prompt says: Accessibility.** It is exact.
3. **The picture is for the person** to look at, and recognition is a check of the two. Its text is never shown as the name of a program without one of the others.

Without Accessibility, recognition alone is good enough to tell a person roughly what a prompt says. It is **not** good enough to decide anything by. Without Screen Recording too, the log still gives the kind and the program.

### How to notice that something is wrong

`Comparison` in `Sources/PromptReading` is a trial of this, with tests. The sources agree only if none of these is found:

| Sign | Why |
|---|---|
| no text, no named button or no place from Accessibility, or nothing recognized | incomplete, as behind a lock |
| a text differs, or is in only one of the two | misread, or not the same window |
| the log has no line for this window, or names nobody | an ordinary alert has the same window as a privacy prompt |
| the program of the log is not where macOS puts the name in the sentence | another prompt. A name in the app's own explanation does not count |
| the words are not those of the kind in the log | another prompt |
| hidden characters or mixed alphabets | a name that is made to look like another |
| low confidence | rarely says anything, see above |

With the picture doubled, 12 of the 14 prompts agreed. The two that did not are the Gatekeeper dialogs for which the log has only an ID. There the program cannot be confirmed, so by the rule of issue 0027 such a helper may not offer to approve them.

`TerminaI` with a capital i is found only because recognition reads it wrong. If it ever reads it right, all sources agree on a name that deceives a person. So the process, its path and its signature have to be shown as well.

### Not tested

- Other languages. The words that `Comparison` looks for are English and those of macOS 26.
- macOS 27, a Retina display, dark mode, larger text, and long names that macOS may shorten.
- Prompts for removable volumes, and the folders Documents and Downloads.
- Two prompts at once. Without a public way from an element to its window ID, place and size connect the two. That was unique here, with one prompt each.
- A Mac where the reader lacks one of the two permissions. The VM's image has both.

### To repeat it

`scripts/verify.sh --dir scripts/scenarios/research`, about ten minutes. For each prompt, `PromptReader` leaves `report.json` and a picture of the prompt's window in `build/vm/`. It runs only in a VM, presses nothing, and is not installed.

## Pressing

Tested on 2026-12-31 in the same kind of VM, with SIP on. The helper held Accessibility. Each case ran once. What counts is the answer that the asking app got, not that the window closed.

**With the screen unlocked, macOS protects no prompt from a program that holds Accessibility.** What stops a press is a password, a lock, or a kind without an allowing button. Nothing tells the asking app or the user that no person pressed.

| Kind | Allow | Deny |
|---|---|---|
| Camera, Microphone, Contacts, Calendar, Folder, Automation | works: `granted` | works: `denied` |
| Local Network | works: the log says `User responded with local network: 1` | works: `denied` |
| Accessibility request | **unsupported.** The button only opens System Settings, where a switch would have to be changed. It was not pressed | works: the window closes. The app is told nothing |
| Keychain item | **unsupported**, needs the password. Without it, `Allow` does nothing and the prompt stays. `Always Allow` was not tried | works: `denied` |
| Administrator password | **unsupported**, needs the password. Without it, `OK` does nothing and the prompt stays | works: `denied` |
| Gatekeeper, first start | works: macOS logs `Acknowledge` and lets the app start. The sample is a copy of FileMerge, which then crashed outside of Xcode; there was a crash report only after `Open` | works: macOS logs `Cancel`, and the app is ended |
| Gatekeeper, blocked and damaged | **there is no such button** | works: `Done` and `Cancel` close it. `Move to Trash` was not tried |

- All of this is the same for a press through Accessibility (`AXPress`) and for a simulated mouse click. For Local Network only the press was tried.
- **Behind a lock nothing could be pressed.** No button can be found there. One that was found before the lock gave the error -25202 (invalid element), and a click at its old place reached nothing. The request went on waiting.
- No password was typed and no switch was changed.

### When the prompt changes before the press

Just before the press, the helper reads the prompt again: window ID, owner process, all texts, and all buttons with their places. If anything differs, it presses nothing. That took 16 to 78 ms.

| Between the first look and the press | With the check | Without it |
|---|---|---|
| the camera's prompt was replaced by the microphone's | nothing pressed | **a click at the old place allowed the microphone.** A button found in the old window gave the error -25202, and nothing was pressed |
| the same words again, in a new window | nothing pressed | not tried |
| the screen was locked | nothing pressed | nothing happened, see above |

- **Never click at a place.** Prompts of one size have the same buttons at the same place. Pressing a button that was found through Accessibility is bound to its window.
- **The same words do not mean the same prompt.** Only the window ID told the second request from the first. The program behind it is known from the log for each window ID, so it does not have to be read again, which would take a second or more.
- **A gap remains** between the check and the press: 0.2 to 19 ms for the presses that worked. In that time a replaced window makes the press fail, going by the one case above. That was not shown for a change inside the same window, which was never seen.

### Not tested

- A helper without Accessibility. macOS is expected to refuse it, but the image grants it to the guest agent.
- macOS 27, other languages, and other versions of macOS 26. macOS may protect prompts better later.
- Several runs, or a busy Mac.

To repeat it: `scripts/verify.sh --dir scripts/scenarios/research pressing-gatekeeper pressing-changed pressing-allow pressing-deny`, about 20 minutes. `prompt-press` is compiled for the VM only and refuses to run elsewhere.
