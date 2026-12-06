---
name: clip-picker
description: Finds and reviews the player's game clips on Windows (NVIDIA app Highlights, AMD ReLive, Xbox Game Bar, Medal, OBS) and macOS (OBS, screen recordings), pins down the exact moment of each kill, ranks them with an epic-elimination rubric, saves the best out of Temp, and makes tight reels with slow-mo, transitions, a vertical 9:16 copy for TikTok / Shorts and a thumbnail. Use when the player asks to pick, rank, review or find their best clip, kill, play or highlight ("what was my best kill tonight?", "any good clips?"), wants a montage, reel or compilation of kills or a streak, wants a recap of their best kills from a session or night, captions or music on a reel, a clip for Discord, TikTok or YouTube, slow-mo or a thumbnail, asks for new clips since last time or their personal bests, wants clips auto-saved, asks where their clips went, wants to free up space or delete clips (old ones, the last hour, specific ones), or says "set up clip picker" or "test clip picker".
---

# Clip picker

Game recorders save short clips of kills. This skill finds them, works out exactly when the
kill happens in each one, looks at stills around that moment, picks the best, saves it
safely, and can cut a tight reel or a vertical short.

Works on **Windows** and **macOS**. Supported recorders (`check-setup.ps1` shows which exist on
this computer):

| Recorder | Where clips are | Notes |
|---|---|---|
| NVIDIA app Highlights | `%LOCALAPPDATA%\Temp\Highlights\<Game>\` (Temp!) and the save folder, usually `Videos\NVIDIA` | Auto kill clips. Temp clips can be wiped by cleanup until saved. Names: `Fortnite 2026.12.05 - 22.57.27.15.Elimination.DVR.mp4`, time = clip END; `.Elimination.` = kill, `.Eliminated.` = death. |
| AMD ReLive (AMD Software) | `Videos\Radeon ReLive` (or the folder set in AMD Software) | Instant replays the player saved. |
| Xbox Game Bar | `Videos\Captures` (Win+Alt+G saves the last 30 s) | Any GPU. |
| Medal | `Videos\Medal` or `C:\Medal` | Any GPU. |
| OBS Studio (Windows and Mac) | `Videos` (Windows) / `Movies` (Mac), top level | Recordings and replay-buffer clips ("Save Replay" hotkey), e.g. `Replay 2026-12-05 22-57-27.mkv`. |
| macOS screen recording | Desktop, or the folder chosen in Cmd+Shift+5 → Options | `Screen Recording 2026-12-05 at 22.57.27.mov`. |

On a Mac there is no NVIDIA app, AMD ReLive, Game Bar or Medal: games are usually recorded with
OBS's replay buffer or Cmd+Shift+5, including games streamed through cloud gaming. Clip names
from OBS and macOS carry no game name; they are filed as "Clips" unless the player says which
game (pass `-Game` to `save-clip.ps1` / `make-reel.ps1`).
Only NVIDIA names say kill vs death; other recorders' clips are "Clip" and the kill moment
comes from the sound. If the player's clips are elsewhere, use the folders in `player.md` or
ask, then pass `-Path <folder>`.

## Running the scripts

The scripts are in the `scripts` folder next to this file (normally
`%USERPROFILE%\.claude\skills\clip-picker\scripts`). From Git Bash (Claude Code's default
shell on Windows):

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File "$USERPROFILE\.claude\skills\clip-picker\scripts\grab-frames.ps1" -Hours 24
```

From PowerShell, use `"$env:USERPROFILE\.claude\skills\clip-picker\scripts\..."` instead.

**On macOS** the same scripts run with PowerShell 7 (`pwsh`):

```bash
pwsh -NoProfile -File "$HOME/.claude/skills/clip-picker/scripts/grab-frames.ps1" -Hours 24
```

Everywhere below, read `powershell -NoProfile -ExecutionPolicy Bypass -File "...\scripts\X.ps1"` as
`pwsh -NoProfile -File "$HOME/.claude/skills/clip-picker/scripts/X.ps1"` on a Mac. If `pwsh` is
missing, offer `brew install --cask powershell` (needs Homebrew, https://brew.sh).

Pass clip paths as separate quoted arguments. If a script prints `FFMPEG_MISSING`, offer to run
`winget install --id Gyan.FFmpeg -e` (Windows) or `brew install ffmpeg` (Mac), then run it again
(no shell restart needed).

| Script | Does |
|---|---|
| `check-setup.ps1` | Read-only first-run check: ffmpeg, GPU, recorder folders and clip counts, save folder, player.md status. |
| `grab-frames.ps1` | Finds clips, detects each kill moment, writes review stills. |
| `frame-at.ps1` | Stills (and strips) at chosen seconds, to check a kill time or pick a thumbnail. |
| `save-clip.ps1` | Copies clips to `<save folder>\<Game>\` and verifies them. Never moves or deletes. |
| `make-reel.ps1` | Tight video around each kill: slow-mo, transitions, vertical copy, thumbnail, size target. |
| `history.ps1` | `rate` a clip (tier, note, thumbnail), `show` recent activity, `board` = personal-bests page. |
| `autosave.ps1` | Quietly copies new Highlights out of Temp (for a hook or scheduled task). Never deletes. |
| `install-autosave.ps1` | Adds / checks / removes a Windows scheduled task that runs `autosave.ps1`. Only on request. |
| `clean-temp.ps1` | Lists Temp clips (older than N days, the last N hours, or chosen ones); deletes only with `-Delete` after the player says yes. |

## First run and setup

Read `player.md` (next to this file) at the start of every task. Treat any field still
showing a `<placeholder>` as unknown.

If `player.md` is missing or still all placeholders, or the player says "set up clip picker":

1. Run `check-setup.ps1` and summarise it in plain words: ffmpeg found or not, which
   graphics card, which recorders have clips, where saves will go.
2. Ask these in **one short message**, offering what the check found as defaults so the
   player can just say "yes" or answer only what matters:
   - Gamertag, exactly as it shows in the kill feed (and squad mates, optional)
   - Main games
   - Recorder (pre-fill from the check) and any unusual clip folder
   - Discord upload limit: Free 10 MB, Nitro Basic 50 MB or Nitro 500 MB; and whether they
     post to TikTok / YouTube Shorts
   - Reel taste: slow-mo on kills? transitions? vertical copy always / ask / never?
   - Offer to clear old Temp clips after saving? (NVIDIA only)
   - Auto-save new Highlights out of Temp? (NVIDIA only; see "Auto-save")
   - Captions on reels? Background music (a file of their own)?
3. Write their answers into `player.md` (keep the headings; replace placeholders). Then
   offer to look at their latest clips.

If ffmpeg is missing, offer to install it before anything else. If no recorder folder
has clips, explain how to turn on their recorder: NVIDIA app → Settings → Highlights
(enable it for the game, including eliminations); AMD Software → Record & Stream → Instant
Replay; Xbox Game Bar → Win+G → Capture settings; Medal → clip hotkey / auto-clip settings.
On a Mac (or on Windows with OBS): OBS Studio → Settings → Output → Replay Buffer (turn it
on, about 30 s), then Settings → Hotkeys → "Save Replay", and start the replay buffer while
playing; clips land in Movies (Mac) / Videos (Windows). Or Cmd+Shift+5 → Record. On a Mac,
skip the auto-save and Temp-cleanup questions: they are for NVIDIA Highlights only.
Don't ask setup questions again once `player.md` is filled; just use it.

## Workflow: pick the best clip

1. **Grab frames.** Run `grab-frames.ps1`. Options: `-Hours 6` (default 24; any amount, decimals
   fine), `-Since` / `-Until "yyyy-MM-dd HH:mm"` for any range ("Saturday's clips", "last
   night"; work out the dates from today's date), `-Game Fortnite`,
   `-Recorder NVIDIA|AMD|Xbox|Medal` (default all), `-Path <file or folder>`, `-IncludeSaved`
   (NVIDIA saved folder too), `-StreakGap 45`, `-NewOnly` (skip clips seen in an earlier
   review: use it for "any new clips?" / "anything good since last time?"). If it prints
   `NO_CLIPS`, it lists where it looked: try `-Hours 72`, `-IncludeSaved`, or the player's
   folders, and tell them. `NO_NEW_CLIPS` means everything was already reviewed;
   `LAST_REVIEW` says when.

   Each clip gets `N, Recorder, Game, Time, Kind, Seconds, MB, Streak, Kill, KillConf,
   KillAlt, Rated, File, Sheet, KillFrame, KillStrip, End97`, then `STREAK n: k kills, clips ...`
   lines and `FRAMES_DIR: <path>`.
   - `Kill` = seconds into the clip where the kill happens, found from the loudness spike
     of the shot and elimination sound. `KillConf` is high / medium / low, or `guess` (no
     clear spike: 85% of the clip). `KillAlt` lists other spikes.
   - `Rated` = `new`, `seen before`, or the tier given in an earlier review (e.g. `A (2026-12-01)`).
2. **Read every contact sheet** (`Sheet`, 4x2 grid of 8 moments across the clip, left to
   right, top to bottom) to see what each clip is and which are worth a closer look. Skip
   `Kind: Death` clips unless one shows a kill just before the death.
3. **Verify the kill moment on the top 2-4 candidates.** Read `KillStrip` (6 frames from
   1 s before to 1.5 s after `Kill`, 0.5 s apart, left to right, top to bottom). The kill is
   confirmed when the strip shows the elimination: the "ELIMINATION" / eliminated pop in the
   middle of the screen, a new kill feed line with the player's gamertag, or the kill
   counter going up. If it isn't there, check `KillAlt` times or the sheet and run
   `frame-at.ps1 "<File>" -At "<t1>,<t2>" -Strip` to find it. Note the corrected second;
   you'll pass it to `make-reel.ps1 -KillAt`.
4. **Read `KillFrame` and `End97`** of the top candidates (full 1280 px): kill feed, XP
   popups, quest toasts, announcer captions, players-left counter and health are readable.
5. **Rank with the rubric below.** Within a tier, prefer clear on-screen proof over guesses.
6. **Answer briefly.** Winner first (time, what happened, tier and why, 2-4 lines), then a
   short runner-up list. Say plainly that you judged from still frames, not playback, and
   suggest the player watch the top 1-2. Give the file path.
   Then **record your verdicts** for the clips worth remembering (the winner and anything
   B tier or better): `history.ps1 rate "<File>" -Tier A -Note "pickaxe kill, +10,000 XP" -Kill 16.4`
   (one call per clip; the note is a few words; `-Kill` = the verified kill second, used for
   the board's thumbnail). Mention the personal-bests board if this beats their best.
7. **Save the winner** if it is in a Temp folder (NVIDIA Highlights): `save-clip.ps1 "<File>"`.
   It copies to `<save folder>\<Game>\` and verifies the size. Clips already in a recorder's
   saved library don't need saving. Offer to save the runners-up.
8. **Offer a video.** A tight cut of the winner (`make-reel.ps1` with one clip) for Discord /
   YouTube, and for any `STREAK` with 2+ kills, a reel. Follow `player.md` taste (slow-mo,
   transitions, vertical, Discord limit); if unknown, suggest the defaults below.
9. **Offer cleanup (NVIDIA Temp only)** once clips are safely saved; see "Clearing Temp
   clips". Always ask first.
10. **Delete the scratch folder** `FRAMES_DIR` (only that folder, under `%TEMP%\clip-picker\`)
    when you have finished reading frames, and any `frame-at.ps1` folders you made.

Never move, rename or delete the player's clips, except through `clean-temp.ps1 -Delete`
after the player has said yes to the exact list.

## Making a reel or a tight clip

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File "$USERPROFILE\.claude\skills\clip-picker\scripts\make-reel.ps1" "<clip 1>" "<clip 2>" -KillAt "16.4,auto" -SlowMo -Vertical
```

- Clips in any order (sorted by time). One clip gives `<Game> <date> - kill <time>.mp4`,
  several give `<Game> <date> - <N>-kill reel <time>.mp4`, in `<save folder>\<Game>\`.
- **Cuts around each kill:** `-Lead 4.5` seconds before and `-Tail 2.5` after (defaults), so
  there's no dead time. Kills close together play on continuously with no repeated
  footage (hard cut). Pass verified times with `-KillAt` (comma-separated in clip-time order,
  `auto` keeps detection). `-Keep 12` = old mode, last 12 s of each clip; `-Full` = whole clips.
- **Slow-mo:** `-SlowMo` plays 0.5 s before to 0.7 s after each kill at `-SlowFactor 0.5`.
- **Transitions:** `-Transition fade` (default) between separate kills; also `fadeblack`,
  `dissolve`, `wipeleft`, `slideleft`, `smoothleft`, `circleopen`, `zoomin`, ... or `none`.
  `-FadeSec 0.3`.
- **Vertical 9:16:** `-Vertical` also writes `... vertical.mp4` (1080x1920) for TikTok, Shorts and
  Reels. `-VerticalStyle crop` (default) fills the screen from the centre, where the
  crosshair is; `fit` shows the whole frame over a blurred background, which keeps the
  kill feed visible as proof.
- **Thumbnail:** written automatically as `... thumb.jpg` (1280 px, just after the kill of the
  last clip; `-ThumbClip N` picks another, `-NoThumb` skips). Read it to check it looks good;
  if not, find a better moment with `frame-at.ps1` and rerun with `-ThumbClip`.
- **Size:** `-TargetMB 10` / `50` / `500` for Discord Free / Nitro Basic / Nitro; it sets the
  bitrate and lowers resolution if needed (also for the vertical copy).
- It prints a cut table, then `REEL`, `DURATION`, `SIZE_MB`, `ENCODER`, `THUMB`, `VERTICAL`.
  Pass these on. NVENC is used on NVIDIA cards, VideoToolbox on Apple-silicon Macs, libx264
  elsewhere (slower, same quality). Saves and reels go to the NVIDIA save folder on Windows
  (or `Videos\Clips`), and to `Movies/Clips/<Game>` on a Mac.

- **Captions:** `-Captions "|DOUBLE KILL|+10,000 XP"` puts big text at the top centre from
  just before each kill for ~2.5 s, one slot per clip in play order separated by `|` (empty
  slot = no caption). Write them from what you saw: "1v3 CLUTCH", "SQUAD WIPE", "PICKAXE KILL",
  "INFINITE DOWN", "+10,000 XP", "VICTORY ROYALE". Keep each short (under ~25 characters); they
  are sized to stay inside the vertical crop. Font: Impact, else Arial Bold (`-CaptionFont`).
- **Music:** `-Music "<file>"` mixes the player's own track under the game sound (looped if
  short, faded in and out); `-MusicVolume 0.25` (default), `-MusicStart 30` to skip an intro.
  Only use a file the player gives you or names in `player.md`; never download music. Remind
  them that platforms may mute or block copyrighted songs.
- **Order and naming:** `-KeepOrder` plays clips in the order given (all per-clip options
  follow that order); `-SlowClips "3"` slows only those clips (1-based, play order);
  `-Name "recap"` names the file `<Game> <date> - recap <time>.mp4`.

Suggested defaults when `player.md` says nothing: one-kill clips plain; 2+ kill reels with
`-Transition fade`; offer `-SlowMo` for S/A-tier kills, `-Vertical` if they post shorts, and
captions for S/A-tier moments.

## Session recap

For "make a recap of tonight", "best of my session", "highlight reel of the weekend":

1. Work out the window from their words and today's date (`-Hours`, or `-Since` / `-Until`), and
   run `grab-frames.ps1` over it.
2. Review as in the main workflow (sheets for all, strips and end frames for the contenders),
   verify each chosen kill second, and rank.
3. Pick the **top 3-5 kills** (the player's `player.md` recap size if set): S and A tier first,
   then B to fill; skip C unless there's nothing else. Keep a whole `STREAK` together when it is
   one of the picks (its clips play on as one continuous fight). Never pick death clips.
4. Order: build up to the best. Put the picks in rising order of tier and save the best kill
   for last, keeping streak clips adjacent and in time order. If the player asks for
   chronological, drop `-KeepOrder` and let it sort by time.
5. Run one `make-reel.ps1` with all picks in that order and `-KeepOrder -Name "recap"`, plus:
   `-KillAt` with the verified seconds (same order), `-SlowClips` for the S-tier clip(s),
   `-Captions` for S/A moments, the player's `-Music` if they have one, `-Vertical` if they
   post shorts, `-TargetMB` if it's for Discord. The thumbnail comes from the last clip (the
   best) by default.
6. Tell them what's in it (one line per kill: tier and what happened), the length and size,
   and where the files are. Record ratings with `history.ps1 rate` and offer the board.

## Personal bests board

`history.ps1 board` writes `clip-picker personal bests.html` (and a `.md` copy) in the save
folder: all-time top 10, the best 3 of each of the last 12 weeks, and the best 5 per game,
with thumbnails and links to the clips. It's built from `history.ps1 rate` records, so rate
good clips whenever you review. Offer it after a new S or A tier clip, or when asked "what's
my best kill ever / this week?". `history.ps1 show -Days 7` lists recent activity (seen,
rated, saved, reels, deletions).

## Auto-save

Windows with the NVIDIA app only (other recorders, and every Mac recorder, already save to a
normal folder). NVIDIA Highlights clips sit in Temp until saved. `autosave.ps1` copies new ones (last 72 h,
kills only unless `-All`) to `<save folder>\<Game>\` if they have no saved copy yet, checks
each copy, and never deletes. Two ways to run it automatically; set up either **only when
the player asks** (or says yes when you offer it during setup):

- **When Claude Code starts** (a SessionStart hook). Add this to the `hooks` section of
  `~/.claude/settings.json` (create the file if needed; merge with any hooks already there,
  keep the rest of the file unchanged, and show the player the change):

  ```json
  {
    "hooks": {
      "SessionStart": [
        {
          "hooks": [
            {
              "type": "command",
              "command": "powershell -NoProfile -ExecutionPolicy Bypass -File \"<SKILL_DIR>/scripts/autosave.ps1\" -Quiet",
              "timeout": 120
            }
          ]
        }
      ]
    }
  }
  ```

  Replace `<SKILL_DIR>` with the real absolute path of this skill's folder, written with
  forward slashes (e.g. the expanded `%USERPROFILE%` path + `/.claude/skills/clip-picker`), so
  the command works whichever shell runs hooks. Then run that exact command once to check it.
  It prints one line when it copied something, which you'll see at the start of the session.
- **Every 30 minutes, even without Claude** (Windows scheduled task, current user, no admin):
  `install-autosave.ps1` (`-Every 15` to change, `-Status` to check, `-Remove` to undo).

To run it once by hand: `autosave.ps1`. Its log is `%LOCALAPPDATA%\clip-picker\autosave.log`.

## Clearing Temp clips

NVIDIA Highlights clips (Windows) sit in Temp and pile up (~150 MB each). On a Mac there is no
Temp recorder, so this doesn't apply; deleting other clips is up to the player in Finder.
`clean-temp.ps1` only ever touches Temp folders, and is a dry run unless given `-Delete`. Pick what to select from
what the player said:

| Player says | Run |
|---|---|
| (after saving) "clear the old ones" / your own offer | `clean-temp.ps1 -Days 3` (or their `player.md` preference) |
| "delete the last hour" / "last 20 minutes" / "last 3 days" | `clean-temp.ps1 -LastHours 1` / `0.33` / `72` |
| "delete last night's clips", "everything from Saturday", "9 to 11pm yesterday" | `clean-temp.ps1 -Since "<yyyy-MM-dd HH:mm>" -Until "<yyyy-MM-dd HH:mm>"` |
| "everything before last week" | `clean-temp.ps1 -Until "<yyyy-MM-dd> 00:00"` (or `-Days 7`) |
| "delete clips 3 and 5", "bin the bad ones" | `clean-temp.ps1 "<File 3>" "<File 5>"` (paths from `grab-frames.ps1`) |

**Any amount of time works.** Turn the player's words into a window yourself: check today's
date and time first (`Get-Date`), then use `-LastHours` for "the last N minutes / hours /
days" (decimals fine) and `-Since` / `-Until` (local time, `yyyy-MM-dd HH:mm`; a bare date
for `-Until` means through the end of that day) for named days, nights or ranges. "Last
night" usually means the evening session, e.g. 18:00 yesterday to 04:00 today; if a
phrase is ambiguous, say the exact range you picked in your question to the player. The
dry run prints `SELECTION:` with the exact range so you can echo it back.

1. Run the dry run. It lists the selected clips, which have a verified saved copy, and the MB.
2. Tell the player what would go, e.g. "12 old clips (1.8 GB) in Temp already have saved
   copies; 30 more (4.4 GB) were never saved. Clear the saved ones?" Ask; never assume.
   Recent clips (last hour, tonight) are usually **unsaved**, so say so plainly: deleting
   them means they are gone once the Recycle Bin is emptied. Offer to save any keepers first.
3. Only after a clear yes, rerun the same command with `-Delete`. By default only clips with
   a saved copy are removed; add `-IncludeUnsaved` only when the player explicitly agreed to
   lose unsaved ones (which "delete the last hour" usually means: confirm it). Files go to
   the Recycle Bin unless they ask for `-Permanent`.

Never delete anything in a saved folder (AMD, Xbox, Medal libraries or the NVIDIA save
folder); if asked to, say this skill only clears Temp clips and they can delete those in
File Explorer. Never clean without asking in this conversation.

## Epic elimination rubric

Rank by the highest tier a clip earns, then by how many cues stack up. Written for Fortnite;
other games map onto the same tiers (see "Other games").

**S tier**
- Victory Royale / match win, or the final kill of the match ("#1", "Victory Royale" banner, 1-2 players left).
- Boss, Infinite, bounty or special NPC kill (announcer caption naming them, boss medallion,
  bounty reward popup). Example: an "Infinite eliminated" caption with a 1,000 XP bonus quest.
- 3+ kills within about 30 s, e.g. a squad wipe (several kill feed lines with the player's
  name, "squad eliminated", a `STREAK` with 3+ kills).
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
- Great visuals: a clean view of the elimination, a nice location, dramatic storm or sunset.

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
| Elimination pop | centre of the screen, on or near the target | the kill moment itself ("ELIMINATION" / eliminated text, sometimes the distance) |
| Kill feed | left side, middle | "<player> eliminated <enemy>" lines; the verb hints at the weapon ("bludgeoned" = pickaxe); a distance in metres = long shot |
| Elimination counter / players left | top right, next to the minimap | players remaining (≤10 = late game), the player's kill count |
| XP popups and quest toasts | right side, or mid-right | "+XP", quest completion, bonus amounts (≥5,000 = A tier) |
| Announcer captions / banners | top centre or centre | "Infinite eliminated", boss or bounty messages, "Victory Royale" |
| Health and shield bars | bottom left | low HP clutch (health + shield < 30) |
| Weapon hotbar / scope | bottom right / full screen | what weapon was used; a scope overlay = snipe |

The kill feed lines that matter are the ones with the player's gamertag from `player.md`. If
no gamertag is set, use the `.Elimination.` filename (always the player's kill) and the
moment the counter goes up. HUD layouts can be customised; if things aren't where the table
says, look for them elsewhere rather than assuming they're absent.

### Other games

Use the same tiers with each game's own big moments. Look for the kill feed (usually top
right in these games), the centre-screen kill marker or medal, and round / match banners.

| Game | S tier | A tier |
|---|---|---|
| Valorant | Ace (5 kills in a round), 1v3+ clutch, round-winning clutch | 3-4 kills in a round (triple / quadra), 1v2 clutch, Operator / long-range or knife kill |
| Counter-Strike 2 | Ace, 1v3+ clutch | 3-4k round, 1v2 clutch, AWP no-scope or wallbang, knife / Zeus kill |
| Apex Legends | Squad wipe, kill-leader or champion-squad elimination, game-winning kill | Multiple knocks in seconds, low-HP clutch, long-range snipe, finisher |
| Call of Duty (Warzone / MP) | Squad wipe, game-winning kill, 5+ kill streak | Double / triple kill, long-range snipe, low-HP clutch, knife / throwing-knife kill |
| Overwatch 2 | Team kill / wipe, game-saving ult with multiple kills | Multi-kill, low-HP solo kill on a key target |
| Marvel Rivals | Team wipe, multi-kill ultimate | Double / triple KO, low-HP clutch |
| Anything else | Match win, wiping a whole team, 3+ quick kills, 1vX | Double kill, clutch on low health, late-game kill, unusual weapon |

If unsure of a game's HUD, describe what you see rather than guessing.

## Where did my clips go?

Run `check-setup.ps1`: it lists every recorder folder, whether it exists, how many clips it
holds and the newest one. For NVIDIA, the registry key
`HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS` holds `DefaultPathW` (save
folder) and `TempFilePath` as REG_BINARY UTF-16LE strings; decode with
`[Text.Encoding]::Unicode.GetString($v).TrimEnd([char]0)`. Highlights are in
`<TempFilePath>\Highlights\<Game>\`. Explain that unsaved Highlights are temporary and that
temp cleanup (Windows Storage Sense, disk cleanup tools) can delete them, so good ones
should be saved promptly.

## Testing and troubleshooting

When the player says "test clip picker", after installing or updating, or when a script
fails in a way you can't explain, run the test kit:

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File "$USERPROFILE\.claude\skills\clip-picker\tests\run-tests.ps1"
```

On a Mac: `pwsh -NoProfile -File "$HOME/.claude/skills/clip-picker/tests/run-tests.ps1"`.

It works in a throwaway sandbox (fake clips; the real clips, history and Recycle Bin are
never touched) and prints PASS / FAIL / WARN lines and `RESULT: n passed, n failed, n warnings`.
Summarise it: all good, or which checks failed and what that breaks. The full output of every
script is in the `REPORT:` file; read it to diagnose a failure. "libx264, not NVENC" is a normal
warning without an NVIDIA card or on an Intel Mac. Add `-IncludeScheduledTask` only if the player wants the
scheduled task tested (it is added and removed again).

## PowerShell notes (for any ad-hoc commands)

The scripts must run on Windows PowerShell 5.1 and on PowerShell 7 on macOS: build paths with
`Join-Path` (one name per call), never hard-coded `\` or `/`.

No `&&`, `||`, `??` or ternary operators; use `if` blocks and `;`. Build dates with
`[datetime]::new(y, m, d, h, mi, s)`. Format numbers for ffmpeg with the invariant culture.
