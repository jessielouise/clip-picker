# clip-picker

A [Claude Code](https://claude.com/claude-code) skill for Fortnite players on Windows with
NVIDIA graphics. It looks through the automatic **NVIDIA app Highlights** kill clips, picks
your best one, saves it out of the Temp folder before Windows cleans it up, and can join
back-to-back kills into a single reel.

## Requirements

- Windows 10 or 11 with Windows PowerShell 5.1 (built in).
- An NVIDIA GPU with the **NVIDIA app** installed and **Highlights turned on** for your game
  (NVIDIA app → Settings / Overlay → Highlights; enable it for Fortnite, including
  eliminations).
- [Claude Code](https://claude.com/claude-code).
- ffmpeg:

  ```powershell
  winget install --id Gyan.FFmpeg -e
  ```

  You don't need to restart your terminal; the scripts search the WinGet folder.

## Install

**Quickest:** extract `clip-picker.zip` into `%USERPROFILE%\.claude\skills\` (the zip already
contains a `clip-picker` folder), then go to step 3.

1. Download or clone this repository.
2. Copy the folder to `%USERPROFILE%\.claude\skills\clip-picker`, so that
   `%USERPROFILE%\.claude\skills\clip-picker\SKILL.md` exists. In PowerShell, from the
   repository folder:

   ```powershell
   $dest = "$env:USERPROFILE\.claude\skills\clip-picker"
   New-Item -ItemType Directory -Force -Path $dest | Out-Null
   Copy-Item -Recurse -Force SKILL.md, player.md, scripts $dest
   ```

3. Open `player.md` in that folder and fill in your gamertag, main games, Discord upload
   tier and any preferences. It is optional, but the gamertag helps Claude spot your lines
   in the kill feed.
4. Start a new Claude Code session so the skill is picked up.

To rebuild the zip yourself, copy the skill files into a folder named `clip-picker` and zip
that folder, so the archive has `clip-picker\SKILL.md` at its top:

```powershell
$tmp = Join-Path $env:TEMP 'clip-picker-zip'
New-Item -ItemType Directory -Force -Path "$tmp\clip-picker" | Out-Null
Copy-Item -Recurse -Force SKILL.md, player.md, README.md, scripts "$tmp\clip-picker"
Compress-Archive -Force -Path "$tmp\clip-picker" -DestinationPath clip-picker.zip
```

## Example prompts

- "pick my best clip"
- "what was my best kill tonight?"
- "rank my Fortnite highlights from the last 3 hours"
- "make a reel of my back-to-back kills"
- "make that reel small enough for Discord"
- "where did my NVIDIA clips go?"

## What's inside

| File | What it does |
|---|---|
| `SKILL.md` | Workflow and the epic-elimination rubric Claude follows. |
| `player.md` | Your profile template (gamertag, games, Discord tier, preferences). |
| `scripts/common.ps1` | Shared helpers: finds ffmpeg, reads NVIDIA's folders from the registry, parses clip names. |
| `scripts/grab-frames.ps1` | Finds recent clips and makes a contact sheet plus two end frames per clip; spots kill streaks. |
| `scripts/save-clip.ps1` | Copies clips to `Videos\NVIDIA\<Game>\` and checks the copy. Never moves or deletes. |
| `scripts/make-reel.ps1` | Joins kills into one video with exact cuts, trimming dead time and overlap. `-TargetMB` for Discord. |

Scratch frames go to `%TEMP%\clip-picker\` and are deleted by Claude after each review.

## Limits

- Claude judges clips from **still frames**, not playback. It reads a contact sheet per clip
  and two full-size frames near the end, which catches the kill feed, XP pops, captions and
  HUD well, but can miss what happens between frames. Watch the top one or two yourself.
- **NVIDIA only** for now. AMD ReLive, Xbox Game Bar and Medal clip folders are a future idea.
- Tuned for **Fortnite**'s HUD and NVIDIA's Elimination / Eliminated clip names. Other games
  with Highlights will be found and can be saved or joined, but the rubric is Fortnite-specific.
- Unsaved Highlights live in Temp; if Windows has already cleaned them up, they're gone.
