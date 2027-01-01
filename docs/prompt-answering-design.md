# Should a helper answer permission prompts? A design to decide on

For Brennan, from [issue 0029](../issues/0029.md), 2026-12-31. Nothing here is built, and nothing will be without a decision. The evidence is in [prompt-answering-research.md](prompt-answering-research.md), from a VM with macOS 26.6.2.

## What the research found

- **No approval behind a lock.** There, Accessibility cannot read a prompt and no button can be pressed. A picture of it is possible only while the display is on (corrected on 2027-01-01, see [screen-pictures.md](screen-pictures.md)).
- **No approval when the sources disagree.** The log says who asks, and Accessibility says what the prompt says. If they do not fit, or one is missing, nothing is pressed.
- **The picture is for the person.** Text recognition reads `TerminaI` as `Terminal` with full confidence, so it decides nothing. A person is deceived by such a name too.
- **macOS does not protect unlocked prompts from a program with the Accessibility permission.** It could press Allow for the camera, the microphone, folders, contacts, calendars, automation and the local network, and Open for the first start of a downloaded app. The app that asked gets the same answer as from a person.

The last one is the heart of the matter: whoever controls such a helper controls these permissions on that Mac.

## The choice

| | A. Show only | B. Show, and Deny | C. Show, Deny and Allow |
|---|---|---|---|
| What you get | You are told at once what is asked and by whom. You answer at the Mac, or by Screen Sharing | Also: refuse from afar | Also: allow these eight kinds from afar |
| New permissions on each Mac | **none** for kind and program. Screen Recording for a picture | Accessibility | Accessibility and Screen Recording |
| If it is misused | somebody learns what is asked | a program is refused something, until you change it in System Settings. **But the helper's permission could still press Allow** | a program gets the camera or your files without you |
| Work | mostly done: `promptwatch`, Belfry and Batty | the helper, signing, and a way to answer that cannot be forged | the same, and more tests for each macOS version |

**Recommendation: A.** Build neither B nor C now.

- C saves one Screen Sharing session for each prompt. A prompt is normally answered once per app and then remembered, so that is seldom.
- It costs a program on every Mac that can press any button in any app, for as long as it is installed.
- It does not help in the most common case of an unattended Mac, which is a locked screen.
- B has nearly all the cost of C, because macOS has no permission for "Deny only". An unanswered prompt already gives nothing away.

If prompts often block work, first look at which ones. Permissions for a fixed set of apps can be granted once by hand.

## What no version could do

- Keychain items and administrator passwords: they need the password, and a helper never types one.
- Accessibility requests: they need a switch in System Settings, which a helper never changes.
- Apps that Gatekeeper blocks or calls damaged: there is no button to allow them.
- Anything behind a lock or while another user's session is in front.

## If you choose C anyway

### Parts

1. **A program of its own,** signed with Developer ID, owned by root, and started by launchd in the user's session. `promptwatch` keeps its rule that it never answers, and `shotd` gains nothing.
2. **The question appears on the Mac in front of you,** in Batty: kind, program, path, who signed it, the terminal it runs in, the exact text, and the picture beside it.
3. **The answer is signed by a key that an agent cannot use.** The key is in the Secure Enclave of the Mac in front of you, and each use asks for Touch ID. The helper knows its public half from a pairing that you do by hand. Belfry only carries the message. A "yes" from an agent's session counts for nothing.

### What is signed

One answer, for one prompt: Allow or Deny, the helper's random number for this question, the prompt's ID, a hash of all that was shown, and the time it ends. So it can be used once, only for that prompt, and only for two minutes. No answer means that nothing is pressed. There is no "always allow", and never a default.

### Just before pressing

The helper reads the prompt again. It presses only if all of this holds, and otherwise it presses nothing and says why:

- the screen is unlocked and the session is in front
- window ID, owner process, every text and every button are as they were shown
- the log names the program, it still runs with the same start time, and its signature is the one that was shown
- the kind is on the list of those that may be answered
- the button is found by its name through Accessibility, **never by its place**. In the test, a click at the old place allowed the microphone in answer to a question about the camera

### The record

For each question: what was shown, the answer and which key signed it, what was pressed, and whether macOS then logged the same answer. It goes to the system log and to a file that only root can change. Names of keychain items are left out.

## What could still go wrong

| | |
|---|---|
| **You approve the wrong thing** | The most likely failure. An agent can raise a genuine prompt at a moment when you expect one, or so many that you stop reading. No signature helps against that |
| **A name deceives you** | An app can call itself almost anything and write its own sentence into the prompt. The path and the signature help only if you read them |
| **The app is right, and what runs in it is not** | macOS grants a folder to the terminal app, not to the one command. After one Allow, every program in that terminal has it, agents too |
| **The helper is attacked** | A flaw in it gives its Accessibility permission to the attacker: all apps, all windows, all buttons. An agent that runs as you can send it anything and end it. An agent with administrator rights, as with `sudo` without a password, can replace its settings and the list of keys |
| **The Mac in front of you is taken over** | A program there could show you one thing and have you sign another. Touch ID proves that you were there, not what you saw |
| **The prompt changes in between** | Between the last check and the press there are a few milliseconds. In the one test, a replaced window made the press fail. That is not a proof |
| **macOS changes** | The names of buttons, the wording and the log lines are not documented. After an update the helper must refuse until it was tested again. Only 26.6.2 in English was tested |

**An agent does not need our helper for this.** Any terminal app that holds Accessibility can already press Allow in the same way, and so can everything that runs in it. That is worth a look on each Mac, whatever you decide: System Settings, Privacy & Security, Accessibility.

## What you would have to grant on each Mac

| | By hand, once for each Mac |
|---|---|
| A, without a picture | no privacy permission. The account must be an administrator's for the program's name. Turn on prompts in Belfry (`belfry prompts on`) |
| A, with a picture | also Screen Recording, for `shotd` or for the picture helper that Batty and Belfry plan ([issue 0039](../issues/0039.md)). macOS reminds you of it from time to time |
| B | Accessibility for the new helper, with an administrator's password in System Settings. The pairing of your key |
| C | as B, and Screen Recording |

There is no supported way to set these switches over SSH, and no helper may set them.

## To decide

1. **A, B or C?** Recommended: A.
2. With A: do you want the picture, which needs Screen Recording, or is the text from the log enough? Recommended: start without it.
3. Should the apps that hold Accessibility on your Macs be listed for you to check? It needs only a look at System Settings on each Mac.
