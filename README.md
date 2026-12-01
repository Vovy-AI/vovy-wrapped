# Vovy · Your Mac Wrapped

A year-in-review card for your Mac, made from how you actually use it: your top apps, app switches, open tabs, screenshots, storage left and coding sessions, plus a few light roasts.

It runs on your Mac. **Nothing is uploaded.** Read the code before you run it. It is about 500 lines of Python standard library and one shell script.

```bash
curl -fsSL https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.sh | bash
```

The script asks what you want to leave out. Then it draws three cards and opens a page where you pick the one you want to share:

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

## What it never does

- It never uploads anything. The only network requests are downloading these files and the cards' Google Fonts.
- It never writes file names, paths, URLs, page titles or message contents to the output. Only counts and app names.
- It never changes anything. Databases are copied to a temp folder and read from the copy.

Everything the card knows is in `~/vovy-wrapped/data.json`. The picker page also shows it under "Everything this card knows about you".

## Permissions

Screen Time data (`apps`) needs **Full Disk Access** for your terminal app: System Settings → Privacy & Security → Full Disk Access. Without it, the card is drawn from the other categories. If Chrome is open, macOS asks once whether the terminal may count its tabs. You can say no.

The cards are rendered with Chrome, Brave, Edge or Arc in headless mode. Without one of them you still get the live cards, and you can screenshot those.

## Files

```
wrapped.sh        entry point: fetch, ask, collect, render, open the picker
collect.py        the collector (stdlib only, runs with /usr/bin/python3)
picker.html       choose-your-card page
styles/           the three card designs (+ desktop-pc.html for the coming Windows version)
fixtures/         sample data used for development and the README images
dev/render.sh     render all styles against a fixture: dev/render.sh fixtures/mac-designer.json
```

Run it from a checkout with `bash wrapped.sh`. It uses the local files instead of downloading them.

## Vovy

[Vovy](https://vovy.ai) is an AI that uses your computer for you. It can run your builds, catch you up on Slack and clean up your disk. The suggestions on your card are things it can actually do.

MIT licensed.
