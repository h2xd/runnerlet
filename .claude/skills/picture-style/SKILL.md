---
name: picture-style
description: The look of every picture of this project, taken from the app icon. Covers the blue backdrop, the white Mac with jobs, cards, fonts, corners and gaps, and how to draw with Gallery and check the result. Use when making or changing a README picture, a header, a social preview, an illustration, a diagram or the app icon, and when choosing an icon inside the app.
---

# Picture style

Put two pictures of this project next to each other. They look like two photos
of the same white Mac on the same blue desk. This skill keeps the next picture
in that room.

To draw the existing pictures again after the app changed, use the skill
`regenerate-pictures`.

All pictures come from Swift code in `app/Sources/Gallery`. Nobody edits a PNG
by hand, so a change in one place reaches every picture.

## The look

### Colors

| Use | Light | Dark |
|---|---|---|
| Backdrop, top to bottom | `45A6FF` to `0A5CF5` | `1A5FD0` to `07287F` |
| Pale backdrop, for real glass | `CFE5FF` to `6FA8FF` | the same as above |
| Card, top to bottom | white to `EAF3FF` | `0A2E7C` to `071F5C` |
| Inside of the Mac | `0B49C4` | `0B49C4` |
| Shadow of the Mac, jobs and badges | `0033A0` at 35 % | the same |
| Shadow of a card | `00226E` at 30 % | `00226E` at 40 % |
| Shadow of a window | `00226E` at 45 % | the same |

- Blue and white carry the picture. Green, orange and red only say how a job
  or a Mac is doing.
- The backdrop is one plain gradient. It has no pattern, no noise and no glow.
- Shadows are blue, soft and below the object. A gray shadow looks dirty on
  blue.
- Liquid Glass turns turquoise on the full blue. Put the panel on
  `Backdrop(isPale: true)`.

### Shapes

- The Mac is `MacWithJobs`, and a job outside of it is `JobAlone`. Both use the
  camera in `Eye.swift`.
- One white block is one job. Show as many blocks as the step has jobs.
- A dashed outline at the rim is a place where a job was.
- Text and screenshots are flat: on the backdrop, on `.card(corner)` or in a
  window. Never put them on a tilted face.
- The corner of a picture is `corner(width)`. Wide pictures then have the same
  corner on GitHub, which scales them to one width. Below 400 points of width
  it is 22 points.
- Screenshots of a window keep `plateEdge` free on each side, which is 40
  points.

### Text

| Font | Call | Use |
|---|---|---|
| Unbounded | `Face.title(size, weight)` | The name in the header, and titles of one to three words |
| Onest | `Face.text(size, weight)` | Every other line in a drawing |
| Anybody | `Lettering` in `RunnerUI` | The menu bar item, which the app draws itself |
| The system font | `.font(.system(…))` | Copies of macOS, iOS and the app |
| The system font, monospaced | `.font(.system(…, design: .monospaced))` | Workflow files and base images |

- Unbounded is wide. Below 16 points, keep the tracking at 0, or the words run
  together.
- Write what happens in plain words. "VM is gone" beats "Ephemeral teardown".

### Icons

- The app icon and the drawings of the Mac are the only 3D pictures.
- Icons inside the app are flat Apple symbols, white on one plain color. They
  are in `app/Sources/RunnerUI/Look/Icon.swift`. The user rejected 3D icons there.
- An icon shows no graph and no meter.

## Steps

### 1. Pick the piece to start from

Read the drawing that is closest to yours and copy its structure.

| New picture | Start from |
|---|---|
| Header or social preview | `Header` or `Share` in `Backdrop.swift` |
| Steps of a process | `HowItWorks` in `Drawings.swift` |
| One thing belongs to another | `PickImage` in `Drawings.swift` |
| Messages or small cards | `PushMessages` in `Drawings.swift` |
| A page of the app | `readmePictures()` in `Readme.swift` |
| App icon | `AppIconArt` in `MacWithJobs.swift` |

Done when you can name the view you start from.

### 2. Draw it

1. For a new drawing, write a SwiftUI view with a fixed `static let size`.
   Use 940 points of width, as `HowItWorks` does. The header has 1280.
2. Say one thing per picture. Move a second message into a second picture.
3. Make gaps between equal things equal. Measure them in the PNG.
4. Add a new picture to `readmePictures()` with `readme("<name>", …)`. It
   writes `<name>.png` and `<name>-dark.png`. Keep the name to one short word.
5. Put a drawing next to the `how` line, above the first `guard`.
6. Add the new name to `tour` at the top of `scripts/pictures.sh`, and a row to the
   table in `.claude/skills/regenerate-pictures/SKILL.md`. When the picture
   needs another scene of `EngineDemo`, add the name to the list of that scene.
7. Show only made-up data, from `EngineDemo` or written into the drawing. Real
   repositories and tokens never show up in a picture.

Done when `swift build --package-path app --product Gallery` exits 0.

### 3. Run it

Run `scripts/pictures.sh <name>`. Without a name it draws the icon and all README
pictures in about half a minute.

Done when `docs/images/<name>.webp` and `docs/images/<name>-dark.webp` are new, with
less than 110 KB each. The header is one file for both looks, `docs/images/header.webp`. The
app icon is `app/Resources/AppIcon.icns`.

### 4. Look at it, then refine it twice

Open the files and look at them. Check each of these:

- The light and the dark picture are both easy to read.
- The smallest text is readable at 840 points of width, the width of a README.
- Nothing is cut off, and no two words touch.
- Gaps on opposite sides are equal.
- The picture next to `docs/images/header.webp` looks like part of one set.

Fix what you find, run the script again and look again. Do this two times.

Done when the second look finds nothing to fix.

### 5. Put it into the README

Use a `<picture>` element with the dark file as `source`, as the other pictures
in `README.md` do. The header is one plain `<img>`. Write an `alt` text that
says what the picture shows.

Done when `scripts/pictures.sh <name>` exits 0. It fails when `README.md` and
`docs/images` do not have the same pictures.

## Do

- Reuse `Backdrop`, `MacWithJobs`, `JobAlone`, `.card(corner)` and `Face`.
- Leave room around the Mac, so that the eye finds it first.
- Keep badges round, white and with one blue symbol.
- Change a shared color where it is defined. The plate, the inside of the Mac
  and `shade` are in `Eye.swift`. The dark backdrop, the pale one and the card
  are in `Backdrop.swift`.
- Change the walls of the Mac in `MacShell.swift`, which the film uses too, and those
  of a job in `MacWithJobs.swift`.

## Don't

- Don't put a pattern or a glow behind a drawing. Use `Backdrop` as it is.
- Don't draw the Mac from another side. Use the camera in `Eye.swift`.
- Don't use 3D for an icon inside the app. Add a flat symbol to `Icon.swift`.
- Don't add a new color for decoration. Use white at a lower opacity.
- Don't put Unbounded or Onest into the app. They belong to the pictures and the
  film. The app has one font of its own, Anybody, only for the menu bar item.
- Don't use GitHub's or Apple's logo. Write the name as text. Only the copy of
  the menu bar has the Apple menu.
