# Development

Back to the [README](../README.md).

Everything is Swift, without a package from outside. The Command Line Tools are
enough, Xcode is not needed.

| Path | Use |
|---|---|
| `app/` | The Swift package with the app and the engine: [its folders](#the-code) |
| `scripts/` | `build.sh` makes `dist/Runnerlet.app` with the engine inside. `install.sh` and `uninstall.sh` add and remove the app. `test.sh` runs the tests, `pictures.sh` draws the pictures, `film.sh` makes the film, and `release.sh` makes the files of [a release](#a-release). |
| `VERSION` | The number of the next release |
| `docs/` | This page, [how the engine works](engine.md), [the requirements](prd.md), [troubleshooting](troubleshooting.md), the pictures, the film, and the notes of each release |
| `www/` | [The website](#the-website), with [the page for the iPhone](#the-page-for-the-iphone) in `www/public/phone/` |
| `examples/smoke.yml` | A test workflow |
| `.github/ISSUE_TEMPLATE/` | The forms for [ideas and bugs](../README.md#ideas-and-bugs), and the links next to them |
| `.github/workflows/` | `website.yml` publishes [the website](#the-website) |
| `.claude/skills/` | For Claude: [how a new picture looks](../.claude/skills/picture-style/SKILL.md), and how to make [the pictures](../.claude/skills/regenerate-pictures/SKILL.md) and [the film](../.claude/skills/regenerate-film/SKILL.md) again after the app changed, and [a release](../.claude/skills/make-release/SKILL.md) |

## The code

Each folder of `app/Sources` is a module of the package.

| Module | Use | Its folders |
|---|---|---|
| `RunnerWire` | What the app and the engine say to each other | |
| `RunnerEngine` | The engine | [One for each part](engine.md#the-parts) |
| `gh-runner` | The program of the engine | |
| `RunnerKit` | The app without a view | `Links` to an engine, `ThisMac` with launchd and the installer, `Settings`, `Models` with numbers for the views, `Words` |
| `RunnerUI` | The views | `Look` with colors, icons and charts, `MenuBar` with the item and its font, `Panel`, `Window` with `Pages`, `Sheets`, `Parts` and `Setup`, and `Shared` for what the panel and the window both show |
| `Runnerlet` | The program of the app | |
| `EngineFakes` | GitHub and the `container` tool in memory, for tests and the demo | |
| `EngineDemo` | The engine with made-up jobs | |
| `FilmStudio` | The plan of the film, its sound, and how it is written to a file | `Sound`, `Movie` |
| `Gallery` | Draws every view to a picture | `Film` with the scenes. The fonts come from `www/src/fonts`, under the SIL Open Font License. |

The last four are not in the app. The tests in `app/Tests` have the same folders as
the code they test, and `app/Resources` has the app icon and the `Info.plist`.

## Tests

```sh
scripts/test.sh
scripts/test.sh --filter SchedulerTests
```

Without a filter it runs the tests of the engine and of the app at the same time.

`SPEED=1 scripts/test.sh --filter SpeedTests` prints how long the engine takes for what it does
again and again while an app is connected, with 500 and with 20,000 jobs in its history.

## Demo

`EngineDemo` is the real engine with a made-up GitHub, made-up VMs and two weeks
of history. It has its own data folder, so it leaves the installed runner alone:

```sh
swift run --package-path app EngineDemo tour /tmp/ghr-demo
```

| Scene | What it shows |
|---|---|
| `live` | Jobs start and end all the time, and an image is built |
| `tour` | Two jobs run and all is well. The pictures of the README come from here. |
| `many` | 20 small jobs run in 24 slots, with 512 MB each |
| `calm` | All is well and no job runs |
| `broken` | No job can start, for every reason that can come together |
| `down` | Apple's container service does not answer |
| `new` | Set up, but no job came yet |
| `attention` | Something is up to the user: a token expires, and a repository is public |
| `paused` | Three jobs run, and two wait for the end of a pause |
| `picky` | This Mac takes only some jobs, and one waits behind a job that it does not take |
| `empty` | Nothing is set up. The token `demo-90` works for 90 days, and `wrong` is refused. |

The folder has to be new, and short: the path of a socket has little room. Then
build the app and start it with that socket:

```sh
scripts/build.sh
open -n "dist/Runnerlet.app" --args -engineSocket /tmp/ghr-demo/engine.sock
```

With `-engineSocket` the app leaves launchd, the login item and the settings of
the installed app alone.

## The website

`www/` is made with Astro, and it needs Node:

```sh
cd www && npm install
npm run dev     # to look at it while you change it
npm run build   # writes www/dist
```

Its pictures come from `docs/images` and its film is `docs/film.mp4`, so it always
shows those of the README. The address of the repository and of the download are in
`www/src/data/site.ts`.

`.github/workflows/website.yml` builds and publishes it after every push to `main` that
changes the website, the pictures or the film.

## The repository on GitHub

The website, the README and the forms for issues link to parts of GitHub that a new
repository does not have yet. Turn them on once, under **Settings**:

| Where | What |
|---|---|
| Pages → Source | GitHub Actions. Without it, the workflow of the website fails. |
| General → Features | Discussions, with the categories that GitHub makes. The links go to **Ideas** and **Q&A**. |
| Advanced Security | Private vulnerability reporting. The README and the code of conduct send people there. |

## The page for the iPhone

iOS shows messages of a website once it is on the Home Screen. `www/public/phone/`
is that website: four small files and two icons, without a build step. It asks iOS for the messages, makes the
keys and hands them to the Mac. It has no server, and its rules let it load only
its own files.

- **To publish it,** publish the website. The page goes along, at `/phone/` below its
  address. The app opens `PhonePass.home` in `app/Sources/RunnerWire/Phone.swift`, so
  change that line when the website gets another address.
- **Do not move it later.** An iPhone is tied to the address it was added from. After
  a move, every iPhone has to be added again.
- **To look at it,** run `python3 -m http.server --directory www/public/phone`. A Mac only shows
  the way to the iPhone. The rest needs an iPhone and HTTPS.

## Pictures

`Gallery` draws every view to a PNG, dark and light, without a screen. Names at
the end pick some of them:

```sh
swift run --package-path app Gallery /tmp/ghr-demo/engine.sock /tmp/pictures panel page-overview
```

`-colors redGreen` at the end draws them in another color mode. The others are
`blueYellow` and `gray`. `PaletteTests` checks the colors of each mode through the
eyes that it is for.

Without names it draws all of them. While the display sleeps, that stops after
about 45 pictures: macOS never ends the animations of the windows. Then pick
names, a group at a time.

Some names do more than draw:

| Name | What it does |
|---|---|
| `walk` | Goes through every page in a window of the smallest size. It fails when a page does not fit into the window or changes its size, and so does every picture of a page. It also fails when the clock of a job has no room for its next digit. |
| `scroll` | Scrolls through the Overview in windows of many sizes, in about 40 seconds. It fails when the app hangs, and says where. `scroll jobs` does the same for another page. |
| `memory` | Measures the RAM and CPU of the app, and counts the windows that closed panels leave behind. More than one is a leak. |
| `coffee-cost` | Measures the cup that shows while no job runs |
| `small-…` | Draws a page in a window of the smallest size, such as `small-overview` |
| `pause` | Shows every kind of pause, with the scene `paused`, or a calm Mac before and in a pause with the scene `calm` |
| `rule` | Shows which jobs this Mac takes, with the scene `picky` |
| `setup` | Sets up the scene `empty` step by step, also with a wrong token and a wrong repository, and draws the setup after each step |
| `readme` | Makes the pictures of the README, and with the name `release` that of the newest release. `scripts/pictures.sh` runs it with the right data. |
| `icon`, `disk-image` | Draw the app icon in every size, and the window of the disk image, without an engine. `scripts/pictures.sh` runs the first, and `scripts/release.sh` the second. |

Run `scripts/pictures.sh` after a change that shows in the README. It takes about
half a minute. Names at the end pick some pictures, such as
`scripts/pictures.sh look panel`. For Claude, the skill `regenerate-pictures` knows
which picture shows what, and what to check.

Pictures and films stay in the history of Git for good, so they are small. A name is one
short word, with `-dark` for the dark look. `www/shrink.mjs` turns the drawings into WebP
of about 70 KB, and gives the icons 256 colors. It needs Node and `npm install` in `www`.

## A release

Every release has a number, a name, a picture and a list of what is in it. The number is in
`VERSION`, the text in `docs/releases/<number>.md`, and the picture next to it comes from
`Release.swift`:

```sh
scripts/pictures.sh release   # draws docs/releases/<number>.webp
scripts/release.sh            # makes dist/release/Runnerlet.dmg and notes.md
```

`release.sh` builds the app with the plain number, puts it into a disk image, and looks at the
finished file. It publishes nothing. At its end it prints the command that does. A build of
`build.sh` has the date behind its number, because the app starts a new engine only when the
number differs. For Claude, the skill `make-release` knows all steps.

A downloaded copy that nobody moved runs from a place that macOS takes away again. The engine
would leave with it, so the app asks to move to Applications first (`AppPlace.swift`).

## The film

`scripts/film.sh` makes the 60 seconds again, with their sound. `Gallery` draws each
frame from the views of the app, and `FilmStudio` calculates the sound, so there is
no recording of a screen and no music of others in it.

```sh
scripts/film.sh stills --app 28.4 40   # only these seconds, as pictures
scripts/film.sh                        # everything
```

It writes `docs/film.mp4` for the website, and a larger one to
`dist/film`. Both are checked for lost frames, sudden jumps, late sound and clipping.
All times are in `FilmPlan.swift`, which the picture and the sound both read. The
pointer clicks at places that were measured by hand. For Claude, the skill
`regenerate-film` has a list of them.

## The font of the menu bar item

`app/Sources/RunnerUI/MenuBar/MenuBarLetters.ttf` is a small part of
[Anybody](https://github.com/Etcetera-Type-Co/Anybody), under the SIL Open Font
License: capital letters, digits of equal width, `%` and `–`, at the width 88 and
the weights 440 to 600. It is in the program itself and takes 17 KB. `Lettering.swift`
draws it. A sign that is not in it is drawn with the font of macOS.
