# clip-picker

A [Claude Code](https://claude.com/claude-code) skill that finds your best game clips on
Windows and macOS, works out the exact moment of each kill, and turns them into tight videos: reels
and session recaps with slow-mo, transitions, captions and your own music, vertical 9:16
copies for TikTok / YouTube Shorts, and thumbnails. It remembers what it has already
reviewed, keeps a personal-bests board, and can auto-save new clips before Windows cleans
them up. Built around Fortnite, with ranking guides for Valorant, CS2, Apex, Call of Duty,
Overwatch 2, Marvel Rivals and more.

Works with **NVIDIA app Highlights**, **AMD ReLive**, **Xbox Game Bar**, **Medal** and **OBS**
on Windows, and with **OBS** and **macOS screen recordings** on a Mac.

## Contents

- [Requirements (Windows)](#requirements-windows)
- [Requirements (Mac)](#requirements-mac)
- [Install](#install)
- [Check it works](#check-it-works-1-minute)
- [Example prompts](#example-prompts)
- [What's inside](#whats-inside)
- [How kill detection works](#how-kill-detection-works)
- [Limits](#limits)

## Requirements (Windows)

- Windows 10 or 11 with Windows PowerShell 5.1 (built in).
- [Claude Code](https://claude.com/claude-code).
- ffmpeg:

  ```powershell
  winget install --id Gyan.FFmpeg -e
  ```

  You don't need to restart your terminal; the scripts search the WinGet folder.
- A clip recorder:
  - **NVIDIA app** with Highlights on for your game (NVIDIA app → Settings → Highlights,
    including eliminations). Auto kill clips, and the most accurate (clip names say kill
    vs death). Also gives fast NVENC encoding.
  - **AMD Software (ReLive)** instant replay, **Xbox Game Bar** (Win+Alt+G) or **Medal**.
    These clip what you save; kill moments are found from the sound.

## Requirements (Mac)

- macOS with [Homebrew](https://brew.sh).
- [Claude Code](https://claude.com/claude-code).
- PowerShell 7 and ffmpeg (the scripts are shared with Windows and run in PowerShell 7):

  ```bash
  brew install --cask powershell
  brew install ffmpeg
  ```

- A clip recorder:
  - **OBS Studio** with the replay buffer: Settings → Output → Replay Buffer (on, about 30 s),
    Settings → Hotkeys → "Save Replay", then "Start Replay Buffer" while you play. Press the
    hotkey after a good kill and the last 30 s land in your Movies folder.
  - Or **Cmd+Shift+5** screen recording (saved to the Desktop unless you picked another folder).

  This also covers games you play through cloud gaming in a browser or app.

On a Mac, saved clips and reels go to `Movies/Clips/<Game>`, and history to
`~/Library/Application Support/clip-picker`. Hardware encoding uses Apple's VideoToolbox on
Apple-silicon Macs. Auto-save and Temp cleanup are Windows-only (they're for NVIDIA
Highlights), so they don't apply.

## Install

**Mac:** from a clone of this repository (or the unzipped `clip-picker.zip` from the [latest release](https://github.com/jessielouise/clip-picker/releases/latest)):

```bash
mkdir -p ~/.claude/skills/clip-picker
cp -R SKILL.md player.md scripts tests ~/.claude/skills/clip-picker/
```

**Windows, quickest:** download `clip-picker.zip` from the [latest release](https://github.com/jessielouise/clip-picker/releases/latest) and extract it into `%USERPROFILE%\.claude\skills\` (the zip already
contains a `clip-picker` folder).

Or on Windows from a clone of this repository, in PowerShell:

```powershell
$dest = "$env:USERPROFILE\.claude\skills\clip-picker"
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Copy-Item -Recurse -Force SKILL.md, player.md, scripts, tests $dest
```

Then start a new Claude Code session and say:

> **set up clip picker**

Claude checks ffmpeg, your graphics card and where your clips are, then asks a few quick
questions in one message (gamertag, games, recorder, Discord limit, reel style) and fills in
`player.md` for you. You can also edit `player.md` by hand.

To build the zip for a release, copy the skill files into a folder named `clip-picker` and zip that
folder, so the archive has `clip-picker\SKILL.md` at its top:

```powershell
$tmp = Join-Path $env:TEMP 'clip-picker-zip'
New-Item -ItemType Directory -Force -Path "$tmp\clip-picker" | Out-Null
Copy-Item -Recurse -Force SKILL.md, player.md, README.md, scripts, tests "$tmp\clip-picker"
Compress-Archive -Force -Path "$tmp\clip-picker" -DestinationPath clip-picker.zip
```

## Check it works (1 minute)

After installing, run the test kit once:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\clip-picker\tests\run-tests.ps1"
```

On a Mac:

```bash
pwsh -NoProfile -File ~/.claude/skills/clip-picker/tests/run-tests.ps1
```

It makes small fake clips (a test pattern with a loud "kill" at a known second) in a
throwaway folder and runs every script against them: kill detection, frames, streaks,
saving, reels with slow-mo, captions, music and vertical copies, the size target, history,
the bests board, auto-save and cleanup. Your real clips, Videos folder, history and Recycle
Bin / Trash are never touched. It prints PASS / FAIL / WARN for about 80 checks and saves a
full report as `clip-picker-test-report.txt` in your temp folder (it prints the path); send that
file along when reporting a problem. A WARN for "libx264, not a hardware encoder" is normal
without an NVIDIA card or on an Intel Mac.

Options: `-Keep` keeps the test folder to look at the videos, `-Shell pwsh` runs the scripts in
PowerShell 7 on Windows, `-IncludeScheduledTask` also adds and removes the auto-save scheduled
task (Windows).

Or just tell Claude "test clip picker".

## Example prompts

- "set up clip picker"
- "pick my best clip" / "what was my best kill tonight?"
- "rank my Valorant clips from the last 3 hours"
- "make a reel of my back-to-back kills with slow-mo"
- "make a recap of tonight's best kills with captions and my music (D:\Music\track.mp3)"
- "anything good since last time?"
- "show me my personal bests"
- "make that a vertical for TikTok" / "give it a thumbnail"
- "make it small enough for Discord"
- "where did my clips go?"
- "auto-save my clips" / "turn auto-save off"
- "clear the old clips out of Temp" / "delete the last hour of clips" / "delete everything from Saturday night"
- "pick my best kill from last weekend"

## What's inside

| File | What it does |
|---|---|
| `SKILL.md` | Setup flow, workflow and the epic-elimination rubric Claude follows. |
| `player.md` | Your profile (gamertag, games, recorder, Discord limit, reel style). |
| `scripts/common.ps1` | Shared helpers: finds ffmpeg and recorder folders, parses clip names, detects kill moments. |
| `scripts/check-setup.ps1` | Read-only check: ffmpeg, GPU, recorder folders with clip counts, player.md. |
| `scripts/grab-frames.ps1` | Finds clips, detects each kill moment, makes a contact sheet, kill frame, kill strip and end frame per clip; spots kill streaks. |
| `scripts/frame-at.ps1` | Stills at chosen times, to double-check a kill or pick a thumbnail. |
| `scripts/save-clip.ps1` | Copies clips to `<save folder>\<Game>\` and checks the copy. Never moves or deletes. |
| `scripts/make-reel.ps1` | Cuts around each kill (no dead time): slow-mo, transitions, captions, music, vertical 9:16, thumbnail, Discord size target; recap ordering. |
| `scripts/history.ps1` | Rates clips, shows recent activity, and builds the personal-bests page (`clip-picker personal bests.html` in your save folder). |
| `scripts/autosave.ps1` | Copies new NVIDIA Highlights out of Temp (never deletes). Run by a Claude Code start-up hook or a scheduled task. |
| `scripts/install-autosave.ps1` | Adds, checks or removes the optional "clip-picker autosave" scheduled task (current user, no admin). |
| `tests/run-tests.ps1` | The test kit: fake clips in a sandbox, every script checked, PASS / FAIL report. |
| `scripts/clean-temp.ps1` | Lists Temp clips (older than N days, the last N minutes / hours / days, any date range, or chosen ones) and deletes them only when you say yes, to the Recycle Bin. |

History (what was reviewed, rated, saved, deleted) and board thumbnails live in
`%LOCALAPPDATA%\clip-picker\`, so they survive updating the skill.

Saved clips and reels go to the NVIDIA app's save folder (usually `Videos\NVIDIA\<Game>`), or
`Videos\Clips\<Game>` if you don't use the NVIDIA app. Scratch frames go to
`%TEMP%\clip-picker\` and are deleted after each review.

## How kill detection works

Each clip's audio is scanned in 50 ms steps for the sharpest jump in loudness (the shot and
the elimination sound), favouring the part of the clip where recorders put the kill. Claude
then checks a strip of frames around that moment for the elimination pop or the new kill
feed line, and corrects the time if needed. Reels are cut a few seconds before each kill
(`-Lead`) to just after it (`-Tail`), and close kills play on as one continuous shot.

## Limits

- Claude judges clips from **still frames**, not playback. Watch the top one or two yourself.
- Kill detection uses **sound plus a visual check by Claude**, not text recognition. Loud
  moments that aren't kills (explosions, music, voice chat in the recording) can fool the
  sound scan; the strip check is there to catch that. Clips with no game audio fall back to
  85% of the way through.
- Only NVIDIA clip names say kill or death. AMD, Xbox and Medal clips are treated as
  "a clip with a kill in it"; long manual recordings work but the kill detection only looks
  at the second half.
- The AMD, Xbox, Medal, OBS and macOS screen-recording folders are the usual defaults. If you moved them, put the folder
  in `player.md`.
- The rubric is most detailed for Fortnite's default HUD; other games use shorter guides.
- Clip cleanup only touches Temp (NVIDIA Highlights), never saved folders, and always asks first.
- Auto-save is NVIDIA-only (the other recorders already save to a normal folder) and is only
  set up when you ask. The scheduled task may flash a console window briefly when it runs.
- Music: use tracks you have the rights to; TikTok, YouTube and Instagram may mute or block
  copyrighted songs. Captions need Impact or Arial Bold (in `C:\Windows\Fonts` on Windows,
  `/System/Library/Fonts/Supplemental` or `/Library/Fonts` on a Mac).
- Mac support has not yet been run on a real Mac. Run the test kit first and send the report
  if anything fails. Auto-save and Temp cleanup don't apply on a Mac; hardware encoding needs
  an Apple-silicon Mac (Intel Macs fall back to libx264, which is slower but works).

## License

[MIT](LICENSE)
