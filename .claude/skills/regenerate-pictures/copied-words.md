# Copied words

Each row is a text that the code of a picture repeats. `PushMessages`,
`HowItWorks` and `PickImage` are in `app/Sources/Gallery/Drawings.swift`.
`Header` is in `Backdrop.swift` next to it.

| In `app/Sources/Gallery` | Has to match |
|---|---|
| `PushMessages`, the token and worker messages | `app/Sources/RunnerEngine/Alerts/AlertCenter.swift` |
| `PushMessages`, the image message | Its title in `AlertCenter.swift`, its text in `app/Sources/RunnerEngine/Images/ImageBuilder.swift` |
| `HowItWorks`, "every 15 seconds" | `pollSeconds` in `app/Sources/RunnerWire/Records.swift` |
| `PickImage`, the base images | `ImageChoice` in `app/Sources/RunnerUI/Window/Pages/ImagesPage.swift` |
| `PickImage`, the label `mac-mini` | `RepoStep` in `app/Sources/RunnerUI/Window/Setup/SetupSteps.swift` |
| `Header` in `Backdrop.swift`, the name and description | The `alt` text of the header in `README.md` |
| `Share` in `Backdrop.swift`, the name and description | `og:image:alt` in `www/src/layouts/Page.astro` |

Write no year into a drawing. "January 4" stays right, "2026-01-09" does not.
