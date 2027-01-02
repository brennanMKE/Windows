# What a picture of the screen shows

Results for [issue 0039](../issues/0039.md), which are the experiments E2 to E5, E7 and E8 of [Batty's plan](https://github.com/brennanMKE/Batty/blob/main/docs/design/server-screenshots.md) for a view of a server's screen.

Tested on 2027-01-01 in a VM with macOS 26.6.2, in English, with one display without Retina. The pictures were taken with ScreenCaptureKit by a stand-in, `scripts/guest/screen-picture.swift`, and **not by Belfry's helper**, which did not exist yet. Most cases were tried once.

**Whether the display is on decides, and not the lock.** With the display on, one prompt's window can be taken behind a lock too. With the display off, nothing can be taken.

| | The whole display | One prompt's window |
|---|---|---|
| Unlocked | everything on it, all 14 prompts tried, also keychain items and passwords | works, all 14 |
| Locked, display on, prompt from before the lock | only the lock screen | **works**: camera, keychain item, administrator password, Accessibility |
| Locked, display on, prompt raised behind the lock | only the lock screen | **works, at full size**: all 11 tried |
| Display off | no picture: ScreenCaptureKit lists no display | no picture, error -3811, for prompts from before and after |
| Screen saver | the screen saver | not tried |
| Login window in front of the user's session | **the user's own desktop with the prompt**, not the login window | works, administrator password |

- **E2, who may take one:** a child and a grandchild of the program that has Screen Recording can, without a grant of their own. The same tool started by an app without it, or by launchd, got error -3801, **and macOS showed its dialog** ("… would like to record this computer's screen and audio").
- **E4, tiny windows:** a prompt of `UserNotificationCenter` or `CoreServicesUIAgent` that is raised while the display is off has 4 × 4 points. It has its full size once the display is on, with or without an unlock.
- **The display does not stay on behind a lock.** It went off after 15 seconds to a minute, also with `caffeinate -d` or `caffeinate -u` running. `caffeinate -u` turned it on again, sometimes only when repeated, and a lock that needs a password stayed.
- **E5, display off:** `CGGetOnlineDisplayList` still has the display, and `CGDisplayIsAsleep` says that it sleeps. So this can be told apart from a Mac without a display. Taking a picture did not turn the display on.
- **E5, idle:** with the display set to go off after a minute, it went off after 72 seconds, and also after 72 seconds with a picture every 5 seconds. So pictures do not keep it on. With a power assertion for the display (`caffeinate -d`) it was on and unlocked after 240 seconds, when the test ended.

## Cost (E7)

In the VM with its virtual graphics, as JPEG with quality 0.6. Real hardware has to be measured.

| Size | One picture, in a new process | Processor time for it | Each further one, every 5 s | Most memory |
|---|---|---|---|---|
| 1600 × 1000 | 0.10 to 0.14 s | 0.04 s | about 0.01 s of processor time | 35 MB |
| 3200 × 2000 | 0.17 to 0.19 s | 0.09 to 0.10 s | 0.02 to 0.03 s of processor time | 55 MB |

## Size and legibility (E8)

A display of 3200 × 2000 pixels showed made-up words in four sizes. 22 and 26 pixels are what 11 and 13 points are on a Retina display. The numbers are the share of words that text recognition read right, in percent. That is a stand-in for a person's eye, and a person may read more.

"Window" is a window with text over 60% of the width and height, on the ordinary desktop. "Full" is a screen full of text, the worst case.

| Picture | Content | Format | Size | 11 px | 13 px | 22 px | 26 px |
|---|---|---|---|---|---|---|---|
| 1600 × 1000 | window | not compressed | | 1 | 60 | 98 | 100 |
| | window | JPEG 0.4 / 0.6 / 0.8 | 197 / 309 / 434 KB | 1 | 35 / 57 / 62 | 98 to 100 | 100 |
| | window | HEIC 0.4 / 0.6 / 0.8 | 140 / 209 / 269 KB | 0 to 1 | 44 / 52 / 59 | 98 to 100 | 100 |
| | window | JPEG, at most 150 KB | 146 KB | 0 | 7 | 100 | 99 |
| | window | HEIC, at most 150 KB | 146 KB | 0 | 46 | 100 | 100 |
| | full | JPEG, at most 150 KB | **197 KB at the lowest quality** | 1 | 0 | 99 | 98 |
| | full | JPEG, at most 300 KB | 298 KB | 1 | 11 | 100 | 100 |
| | full | HEIC, at most 150 KB | 149 KB | 1 | 1 | 99 | 98 |
| 3200 × 2000 | window | JPEG 0.4 / 0.6 / 0.8 | 708 / 1061 / 1450 KB | 100 | 100 | 100 | 100 |
| | window | HEIC 0.4 / 0.6 / 0.8 | 489 / 661 / 804 KB | 100 | 100 | 100 | 100 |
| | window | JPEG, at most 300 KB | **402 KB at the lowest quality** | 84 | 100 | 100 | 100 |
| | window | HEIC, at most 150 KB | 143 KB | 33 | 99 | 100 | 100 |
| | window | HEIC, at most 300 KB | 286 KB | 98 | 100 | 100 | 100 |
| | full | JPEG, at most 300 KB | **775 KB at the lowest quality** | 84 | 100 | 100 | 100 |
| | full | HEIC, at most 300 KB | 279 KB | 4 | 92 | 100 | 99 |

- **For a Retina server, 150 KB is enough** at 1600 × 1000 in either format, except that JPEG does not get that small for a screen full of text.
- **For a display without Retina,** small text is lost by making the picture smaller, and not by the format.
- **HEIC reads better at the same size,** and only HEIC keeps 3200 × 2000 within 300 KB.

## Belfry's helper

`belfry-screen` of Belfry's issue 0282, a debug build with SHA-256 `df249f7e…`, on macOS 26.6.2. Each answer is from one run, and the costs from three.

| State | It says | A file |
|---|---|---|
| Unlocked, also with a camera prompt, whose text can be read | `ok` | yes |
| The same screen again, with `--if-not` and the hash | `unchanged` | no |
| Display off | `asleep`, and the display stays off | no |
| Locked, display on | `locked` | no |
| Login window in front | `locked` | no |
| Screen saver, which also locked the screen | `locked` | no |
| Without the permission, started by launchd | `noPermission`. No dialog, while the stand-in started the same way raised one | no |

| Box and format | Picture | Bytes | Seconds | Processor | Peak memory |
|---|---|---|---|---|---|
| 1600 × 1000 HEIC | the same | 134 KB | 0.18 to 0.37 | 0.05 to 0.08 s | 24 MB |
| 1600 × 1000 JPEG | the same | 117 KB | 0.13 to 0.17 | 0.05 s | 18 MB |
| 3200 × 2000 HEIC | the same, but blocky | 108 KB | 0.32 to 0.37 | 0.11 to 0.12 s | 71 MB |
| 3200 × 2000 JPEG | 1600 × 1000 | 128 KB | 0.21 to 0.25 | 0.13 s | 55 MB |

The first picture in a new clone took 0.6 to 2.3 s. Not tried with the helper: prompts other than the camera's, a screen saver without a lock, several displays.

## Not tested

macOS 27, two displays or none, an unlock with a password, another user's session in front, and real hardware. Belfry's helper itself.

## Run it again

`scripts/verify.sh --dir scripts/scenarios/research picturing-who picturing-unlocked picturing-locked picturing-unlock picturing-states picturing-idle picturing-cost picturing-formats`. The results are in `results.jsonl` of each scenario's folder, with the pictures. They are not committed.
