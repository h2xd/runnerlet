---
name: make-release
description: Makes a release of Runnerlet, with a number, a name, its own picture, a list of what is included, and the Runnerlet.dmg file. Covers VERSION, docs/releases, Release.swift, scripts/release.sh, and the checks before and after. Use when asked for a new version or a release, for release notes or "what's new", for the picture of a release, or for the .dmg file.
---

# Make a release

Every release tells a small story: a name, a picture that no other release has, and what is
included. 0.1.0 is "The birth of the app", with a job that hatches from its shell.

Nothing here publishes. Pushing, tagging and `gh release create` wait for a clear yes of the
user, each time.

## Steps

### 1. Pick the number and the name

1. Read `VERSION` and `git log <last tag>..HEAD`. A new feature raises the second part
   (0.2.0), a release with only fixes the third (0.1.1).
2. Offer the user a name of two to five words that says what the release is about, in the
   tone of "The birth of the app". The user picks it.
3. Write the number into `VERSION`.

Done when the user agreed to the name.

### 2. Write what is included

1. Copy `docs/releases/0.1.0.md` to `docs/releases/<number>.md`. Keep the first line
   (`# Runnerlet <number>: <name>`), the picture, and the headings "What is included",
   "Install it" and "Good to know".
2. Write what a user can do now, not what changed in the code. Leave out groups with
   nothing in them. Fixes come last, in one group. When an update needs something of the
   user, say it first.
3. Use plain, short sentences without marketing words, as the README does.

Done when each line is true in the app of this release. Look at the page or the code for each.

### 3. Draw the picture

1. Read the skill `picture-style`. Then change `Release.newest` in
   `app/Sources/Gallery/Release.swift`: the number, and one or two short lines. Put a new
   drawing in the place of the last one. The old picture stays in `docs/releases`.
2. Show one idea, with the white job and its Mac as the characters. Two eyes, like the
   ports of the Mac, make a job alive. The picture may show one real part of the app that
   the release is about, whole and on the pale plate, as 0.1.0 did with the panel. No text
   apart from the name, the number and that part, and nothing that looks like a brand of others.
3. Run `scripts/pictures.sh release` and look at `docs/releases/<number>.webp`, also at a
   width of 400 points. GitHub shows it that small on a phone.

Done when the idea is clear at 400 points without the title, and nothing touches or is cut.

### 4. Make the files

1. Run `scripts/test.sh`. One test checks that the notes and the picture for `VERSION` exist.
2. When views changed, use the skill `regenerate-pictures`, and `regenerate-film` when the
   film shows them.
3. Run `scripts/release.sh`. It makes `dist/release/Runnerlet.dmg`, its signature and `notes.md`,
   and looks at the finished file. macOS asks the user for the password of the Mac, because the
   signature needs the key “Runnerlet update key” from the login keychain. The app refuses an
   update without the signature. The website links to exactly this name.
4. Look at `dist/release/window.png`. It shows the window of the disk image with the icons and
   names of Finder. The names are black, so they have to be on the white card. The drawing is
   `DiskImageArt.swift`, and `DiskWindow.swift` tells Finder the places.

Done when it ends with "Made dist/release/Runnerlet.dmg <number>".

`AppleTool.version` is the version of Apple's container tool that the app installs. Look at
[Apple's releases](https://github.com/apple/container/releases) for a newer one. Raise it only
after the user ran jobs and a build with the new one.

### 5. Let the user try it

A file that was made here has no mark of a download, so macOS does not block it. Only a real
download shows what a new user sees. Ask the user to go through it once on a Mac, up to a
first job.

Done when the user says that it works.

### 6. Publish, after a yes

The first time, the repository needs the settings in `docs/development.md`, under "The
repository on GitHub". Without them the website does not publish and some links end nowhere.

1. Commit, tag `v<number>`, and push both. The picture in the notes comes from the tag.
2. Run the command that `release.sh` printed. A pre-release does not count for the download
   link of the website, so make it a normal one.
3. Open the page of the release. `Runnerlet.dmg.signature` is there next to `Runnerlet.dmg`. The picture shows, and the download has the SHA-256 that
   stands below the notes.
4. The push to `main` also publishes the website, with the workflow `website.yml`. Open the
   website and press its download button once.

Done when `curl -sIL https://github.com/h2xd/runnerlet/releases/latest/download/Runnerlet.dmg`
ends with 200.

## Do

- Make the files again after every change, also after a small one.
- Keep the old notes and pictures as they are.
- Keep the update key. With another one, no app that is out there takes an update any more.

## Don't

- Don't open `dist/Runnerlet.app` or the app in the disk image yourself. It would see the real
  runner of this Mac.
- Don't put a token, a private repository or an address of the home network into the notes.
