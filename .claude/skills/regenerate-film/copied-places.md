# Copied places and words

The film uses places that somebody measured in the pictures of the app. When a
page changes its layout, the pointer clicks beside its target and moving parts
get wrong edges.

## Places

All are in points, from the left top corner of the picture. The pictures in
`/tmp/ghr-film/parts` have two pixels for each point, so divide by two. They
come from `scripts/film.sh stills --app 1`. The scenes are in
`app/Sources/Gallery/Film`.

| Name | In | Has to match |
|---|---|---|
| `jobsPlace` | `LimitsScene.swift` | The plus of "Jobs at the same time" in `limits-2.png` |
| `advancedPlace` | `LimitsScene.swift` | The switch "Advanced" in `limits-3.png` |
| `memoryPlace` | `LimitsScene.swift` | The field "RAM for each job" in `exact-4096.png`. `typing` draws its copy there. |
| `hintPlace` | `LimitsScene.swift` | The button of the hint in `exact-3584.png` |
| `row` and the two heights in `exact` | `LimitsScene.swift` | Where the hint begins, and from where to where the two groups of bars go |
| `fold`, `row`, `side` in `Unfold` | `LimitsScene.swift` | Where the card ends without the rows of Advanced, how high these rows are, and where the sidebar ends |
| The second `Leg` of `legs`, `x: 278, y: 592` | `MenuBarScene.swift` | The button at the bottom of the panel that opens the settings, in `panel-1.png` |
| `inside` in `panel` | `MenuBarScene.swift` | The part of the panel with the widgets, in `panel-1.png` |
| `grid("panel", …)` and `place` in `grid` | `MenuBarScene.swift` | The corner of the widgets in `panel-1.png`, and the size of each tile |
| `grid("widgets", …)`, `card` and `options` in `settings` | `MenuBarScene.swift` | The corner of the widgets, their card and the options below it, in `widgets-1.png` |
| `rows` | `MenuBarScene.swift` | The height of each part of the panel, and its name |
| `itemRight` | `MenuBarScene.swift` | Nothing in the app. It is the gap to the clock in the drawn menu bar. |
| The sizes in `FilmScreen` | `FilmParts.swift` | Windows as high as what is in them. `Gallery` fails when a page does not fit. |

## Words

| In `app/Sources/Gallery/Film` | Has to match |
|---|---|
| `messages` in `DeviceScenes.swift` | The titles and texts in `app/Sources/RunnerEngine/Alerts/AlertCenter.swift` and `Images/ImageBuilder.swift` |
| `choices` in `ImagesScene.swift` | `ImageChoice` in `app/Sources/RunnerUI/Window/Pages/ImagesPage.swift` |
| "~20 MB" in `LastScenes.swift` | What `Gallery <socket> <folder> memory` measures, together with the engine. See `docs/development.md`. |
| Every `title`, `side` and `words` | What the app does today |
| The address in `LastScenes.swift` | The address of the repository in `www/src/data/site.ts` |

Write no year into a scene.
