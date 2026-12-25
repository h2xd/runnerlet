---
name: regenerate-film
description: Makes the 60 second film of the app again with scripts/film.sh, with its sound, after the app changed or a scene should change. Has a table of the scenes, their seconds and the source files behind them, and a list of the places that are copied by hand. Use when asked to regenerate, recreate, redo, update or change the film, video or announcement, after a change to the menu bar item, the panel, the Limits page or the Widgets page, and before a release.
---

# Regenerate the film

The film clicks a switch on the Limits page. Last week a new row moved that
switch down, and in the film the pointer now clicks into empty space. This skill
makes the film again and finds such a click before a viewer does.

Nothing in the film is recorded from a screen. `Gallery` draws each of its 3600
frames from the views of the app, with the made-up data of `EngineDemo`. The
sound is calculated too, so nobody else has rights to it.

For the README pictures, use the skill `regenerate-pictures`. For the look of
something new in a scene, use `picture-style`.

## Which scene shows what

The scenes are in `app/Sources/Gallery/Film`. The seconds are in
`app/Sources/FilmStudio/FilmPlan.swift`.

| Seconds | Shows | Scene | Parts of the app in it |
|---|---|---|---|
| 0 to 9.8 | Jobs land in the Mac, then Mac mini and Mac Studio | `MacsScene.swift` | none, `FilmMac.swift` draws the Mac |
| 9.8 to 22.9 | The Limits page: more jobs, Advanced, exact RAM, the hint | `LimitsScene.swift` | `Pages/LimitsPage.swift`, `Parts/PatternRows.swift` |
| 22.9 to 27.4 | An image for each job | `ImagesScene.swift` | none, its names are written by hand |
| 27.4 to 43.3 | Four menu bars, the panel, a widget that is moved | `MenuBarScene.swift` | `MenuBar/MenuBarImage.swift`, `Panel`, `Pages/WidgetsPage.swift`, `Shared/RepoTile.swift` |
| 43.3 to 47.3 | The runner on another Mac | `DeviceScenes.swift` | `Pages/OverviewPage.swift` |
| 47.3 to 51.6 | Two messages on the iPhone | `DeviceScenes.swift` | none, its messages are written by hand |
| 51.6 to 60 | Facts, then the name and the address | `LastScenes.swift` | none, its facts are written by hand |

The files of the app are in `app/Sources/RunnerUI`, the pages in its folder
`Window`. A change to `Look`, `Window/Parts` or the sidebar reaches every scene with
a part of the app. The sound is in `app/Sources/FilmStudio/Sound`.

## Steps

### 1. Compare the copied places and words

The pointer and the moves use places that somebody measured in the app. No test
compares them. Read [copied-places.md](copied-places.md), and check each row
whose page changed since the last film:

```sh
git log -1 --format=%H -- docs/film.mp4
git diff --stat <that commit> -- app/Sources/RunnerUI
```

Done when you checked every row whose source changed.

### 2. Look at single frames

Draw some seconds as pictures in full size. This takes about half a minute the
first time, then about a second:

```sh
scripts/film.sh stills --app 12.6 13.1 15.1 15.6 16.8 17.3 20.5 21 36.1 36.6 39.2 39.7 40.9 42.5
scripts/film.sh stills 25 30 45 50 54 58
```

The first line has every click, and the moment half a second after it. The second
has the scenes without a click. `--app` draws the parts of the app again, so
leave it out when only a scene changed.

Open the pictures one at a time, not on a sheet. A switch with the wrong state
and a letter that is cut off do not show in a small picture. Check each of these:

- The tip of the pointer is on the thing that it clicks.
- The thing changes after the click, and stays changed.
- Windows and screens are whole, and no text is cut off.
- Numbers, names and dates make sense together.

Fix what you find, and draw the same seconds again.

Done when the last round finds nothing to fix.

### 3. Make the film

```sh
scripts/film.sh
```

It takes about two minutes, so run it in the background. It needs no screen, plays no
sound and leaves the installed runner alone. Don't change `app/Sources` before
it says "The film", because it builds the working tree as it is.

It writes two files:

| File | For |
|---|---|
| `docs/film.mp4` | The website and GitHub, under 10 MB |
| `dist/film/runnerlet.mp4` | Everything else, with more detail. Git ignores it. |

The script checks both: 3600 frames in full size, no sudden jump of the picture,
sound that starts with the picture, and nothing too loud. It fails when one of
them is wrong, and says at which second.

Done when the script exits 0.

### 4. Put it on the website

The website takes `docs/film.mp4`. Build it again:

```sh
cd www && npm run build
```

Done when the build exits 0.

### 5. Report

Write one line per scene that changed, worst first:

```
🔴 <seconds>: <what is wrong, and the next action>
🟡 <seconds>: <what you could not check>
🟢 <seconds>: <what is new in it>
```

Say that nobody has listened to the film when the sound changed. The script only
measures it. Commit only when the user asks. Each new film adds about 8 MB to
the repo for good, so tell the user that too.

Done when the user knows what to look at, and at which second.

## Do

- Change a time only in `FilmPlan.swift`. The picture and the sound both read it.
- Put clicks and moves on a beat, or on half of one.
- Give every scene time to be read. The film is calm on purpose.
- Keep [copied-places.md](copied-places.md) current when you measure a place again.

## Don't

- Don't change the music. The user picked version 13, "easy", out of 14.
- Don't zoom into a window so far that a part of it is cut off.
- Don't make the pointer smaller, and don't hide its clicks.
- Don't write "Open source" into a corner. It is one of the facts near the end.
- Don't play the film with sound on the user's Mac.
- Don't use music, sounds or pictures of others.
