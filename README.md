# Vovy · Your Mac (or PC) Wrapped

A year-in-review card for your computer, made from how you actually use it: your top apps, app switches, open tabs, screenshots, storage left and coding sessions, plus a few light roasts.

It runs on your computer. **Nothing is uploaded.** Read the code before you run it: one collector and one launcher per platform.

**Mac** (Terminal):
```bash
curl -fsSL https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.sh | bash
```

**Windows** (PowerShell, no admin needed):
```powershell
irm https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.ps1 | iex
```

The script asks what you want to leave out. Then it draws three cards, saves them to your Downloads folder, and opens a page where you pick the one to share:

| Minimal | About This Mac | Holo Card |
|---|---|---|
| ![](examples/minimal.png) | ![](examples/desktop.png) | ![](examples/holo.png) |

*The examples use sample data from `fixtures/`.*

## Leave things out

Each category you leave out is **never read**. It isn't read and then hidden.

| category | what it reads | what ends up in the card |
|---|---|---|
| `apps` | Screen Time database (`knowledgeC.db`) | top 5 apps + hours, app switches, peak hour |
| `browser` | Firefox session file, Chrome/Firefox/Arc history (timestamps only), Chrome tab count via AppleScript if Chrome is open | open tab count, page-visit counts |
| `files` | the item list of `~/Downloads` and `~/Desktop` | counts: unopened downloads, screenshots |
| `system` | `diskutil`, uptime, battery cycle count, `/Applications`, Spotlight for `node_modules` | storage left, days since restart, unused apps |
| `coding` | Claude Code transcripts (`~/.claude/projects`, timestamps + prompt counts only), Codex session count, terminal/editor hours | sessions, prompts, terminal hours |
| `night` | nothing extra | removes everything about after-midnight activity |

Choose them in the prompt, or pass them as flags:

```bash
curl -fsSL https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.sh | bash -s -- --exclude browser,night
```

Other flags: `--yes` (skip the question), `--no-open`.

On Windows, set the same options as environment variables first:

```powershell
$env:VW_EXCLUDE="browser,night"; irm https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.ps1 | iex
```

### Windows sources

Windows has no Screen Time, so `collect.ps1` uses what Windows already keeps for your account:

| category | Windows source |
|---|---|
| `apps` | UserAssist in your registry (focus time and focus count per app, kept since your Windows profile was created) |
| `browser` | Firefox session file for tabs; Chrome / Edge / Brave / Vivaldi / Firefox history counts, read with Windows' built-in SQLite (`winsqlite3.dll`) |
| `files` | item lists of Downloads, Desktop, Pictures\Screenshots and Videos\Captures |
| `system` | system drive space, last boot time, battery cycle count, installed-programs list, `node_modules` in common code folders |
| `coding` | the same Claude Code / Codex counts as on Mac, plus hours in terminals and editors |

On Windows, "hours" cover the time since your profile was created, not a fixed window. Chrome and Edge tab counts are not available yet. "Never opened" downloads only appear if Windows tracks file access times.

## What it never does

- It never uploads anything. The only network requests are downloading these files and the cards' Google Fonts.
- It never writes file names, paths, URLs, page titles or message contents to the output. Only counts and app names.
- It never changes anything. Databases are copied to a temp folder and read from the copy.

Everything the card knows is in `~/vovy-wrapped/data.json`. The picker page also shows it under "Everything this card knows about you".

## Permissions (Mac)

Screen Time data (`apps`) needs **Full Disk Access** for your terminal app: System Settings → Privacy & Security → Full Disk Access. Without it, the card is drawn from the other categories. If Chrome is open, macOS asks once whether the terminal may count its tabs. You can say no.

The cards are rendered with Chrome, Brave, Edge or Arc in headless mode (on Windows, Edge, which is always installed). Without one of them you still get the live cards, and you can screenshot those.

## Files

```
wrapped.sh        Mac entry point: fetch, ask, collect, render, save to Downloads, open the picker
collect.py        Mac collector (stdlib only, runs with /usr/bin/python3)
wrapped.ps1       Windows entry point, same steps (renders with Edge)
collect.ps1       Windows collector (Windows PowerShell 5.1+, no admin)
picker.html       choose-your-card page
styles/           the three card designs (desktop-mac.html / desktop-pc.html per platform)
fixtures/         sample data used for development and the README images
dev/render.sh     render all styles against a fixture: dev/render.sh fixtures/mac-designer.json
```

Run it from a checkout with `bash wrapped.sh`. It uses the local files instead of downloading them.

## Vovy

[Vovy](https://vovy.ai) is an AI that uses your computer for you. It can run your builds, catch you up on Slack and clean up your disk. The suggestions on your card are things it can actually do.

MIT licensed.
