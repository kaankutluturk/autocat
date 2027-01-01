<div align="center">
<img src="assets/autocat.png" width="120" alt="AutoCat">

# AutoCat

**A compact automation helper for Bongo Cat.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20macOS-0078D6)
[![Latest release](https://img.shields.io/github/v/release/kaankutluturk/autocat)](https://github.com/kaankutluturk/autocat/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/kaankutluturk/autocat/total)](https://github.com/kaankutluturk/autocat/releases)

</div>

---

AutoCat is a compact utility for Bongo Cat on Windows and macOS. It automates
clicking and emoting, collects and stacks gifts, claims PawPass rewards you have
already earned, and exchanges duplicate cosmetics and emotes. AutoCat calls
Bongo Cat's own functions directly instead of simulating mouse or keyboard
input, and it never replaces or modifies any installed Bongo Cat file. The menu
sizes itself to your display, and its accent color is yours to pick.

## Download and run

Bongo Cat can already be running or not when you open AutoCat.

### Windows

Download `autocat.exe` from the [latest release](https://github.com/kaankutluturk/autocat/releases/latest)
and run it. It's a single self-contained file: no installer, no separate DLL,
nothing else to place alongside it. AutoCat attaches to the game automatically.

### macOS

You need macOS 13 or later. The same download runs on Apple silicon and Intel
Macs.

1. Download and unzip [autocat-mac.zip](https://github.com/kaankutluturk/autocat/releases/download/v1.3.2-mac/autocat-mac.zip),
   then open `AutoCat.app`.
2. macOS blocks it the first time because it is not notarized by Apple. Allow it
   in System Settings > Privacy & Security, then open it again.
3. Start Bongo Cat. When the footer reads `waiting for component`, click
   **attach** and enter your Mac password in the macOS dialog.

Attaching is needed once each time the game starts. macOS asks for the password
because loading code into another app needs administrator rights; AutoCat never
sees it. On Apple silicon, Bongo Cat must not be set to open using Rosetta.

## Updating

**Windows.** Starting with 1.3.0, AutoCat checks for signed updates when it
opens. Click the update notice to download; when it is ready, close Bongo Cat
and click **install and restart**. AutoCat replaces its own file, keeps the
previous version for a day in case it is needed, and starts paused. Your settings
carry over.

Older copies need one manual upgrade: close both apps and replace `autocat.exe`.
Future updates use the same stable download channel. Protected or linked folders
may require a manual replacement; AutoCat does not request administrator access
on Windows.

**macOS.** AutoCat checks for a new version when it opens. Click the notice to
open its download page, replace `AutoCat.app` with the new one, then restart
Bongo Cat: the old version stays loaded in the game until it closes.

## First launch and controls

AutoCat starts paused. While it is paused it does not click, emote, collect
gifts, claim PawPass rewards or exchange anything. Insta Gift is the one
exception: if it is checked, it stays armed while paused. Your checkboxes are
remembered between launches, so pressing resume starts everything you left on.

| Default binding | Windows | macOS |
|---|---|---|
| Show or hide the menu | Insert | F6 |
| Pause or resume | Home | F7 |

Both are rebindable in the Misc tab: click a binding, then press the key (with or
without modifiers), mouse button or wheel direction you want, with the menu in
front. AutoCat only reacts to the inputs you have bound.

On a Mac keyboard where the F-keys control brightness and sound, hold fn. A plain
letter or number needs ctrl, alt or cmd with it, and other apps stop receiving a
key you bind.

On Windows the menu has a taskbar button while it is visible, and AutoCat keeps
an icon in the notification area while it runs: click it to show or hide the
menu, or right-click it for show or hide and unload. Running `autocat.exe` again
brings the existing menu forward instead of opening a second copy. On macOS the
icon is in the menu bar.

## The tabs

| Tab | What it does |
|---|---|
| Auto Clicker | Auto clicking (1 to 200/sec) and auto emoting (1 to 100/sec, reusable equipped emotes only, no consumables) toggle independently and share the one pause/resume button. |
| Automation | Auto Collect submits eligible normal and emote gift claims. Auto Claim PawPass claims PawPass rewards you have already earned. Auto-slot + Exchange trades real eligible duplicate cosmetics and emotes and never touches a slot you filled manually. All three wait while AutoCat is paused. |
| Experimental | Insta Gift, buttons that open one normal or emote gift right away, the current normal and emote token balances, and an estimate of the next token. |
| Theme | Pick your own accent color with a color wheel or a hex code. |
| Misc | Key bindings, reset settings, unload, and Extreme Rates. |

**Insta Gift and Auto Collect.** Steam grants normal and emote gift tokens at
intervals that aren't defined, and each balance can accumulate up to 10. The
game also makes you wait out a timer before claiming a gift you're otherwise
eligible for. Insta Gift removes that wait; Auto Collect submits the actual
claim. Used together, they let you spend a token backlog you already earned
back to back and stack the resulting chests, instead of checking in every
few minutes. This automates existing eligibility. It doesn't manipulate
tokens.

To pick which kind you open, use **open normal gift** or **open emote
gift** under Insta Gift instead. Each press skips that gift's timer and claims
one chest with a token you already have, even while AutoCat is paused.

## Display and appearance

On Windows the menu follows both your scaling setting and your screen
resolution. If you change either while AutoCat is open, or drag the menu to a
monitor with different scaling, it resizes on its own.

The **theme** tab sets the accent color used for the logo, highlights, and
sliders. Pick one on the color wheel or type a hex code; **reset** brings back
the original. Reset Settings in the Misc tab restores it too.

## Settings and logs

Settings save automatically a moment after you change them, and again when
you hide the menu or unload. Where AutoCat runs from makes no difference:

| | Windows | macOS |
|---|---|---|
| Settings | `Documents\AutoCat\settings.xml` | `~/Library/Application Support/AutoCat` |
| Logs | `Documents\AutoCat\logs\` | `~/Library/Logs/AutoCat` |

Right-click the status footer to open the logs folder, copy the current session
ID, or copy a full diagnostic summary. Logs stay on your machine and are never
uploaded automatically.

## Limitations

- A gift claim still needs a real token, enough tap funds, and Steam's
  approval. AutoCat can read and spend existing tokens; it can't create or
  refill them, change their grant interval, or raise the balance cap.
- A PawPass claim needs a reward you have actually earned on a track you own.
  AutoCat can't unlock the premium pass, add progress, or claim anything the
  game would not let you claim yourself.
- Extreme Rates raises the values you can request, not what the game can
  actually deliver.
- A Bongo Cat update may require a matching AutoCat release.
- A key press shorter than about 15 milliseconds, as some macro tools send, can
  be missed by a binding.
- On Windows, resizing while open needs Windows 10 version 1703 or later. On
  older versions the menu is sized once, when AutoCat starts.
- On macOS, unloading AutoCat stops it but leaves its component in the game until
  the game restarts.

## Reporting a problem

Attach the session log from the logs folder above, note whether you use Windows
or macOS, roughly when it happened and what was enabled, and open an issue on
GitHub. Check the log yourself before sharing it.

## Building from source

### Windows

You need 64-bit Windows with Windows PowerShell and the .NET Framework 4
compiler (`csc.exe`, part of Windows), plus an installed copy of Bongo Cat,
whose game assemblies the runtime component is compiled against. From the
repository folder:

```powershell
.\build.ps1
```

Pass `-GameDirectory` if Bongo Cat is not in the default Steam location. The
build writes `bin\autocat.exe`, with the runtime component embedded in it.
`.\package.ps1` checks the executable, copies it to `outputs\` (or to the
folder you give with `-OutputDirectory`) and prints its SHA-256.

**Running the tests.** None of these start Bongo Cat or attach to it, and none
contacts the internet. `--ui-test` needs an interactive Windows desktop. Run
them from the repository folder after building:

```powershell
bin\autocat.exe --self-test C:\full\path\self-test.txt
bin\autocat.exe --ui-test C:\full\path\ui-test.txt
experiments\diagnostics\Test.ps1
experiments\diagnostics\Test-WorkerDiagnostics.ps1
experiments\Test-PawPass.ps1
experiments\Test-Packaging.ps1
```

`--self-test` and `--ui-test` write PASS lines (or a FAIL line and a non-zero
exit code) to the file you name, which should be a full path. The PowerShell
suites write their build products and results to `test-output\`, which git
ignores; each ends with an error if anything fails. They compile small stand-ins
for the game's types, so they check AutoCat's own logic, not how the real game
behaves. `Test-Packaging.ps1` needs the built `bin\autocat.exe`.

### macOS

You need Apple's Command Line Tools, the .NET SDK for its C# compiler, and an
installed copy of Bongo Cat for Mac. From the repository folder:

```sh
macos/build.sh
```

Pass the path to `BongoCat.app` if it is not in the default Steam folder, and set
`DOTNET=/path/to/dotnet` if `dotnet` is not on your PATH. The build writes
`bin/AutoCat.app` and `bin/autocat-mac.zip`, and runs the app's own checks.

---

<div align="center">

Licensed under [MIT](LICENSE).

</div>
