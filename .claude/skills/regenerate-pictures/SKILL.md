---
name: regenerate-pictures
description: Redraws the existing README pictures and the app icon with scripts/pictures.sh after the app changed, all of them or only some, then checks each one and the README text around it. Has a table of which source file shows up in which picture. Use when asked to regenerate, redraw, refresh or update the images, pictures or screenshots, after a change to a view, a color, an icon or a text of the app, after a rename, and before a release.
---

# Regenerate pictures

The app got a new button last week, and the README still shows the old page.
Nobody notices until a user looks for the button that is not in the picture.
This skill finds the pictures that are out of date and draws them again.

No picture is a screenshot of a real Mac. `Gallery` draws the views of the app
with the made-up data of `EngineDemo`, and `scripts/pictures.sh` runs both. An
"image" in this project is what a VM starts from, so a file in `docs/images` is
called a picture.

For a picture that does not exist yet, or a new look, use the skill
`picture-style`. For the film, use `regenerate-film`.

## Which picture shows what

Paths without a folder are in `app/Sources/RunnerUI/Window`.

| Name | Shows | Drawn from |
|---|---|---|
| `icon` | The app icon, `www/src/images/icon.webp` for the website, and `icon.png` and `icon-512.png` in `www/public/phone` for the iPhone | `app/Sources/Gallery/MacWithJobs.swift` |
| `header` | The icon, the name and the description | `app/Sources/Gallery/Backdrop.swift`, `MacWithJobs.swift` next to it |
| `share` | The icon and the name, `www/src/images/share.webp`. Chats show it for a link to the website. | the same as `header` |
| `desktop` | The window, the panel and the menu bar | `Pages/OverviewPage.swift`, `Parts/UsageCharts.swift`, `MainView.swift`, `MainMenu.swift`, all of `panel` and `menubar`, and `MenuBar` in `Drawings.swift` |
| `panel` | The panel at work | `app/Sources/RunnerUI/Panel` |
| `widgets` | The panel with widgets | the same as `panel`, and `app/Sources/RunnerUI/Shared/RepoTile.swift` |
| `todo` | The panel with things to do | the same as `panel`, and `ToDos.swift` and `Notices.swift` in `app/Sources/RunnerUI/Shared` |
| `guide` | The first page of the setup | `Setup/SetupWizard.swift`, `Parts/PublicRepos.swift` and the app icon |
| `job` | One running job | `Pages/JobPage.swift` |
| `repos` | The Repositories page | `Pages/ReposPage.swift` |
| `images` | The Runner Images page | `Pages/ImagesPage.swift` |
| `limits` | The Limits page | `Pages/LimitsPage.swift` and `Parts/PatternRows.swift` |
| `pause` | The Pause page | `Pages/PausePage.swift` and `Parts/PatternRows.swift` |
| `look` | The Menu Bar & Panel page | `Pages/MenuBarPage.swift`, and the same as `menubar` |
| `edit` | The Widgets page | `Pages/WidgetsPage.swift` and `app/Sources/RunnerUI/Shared/RepoTile.swift` |
| `macs` | The Macs page | `Pages/MachinesPage.swift` and `Parts/GuestsSection.swift` |
| `menubar` | Four looks of the menu bar item | `MenuBarImage.swift` and `Lettering.swift` in `app/Sources/RunnerUI/MenuBar` |
| `how`, `pick` | Drawings of the five steps, and of how a label picks an image | `app/Sources/Gallery/Drawings.swift` and `MacWithJobs.swift` |
| `push` | A drawing | `app/Sources/Gallery/Drawings.swift` |
| `colors` | A drawing of the four color modes | `app/Sources/Gallery/Drawings.swift`, `app/Sources/RunnerKit/Settings/Palette.swift`, `Parts/ColorModePicker.swift` |

Shared files reach many pictures:

- The files in `app/Sources/RunnerUI/Look` can show up in every picture of the app.
- `Window/Parts` and the sidebar are in `desktop` and in every page.
- `Eye.swift`, `Backdrop.swift` and `Readme.swift` in `Gallery` set colors and
  frames of the pictures.
- The name of the app is in `header`, `share`, `desktop` and the three panel pictures.
- `app/Sources/EngineDemo` holds the data. The scene `tour` is behind most
  pictures, `paused` behind `pause`, `attention` behind `todo`, and `empty` behind `guide`.
- `RunnerKit`, `RunnerWire` and `RunnerEngine` in `app/Sources` hold words and
  values that many pictures show.

## Steps

### 1. Find what is out of date

1. When the user names pictures, take those.
2. Otherwise list the changed sources with
   `git status --short app/Sources` and
   `git diff --stat $(git log -1 --format=%H -- docs/images) -- app/Sources`.
   The second command compares with the commit that last changed a picture.
3. Look up the changed files in the table above.
4. When a shared file changed, or you are not sure, take all pictures.

Done when you have a list of names, or decided on all.

### 2. Update the words that are copied by hand

The drawings and the header repeat words of the app, and no test compares them.
Before you redraw `push`, `how`, `pick`, `header` or `share`, check each
of its rows in [copied-words.md](copied-words.md). Fix what differs.

Done when every copied text matches its source.

### 3. Draw

Name the pictures from step 1, or none for all of them:

```sh
scripts/pictures.sh look todo
scripts/pictures.sh
```

- All of them take about a minute. The script needs no screen and leaves
  the installed runner alone.
- It needs Node, because `www/shrink.mjs` makes the files small. When it says so, run
  `npm install` in `www` once.
- Draw only what changed. A run writes new times and meters into pictures of
  the app, so a picture you did not need shows up in `git status`.
- After a change to `MacShell.swift` or `MacWithJobs.swift`, draw `icon share header how pick guide`.
- The script builds the working tree as it is. When another session edits
  `app/Sources` at the same time, ask it whether its change is finished.

The script stops early on an unknown name or a failed build. After drawing, it
fails and names each file that was not drawn. It also fails when `README.md` and
`docs/images` do not have the same pictures.

Done when the script exits 0.

### 4. Look at every new picture

For up to four names, open the light and the dark file of each. For more, put
them on sheets and open those:

```sh
swift .claude/skills/regenerate-pictures/sheets.swift /tmp/ghr-sheets
```

Names after the folder pick some pictures. Open only the sheets that the script
prints, because older ones can remain. The sheets leave out `icon`, so turn it
into a PNG and open that:

```sh
sips -s format png app/Resources/AppIcon.icns --out /tmp/ghr-icon.png
```

Check each of these:

- The change you came for is in the picture.
- Light and dark both show every part. Bars, icons and text that are there in
  one look are there in the other.
- No text is cut off or ends in "…" where the app has room.
- No spinner, no "One moment", no empty page and no "–" in place of a number.
  Each of them means that the picture was drawn before the data came.
- Names, dates and numbers are made up and make sense together.

When a picture is wrong, find out whether the app is wrong too, before you
change `Gallery`. The page may have the same fault in a real window. Fix it
there, then go back to step 3.

Done when you looked at every picture you drew, in each look it has.

### 5. Update the README

1. Find each picture you drew in `README.md`. Read its `alt` text, its caption
   and the paragraph next to it.
2. Fix what the picture no longer shows, such as a button, a page name or a
   step.
3. When a picture is gone for good, remove it from `README.md`, from
   `scripts/pictures.sh` and from the table above. Remove it from
   `readmePictures()` in `app/Sources/Gallery/Readme.swift` too. Then delete its
   files in `docs/images`.

Done when the text next to each picture is true. When you removed a picture,
`scripts/pictures.sh <names>` also exits 0.

### 6. Report

Write one line per picture, worst first:

```
🔴 <name>: <what is wrong, and the next action>
🟡 <name>: <what you could not check>
🟢 <name>: <what is new in it>
```

Show the user the new pictures when the chat can show them. Commit only when the
user asks.

Done when the user can see what changed without opening a file.

## Do

- Draw a picture again after every fix, and look at it again.
- Keep the table above current when a view moves to another file.
- Add a state that no scene has to `app/Sources/EngineDemo/Seed.swift`.

## Don't

- Don't edit a picture by hand. Change the view or the drawing, and run the script.
- Don't take a screenshot of the installed app. It shows real repositories.
- Don't draw all pictures for a change in one page. Name the ones it is in.
- Don't trust the exit code alone. It says that a file is new, not that it is
  right.
