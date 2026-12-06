---
name: clip-picker
description: Reviews NVIDIA app Highlights clips (auto-recorded kills) on Windows, ranks them with an epic-elimination rubric, saves the best one out of the Temp folder, and joins back-to-back kills into one reel with ffmpeg. Use when the player asks to pick, rank, review or find their best clip, kill, play or highlight ("what was my best kill tonight?", "any good clips?"), wants a montage, reel or compilation of several kills or a streak, wants a clip small enough for Discord, or asks where their NVIDIA / ShadowPlay / Highlights clips went.
---

# Clip picker

NVIDIA app Highlights saves an automatic ~20 s clip around every kill (and death) into a
**TEMP** folder, `%LOCALAPPDATA%\Temp\Highlights\<Game>\`. Clips stay there only until temp
cleanup wipes them; they reach the save folder (usually `Videos\NVIDIA`) only if saved.
This skill finds them, looks at stills from each one, picks the best, saves it safely, and
can stitch a streak of kills into one video.

Filenames look like `Fortnite 2026.12.05 - 22.57.27.15.Elimination.DVR.mp4`:
- the timestamp is roughly the clip's **end** time;
- `.Elimination.` = the player got a kill, `.Eliminated.` = the player died;
- the kill itself usually lands 80-95% of the way through the clip.

## Setup and how to run the scripts

The scripts are in the `scripts` folder next to this file (normally
`%USERPROFILE%\.claude\skills\clip-picker\scripts`). They are Windows PowerShell 5.1 scripts.

From Git Bash (Claude Code's default shell on Windows):

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File "$USERPROFILE\.claude\skills\clip-picker\scripts\grab-frames.ps1" -Hours 24
```

From PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\clip-picker\scripts\grab-frames.ps1" -Hours 24
```

If the skill lives somewhere else, use that folder instead. Pass clip paths as separate quoted
arguments. ffmpeg is required; if a script prints `FFMPEG_MISSING`, offer to run
`winget install --id Gyan.FFmpeg -e`, then run the script again (it finds ffmpeg inside the
WinGet folder even when it is not on PATH yet).

**Read `player.md` first** if it exists next to this file. It gives the player's gamertag
(to spot their own lines in the kill feed), their main games, their Discord upload limit
and preferences such as loving back-to-back reels. Ignore any field still showing a
`<placeholder>`.

## Workflow

1. **Grab frames.** Run `grab-frames.ps1`. Useful options:
   - `-Hours 6` (default 24): how far back to look. If it prints `NO_CLIPS`, try `-Hours 72`
     and `-IncludeSaved` before giving up, and tell the player where you looked.
   - `-Game Fortnite`: one game only (the Highlights subfolder name).
   - `-Path <file or folder>`: review specific clips.
   - `-StreakGap 45`: clips within this many seconds of each other share a `Streak` id.

   Each clip gets `N, Game, Time, Kind, Seconds, MB, Streak, File, Sheet, End85, End97`.
   After the list come `STREAK n: k kills, clips ...` lines for multi-kill streaks and a
   final `FRAMES_DIR: <path>` line.
2. **Read every contact sheet** (`Sheet`) with the Read tool. Each is a 4x2 grid of 8
   moments across the clip, left to right, top to bottom. Use them to spot fights, builds,
   storm, end-game moments and which clips are worth a closer look. Skip `Kind: Death`
   clips unless one shows a kill just before the death.
3. **Read the end frames of the top 2-3 candidates** (`End85`, `End97`, full 1280 px). That
   is where the kill feed, XP popups, announcer captions and players-left counter are
   readable. Read more if two clips are close.
4. **Rank with the rubric below.** Within a tier, prefer clear on-screen proof (kill feed
   line with the player's gamertag, a big XP pop, a caption) over guesses.
5. **Answer briefly.** Name the winner (time, what happened, tier and why, in 2-4 lines),
   then a short runner-up list. Say plainly that you judged from still frames, not
   playback, and suggest the player watch the top 1-2 to confirm. Give the file path.
6. **Save the winner** with `save-clip.ps1 "<File>"`. It **copies** the clip to
   `<save folder>\<Game>\` and verifies the size. Never move, rename or delete the
   original clips, and never delete anything in the Highlights or save folders. Offer to
   save the runners-up too.
7. **Offer a reel for streaks.** If a `STREAK` line shows 2+ kills (or the player asks for a
   montage), offer to join them with `make-reel.ps1` (details below). If `player.md` says
   they love back-to-back reels, offer it up front.
8. **Clean up.** Delete the `FRAMES_DIR` folder printed by `grab-frames.ps1` (only that
   scratch folder, under `%TEMP%\clip-picker\`) once you have finished reading frames.

## Epic elimination rubric

Rank by the highest tier a clip earns, then by how many cues stack up.

**S tier**
- Victory Royale, or the final kill of the match ("#1", "Victory Royale" banner, 1-2 players left).
- Boss, Infinite, bounty or special NPC kill (announcer caption naming them, boss medallion,
  bounty reward popup). Example: an "Infinite eliminated" caption with a 1,000 XP bonus quest.
- 3+ kills within about 30 s, e.g. a squad wipe (several kill feed lines with the player's name,
  "squad eliminated", a `STREAK` with 3+ kills).
- 1vX clutch: the player wins a fight against several opponents at once.

**A tier**
- Double kill (two of the player's kill feed lines close together, or a 2-kill `STREAK`).
- Low-HP clutch: health + shield under 30 at the kill.
- Late game: 10 or fewer players left.
- Long-range snipe: a distance marker on the elimination, a scope overlay, or a sniper / DMR in hand.
- Pickaxe or unusual-weapon kill ("bludgeoned" in the kill feed means a pickaxe kill).
- Big quest XP pop of 5,000+ XP. Example: a pickaxe kill followed 25 s later by an AR kill that
  popped a +10,000 XP quest, which the player wanted joined into one reel.

**B tier**
- Mid-air, sliding, or build-fight kills (ramps and walls going up, edits, the player in the air).
- Great visuals: a clean view of the knock or elimination, a nice location, dramatic storm or sunset.

**C tier**
- Plain early-game kills with nothing else going on.

**Penalties** (drop a tier, or below a clean clip of the same tier)
- The player dies right after (a `Death` clip a few seconds later, the elimination screen or
  spectating view in the last frames).
- The kill happens off-screen or can't be seen in any frame.
- `Kind: Death` (`.Eliminated.`) clips are not kill highlights; never pick one as the best kill.

### Where to look on screen (Fortnite default HUD)

| Cue | Where it appears | What it tells you |
|---|---|---|
| Kill feed | left side, middle | "<player> eliminated <enemy>" lines; the verb hints at the weapon ("bludgeoned" = pickaxe); a distance in metres = long shot |
| Elimination counter / players left | top right, next to the minimap | players remaining (≤10 = late game), the player's kill count |
| XP popups and quest toasts | right side, or mid-right | "+XP", quest completion, bonus amounts (≥5,000 = A tier) |
| Announcer captions / banners | top centre or centre | "Infinite eliminated", boss or bounty messages, "Victory Royale" |
| Health and shield bars | bottom left | low HP clutch (health + shield < 30) |
| Weapon hotbar / scope | bottom right / full screen | what weapon was used; a scope overlay = snipe |
| Elimination marker | centre, on the target | the "eliminated" pop and sometimes the distance |

The kill feed lines that matter are the ones with the player's gamertag from `player.md`. If no
gamertag is set, use the `.Elimination.` filename (it is always the player's kill) and the
moment the counter goes up.

## Making a reel

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File "$USERPROFILE\.claude\skills\clip-picker\scripts\make-reel.ps1" "<clip 1>" "<clip 2>" "<clip 3>"
```

- Clips can be passed in any order; they are sorted by clip time.
- By default it keeps the last 12 s of each clip (`-Keep 12`) and trims any overlap with
  the previous clip, so nothing is shown twice. `-Keep 15` gives more build-up.
  `-Full` keeps whole clips (overlapping footage may then repeat).
- It re-encodes for exact cuts: NVIDIA NVENC first, falling back to libx264. Output size,
  frame rate and SAR follow the first clip; if any clip has no audio the reel is silent.
- `-TargetMB 10` / `50` / `500` aims under a Discord limit (Free / Nitro Basic / Nitro) by
  setting the bitrate and, if needed, lowering the resolution. Use the player's limit
  from `player.md` when they say they want to post it on Discord.
- Default output: `<save folder>\<Game>\<Game> <date> - <N>-kill reel <time>.mp4`.
  It prints `REEL`, `DURATION`, `SIZE_MB` and `ENCODER`; pass these on to the player.

Avoid `ffmpeg -f concat -c copy` for reels: it leaves timestamp glitches at seams and
can't cut off dead time or overlap.

## Where did my clips go?

Run `grab-frames.ps1` (it prints `HIGHLIGHTS:` and `SAVE_FOLDER:`), or read the registry
directly: `HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS` holds
`DefaultPathW` (save folder) and `TempFilePath` as REG_BINARY UTF-16LE strings; decode with
`[Text.Encoding]::Unicode.GetString($v).TrimEnd([char]0)`. Highlights are in
`<TempFilePath>\Highlights\<Game>\`. Explain that unsaved Highlights are temporary and that
temp cleanup (Windows Storage Sense, disk cleanup tools) can delete them, so good ones should
be saved promptly.

## PowerShell 5.1 notes (for any ad-hoc commands)

No `&&`, `||`, `??` or ternary operators; use `if` blocks and `;`. Build dates with
`[datetime]::new(y, m, d, h, mi, s)`. Format numbers for ffmpeg with the invariant culture.
