# Runnerlet: product requirements

| | |
|---|---|
| Status | Version 0.2.0. December 2026. |
| Host | A Mac with Apple silicon and macOS 26 or newer. A second Mac can watch it. |
| Related | [README](../README.md) for setup and use. [Development](development.md) for tests and pictures. [The engine](engine.md) for its parts, its rules and the messages. |

## Summary

- Runnerlet runs GitHub Actions jobs on the owner's Mac. It is made for private repos, and works with public ones once GitHub asks before code from outside runs.
- Each job gets its own Linux micro-VM from Apple `container`, with the tools of its project in the image. The VM exits after the job and gives its RAM back.
- `Runnerlet.app` has the engine inside: a small program that starts the VMs and records every job. launchd keeps it running when the app is closed.
- The app shows the state in the menu bar, a panel and a window. It also runs on a second Mac and watches the first one over SSH.
- App and engine are written in Swift. The engine uses about 6 MB of RAM, the app in the menu bar about 12 MB.

## Problem

GitHub-hosted runners cost minutes on a private repo. The Mac mini has spare capacity. The owner wants to use it for CI.

A self-hosted runner has three problems:

1. A runner on the owner's own user account can read every file of that user. A job must not see those files.
2. RAM matters most. A runner or a VM that stays up all day wastes RAM that the Mac needs.
3. A job can freeze. Two CI jobs once froze for 23 minutes inside VMs with 1 GiB of RAM, and the Cancel button on GitHub did not stop them.

## Goals

| Goal | How we measure it |
|---|---|
| G-1. Isolate every job from the owner's files. | A job runs in its own VM with no host folder mounted. |
| G-2. Use no RAM when no job runs. | No VM runs when no job is queued. The engine and the app in the menu bar stay under 50 MB together. |
| G-3. Run a normal CI job. | A small job passes in under a minute. |
| G-4. Show the owner what happens: jobs, RAM, CPU, events. | The menu bar answers "does something run". The app answers "what runs now" and "what did it cost" without a shell. |
| G-5. Let the owner stop a stuck job, from either Mac. | Stop Job ends the VM, also a frozen one. |
| G-6. Send only messages that need the owner. | Five switches, two of them off by default. |
| G-7. Show the runner Mac on the Mac the owner works on. | The second Mac shows the same jobs and meters, with no port of our own. One file with AirDrop sets it up. |

## Non-goals

- Jobs that need `services:` or a `container:` image. `container` has no Docker API, so these jobs fail.
- A cluster. The app can watch several Macs, but each one takes its own jobs.
- Running pull requests from outside without a yes. In a public repo, somebody has to approve each one on GitHub first (F-86).
- User accounts or roles in the app. The macOS account and SSH decide who gets in.
- Watching or stopping jobs from a phone. An iPhone only gets messages.
- Changing the settings of the runner from the second Mac.
- An app in the App Store. It is signed ad hoc and not notarized.
- GPU rendering. A Linux guest has no GPU.
- Remote access from outside the home network. The runner needs no inbound port and no VPN.

## Users

The owner of a Mac that runs the jobs, and maybe of a second one for work. The owner glances at the menu bar, stops a stuck job, and changes settings. An iPhone can get messages. The owner is not a full-time operator, so the app must not need daily attention.

## How it works

```text
GitHub (outbound HTTPS only)
   ^   queued jobs, runner config, job results
   |
engine: gh-runner serve (one program, one LaunchAgent)
   |- scheduler   polls GitHub, starts one VM per queued job, tracks results
   |- sampler     reads RAM and CPU of every VM and of the Mac
   |- images      builds the runner images, weekly when idle
   |- alerts      sends messages to the iPhones, through Apple
   |- changes     tells the connected apps what changed
   |- server      answers on engine.sock (everything) and watch.sock (watch and cancel)
   |- SQLite      jobs, samples, events, settings
   |
   |-- Apple container: one micro-VM per job, from the image of the repo or the one its label names
   |
   |-- engine.sock <-- Runnerlet.app on this Mac
   |                     |- menu bar process: item and panel
   |                     |- window process: only while the window is open
   |
   |-- watch.sock  <-- gh-runner bridge <-- SSH <-- Runnerlet.app on a second Mac
```

Steps of one job:

1. A push or a pull request queues the job `check` with the label `mac-mini`, or `mac-mini-node` for the image `node`.
2. The scheduler sees it within 15 seconds and asks GitHub for a single-use runner config.
3. It starts one VM with that config. The runner in the VM takes exactly one job.
4. The job runs. The VM exits. The scheduler reads the result from GitHub and stores it.

## Functional requirements

### Runner control

| ID | Requirement |
|---|---|
| F-1 | Poll GitHub every `poll_seconds` (default 15) for each enabled repo. Match jobs that carry the repo label (default `mac-mini`), alone or with the name of an image behind it (F-68). |
| F-2 | Start one VM per queued job with a single-use (JIT) runner config. Never start two VMs for one job. |
| F-3 | Keep one global cap on running VMs (default 2, up to 64). Share free slots between repos in turn. |
| F-4 | Give each VM its image, memory (default 3 GB, from 512 MB on), CPUs (default 4, whole cores), and 1 GB of shared memory. Mount no host folder. |
| F-5 | Store every job: repo, workflow, branch, run, VM, start, end, and result. The result is the GitHub conclusion, or `cancelled`, `drained`, `vm_exited`, `unknown`. |
| F-6 | When the VM of one job ends within 20 seconds, 3 times, skip that job for 10 minutes and write a `vm_failed` event. |
| F-7 | Check every token when the engine starts and then every hour. Hold a repo with a refused token for 15 minutes. |
| F-8 | On stop, take no new job and wait for running VMs. Each repo has its own wait: 1 minute to 6 hours, 60 minutes for a new repo. Then end the VM and store the job as `drained`. A second signal skips the wait, and so does a container tool that gives no answer for a minute, as at a logout. |
| F-9 | Take no new job while an image build runs. Running VMs go on. |

### Cancel

| ID | Requirement |
|---|---|
| F-10 | Stop Job ends the VM of a running job, also a frozen one. The engine first runs `container kill` for 8 seconds. When that hangs, it ends the host process of the VM. The panel, the page of the job, and a second Mac can all do it. |
| F-11 | A cancel also asks GitHub to cancel the run. This works only with the token permission Actions "Read & write". A refused request does not stop the cancel. |
| F-12 | A cancelled job is stored as `cancelled` and gets no new VM for 1 hour. |
| F-13 | Cancel does not wait for the polling loop. A hung `container` call must not block it. |

### Images

| ID | Requirement |
|---|---|
| F-67 | The user can have several images. Each has a name, a base image, extra apt packages and a runner version. Each repo has one of them. A new runner starts with the image `ubuntu` from `ubuntu:24.04`. An older install keeps the image it had. |
| F-68 | A workflow asks for another image with one label: the label of the repo, a hyphen, and the name of the image, such as `mac-mini-node`. This works in every repo. |
| F-69 | A job whose image does not exist or is not built stays in line. The app says which image is missing, with a button that adds or builds it. |
| F-70 | An image can be deleted when no repo has it and no build of it runs. Its builds and what was built go with it. The last image stays. |
| F-14 | Build every image from one embedded Dockerfile, one at a time. Inputs: base image, runner version (default latest), extra apt packages. The base must come from Debian or Ubuntu, and the build says so when it does not. |
| F-15 | Check every build input. A hostile package name must not reach the Dockerfile. |
| F-16 | Stop the builder VM after every build, also after a failure, so it gives its 2 GiB back. |
| F-17 | Show the build log live. Keep the last 1 MB. |
| F-18 | Build an image again every week and after its recipe changed, when no VM runs. An image that was never built waits for the user. A failed build is tried again after 24 hours. A manual build starts at once. |
| F-19 | Show the age of each image. Warn at 30 days, because GitHub refuses runners that are too old. |

### Measurements

| ID | Requirement |
|---|---|
| F-20 | Read RAM and CPU of every VM, and free RAM, memory pressure, swap, and CPU of the Mac. |
| F-21 | Read every 10 seconds while a VM runs and every 30 seconds when none runs. Read again 3 seconds after a new VM starts, so a short job gets a real CPU value. |
| F-22 | Keep samples 30 days. Keep jobs and events 1 year. |
| F-83 | Keep the highest RAM and CPU of each job with the job, and the limits it ran with. |
| F-84 | Compare the last 50 jobs that passed or failed with the limits. Suggest less RAM when a quarter more than the highest use, plus 512 MB for Linux, is at least 512 MB below the limit. Suggest more when two jobs failed with full RAM. Suggest fewer cores only when all VMs together may ask for more than the Mac has. |
| F-85 | Show a suggestion on the Limits page and in the panel, with a button that takes it. Send no message, and never change a limit without a click. A suggestion that the user hides stays away until the limits change. |

### Window

| Group | Page | Content |
|---|---|---|
| | Overview | Problems, running jobs, passed, failed, average time and last job of 14 days, jobs per day, a row for each repo, CPU and RAM charts, last 5 jobs |
| | Jobs | Every job, with filters by result and repo. One job: RAM and CPU charts, steps from GitHub, Stop Job, Open on GitHub |
| | Activity | All events by day, with filters |
| Runner | Repositories | Add repos and PATs. Pick a token, a label, an image, and a time to finish for each repo. |
| Runner | Runner Images | The images with their recipe, age and repos. Add, edit, build and delete them. The last builds with their logs |
| Runner | Limits | Jobs at the same time, RAM and CPU of a job, the RAM left for macOS, what the last 50 jobs used, and a suggestion (F-84). "Advanced" has fields for exact numbers and the poll time |
| Runner | Alerts | The iPhones that get messages, with a test message for each. A code to add one. Five switches |
| App | General | Open at login, colors (F-89), start and stop the runner, move over from the older version, start fresh, data folder, log |
| App | Menu Bar & Panel | The look of the menu bar item and the panel, with a live preview |
| App | Widgets | The widgets for repos, as they look in the panel, and the options of the chosen one |
| App | Macs | The Macs to watch, their names and order. The Macs that may watch this one, and Invite a Mac |
| App | About | Version, licenses |

| ID | Requirement |
|---|---|
| F-23 | The window has a sidebar with three groups: watching, Runner, and App. With more than one Mac, a picker at its top chooses the Mac. The Runner group shows only for this Mac. |
| F-24 | The Overview has 2 charts: CPU and RAM. Ranges: 1 hour, 24 hours, 7 days, 30 days. Time without readings shows as a gap. |
| F-25 | The CPU chart shows the whole Mac and the jobs together, both as a percent of all cores. The RAM chart shows the whole Mac. |
| F-26 | Pointing at a chart shows its values at that time. Both charts of a page show the same moment. |
| F-27 | Every view updates by itself. The engine checks for changes every 2 seconds while an app is connected, and sends a small snapshot with the names of what changed. A page then loads its own data again. |
| F-28 | A setting is saved when the user changes it. A text field waits for Return or until the user leaves it. |
| F-29 | The first page asks what this Mac should do: run jobs, or watch another Mac. When it finds an older version, it offers to start fresh or to move over. |

### Empty views and errors

| ID | Requirement |
|---|---|
| F-54 | Every empty view says why it is empty and has a button for the next step: add a token, add a repository, switch one on, build the image, copy the `runs-on` line for the first job, or show all jobs. |
| F-73 | What only the user can do shows below "Needs you", on the Overview and in the panel, each with a button. The menu bar item has a mark for it, and the app counts it in the sidebar. |
| F-71 | The setup, a sheet in front of the window, leads a new runner to its first job: token, repo, image, workflow, in this order. It opens the right page on GitHub with the form filled in where GitHub allows it, says why the token needs each permission, and asks GitHub at once whether the token and the repo work. Until the first job ran, "Needs you" leads back to it. The Help menu always does. |
| F-55 | No running job is a normal state. The header of the panel and of the sidebar says so once, with a small cup. The list of running jobs, which would be empty, shows a cup of coffee made of letters, with steam that moves. It rests while nobody can see it, and with Reduce Motion. |
| F-56 | The app shows what keeps jobs from starting: the container service is off, its tool is missing, GitHub does not answer, GitHub refuses a repository, or a VM does not start. Each needs 2 failed tries in a row, and goes away by itself. |
| F-57 | Every error has a button that solves it or leads there. A command for Terminal can be run or copied with one click. An error of the Mac offline, of GitHub, of its rate limit and of a token each has its own words. |
| F-58 | While the runner is away, the window keeps the last values and says so in a bar at the top. Settings that need the runner are locked. What failed to load loads again when it is back. |
| F-59 | A setting that could not be saved stays in its field, with the reason, Try Again and Undo. |
| F-88 | Nothing loads forever. A runner that says nothing for 20 seconds is left and tried again, and a request ends after 60 seconds. A long one, such as an image build, can be stopped. The rest of the page stays usable meanwhile. |
| F-89 | Four color modes: standard, for eyes that mix up red and green, for eyes that mix up blue and yellow, and gray. In the last three, and with "Differentiate without color" of macOS, failed jobs also have stripes. The mode counts for the menu bar item, the panel and the window. |
| F-90 | An app that runs from the disk image or from a download that nobody moved asks to move to Applications, does it after a click, and opens there. |
| F-91 | Every release has a number, a name, a picture and a list of what is in it. The About page leads to those of the version that runs. |

### Public repos

| ID | Requirement |
|---|---|
| F-86 | In a public repo, a job from a fork starts only while GitHub asks a maintainer about every pull request from outside. `pull_request_target` from a fork never starts, because GitHub does not ask about it. |
| F-87 | One button turns this setting on at GitHub. The note about a public repo can be dismissed, and the jobs from forks then still stay away. A short guide in the app says how to use a public repo. |

### Alerts

| ID | Message | Default |
|---|---|---|
| F-30 | A token expires in 14 days or is refused, or it never expires and is older than 90 days. | On |
| F-74 | A repo is public, and GitHub does not ask before all pull requests from outside. | On |
| F-31 | A build failed, an image that a repo has is missing, or it is older than 30 days. One message for each image. | On |
| F-32 | An image build ended well. | On |
| F-33 | Stuck worker: a VM keeps 95 % of its memory and a busy CPU for 2 minutes. | On |
| F-34 | Failed VM: see F-6. | On |
| F-35 | Memory pressure of the Mac is warn or critical for 5 minutes. | Off |
| F-36 | The engine starts, drains, or stops. | Off |

F-30, F-31 and F-74 share one switch, and so do F-33 and F-34. Each message repeats at most once a day while its problem lasts. The ones about an old token and a public repo repeat once a week. The Overview and the panel show the problems with tokens, builds, an old image and stuck workers too.

### Menu bar item and panel

| ID | Requirement |
|---|---|
| F-37 | The menu bar item shows one block for each job slot, and a meter each for CPU and RAM. More than 5 slots show as a number. |
| F-38 | A meter shows the share of the jobs in front of the whole Mac. The user can choose only the jobs or only the Mac, a percent value, or no meter. |
| F-39 | The user chooses how the item looks while no job runs (the same, faded, or a small icon), when names of Macs show, and whether it has colors. |
| F-40 | A click opens a glass panel below the item. A right click opens a short menu. |
| F-41 | The panel shows for each Mac: CPU and RAM, running jobs, last jobs, widgets for repos (F-60), and the last 14 days. Each last job has a card with its time and the RAM and CPU it used. The user chooses the parts, their order, and the number of last jobs. |
| F-42 | A running job in the panel can be stopped there, with one question first. |
| F-43 | The item redraws only when its picture changes. The views of the panel exist only while it is open. |

### Widgets for repositories

| ID | Requirement |
|---|---|
| F-60 | The user can add a widget for each repo, one by one or all at once. The panel shows it below its Mac. It tells if a job runs, how the last one ended, and when. |
| F-61 | Each widget has its own name, size (small or wide), number (jobs that passed, average time, number of jobs, or none) and chart (last 10 jobs, last 14 days, or none). Numbers count 14 days. |
| F-62 | The Widgets page shows the widgets with their real values. A click picks one to change, dragging moves it. |
| F-63 | A widget can also put a mark in the menu bar: a short name with a sign for passed, failed, stopped, running, or no job yet. The sign tells them apart without color. |
| F-64 | A click on a widget opens the jobs of its repo. |
| F-65 | A widget goes away with its repo or its Mac. It stays while the Mac is only out of reach. |
| F-66 | With fewer than two repos, the Widgets page says what widgets are for and offers to add a repo or a Mac. |

### Engine and login

| ID | Requirement |
|---|---|
| F-44 | The engine is a LaunchAgent. It starts at login and goes on when the user quits the app. The General page starts and stops it. |
| F-45 | The agent keeps the label of the version before the app, so launchd never runs two engines at once. |
| F-46 | Move Over stops the older version, copies its repos, tokens, settings and history, and starts the new engine. The old folder stays unchanged. When the copy fails, the older version starts again, and no copied token stays behind. |
| F-72 | Start Fresh stops the runner, puts its data into the Trash, and starts an empty one with the setup. The user confirms it first. It also takes the place of an older version, whose folder stays unchanged. When it fails, everything is as before. |
| F-47 | The app opens at login. It sets this once, on the first start. The General page has the switch. |
| F-48 | After an update of the app, the old engine goes on until no job runs. Then the new one takes over. It also waits for a build. |
| F-75 | After an update, the keychain does not know the new engine. The app then asks for a click on Allow…, and macOS asks for the password once for each token. No dialog comes up without a click. |
| F-76 | When Apple's container tool is missing, the app installs it after a click: it gets the installer of the version it was made with from Apple's releases, checks its hash and the signature of Apple, runs it, turns off Rosetta for builds when Apple's tool has no settings yet, and starts the service. macOS asks for the admin password. The app never updates the tool on its own. A tool whose answers it cannot read is a problem of its own, with its own way out. |
| F-92 | After a restart of the Mac, Apple's service is off. The engine starts it, once, when it starts itself. |
| F-94 | The app asks GitHub once a day for the newest release, and shows a newer one in the panel and on the About page. The user can turn this off. |
| F-95 | Update on the About page downloads the release, checks it, replaces the app and opens it again. Nothing is downloaded before the click. A failed check changes nothing. |
| F-96 | An update needs a signature from the key of the project, the same bundle ID, the number of its release, a higher number than the app has, and a macOS that can run it. |
| F-93 | When the app is gone for five minutes, the engine takes no more jobs, waits for the running ones, and takes its LaunchAgent away. |

### Second Mac

| ID | Requirement |
|---|---|
| F-49 | The app watches other Macs over SSH. It starts `gh-runner bridge` there, which connects to `watch.sock`. |
| F-50 | Another Mac can see jobs, usage and activity, and cancel a job. The engine refuses every other request on `watch.sock`. |
| F-77 | Invite a Mac makes a file for the other Mac and opens AirDrop. The file can also be saved. It has a key that works once, for one hour, and only to hand in another key. |
| F-78 | The other Mac opens the file and asks once. Then it makes its own key, which never leaves it, hands in the public half, and shows the runner. It checks the host key from the file, so no other Mac can take the place of the runner. |
| F-79 | The key of an invited Mac can start `gh-runner bridge` and nothing else: no shell, no files, no other port. |
| F-80 | The Macs page of the runner lists the invited Macs and the open invitations. Remove ends the connection at once, and Take Back ends an invitation. |
| F-81 | When Remote Login is off, Invite a Mac says so and opens the right page of System Settings. It goes on when Remote Login is on. |
| F-82 | A Mac can also be added with an address and an SSH key that the owner has already. |
| F-51 | The app tries a new Mac before it adds it. When it cannot connect, it says why and what to do (F-57). |
| F-52 | A lost link comes back by itself. The app tries again after 1 second, then more slowly, up to 60 seconds. It tries at once after the Mac wakes up and when the panel opens. |
| F-97 | The About page shows each watched Mac with an older version. It gets no right to update that Mac. |
| F-53 | Two versions that do not understand each other say which one needs an update. |

## Non-functional requirements

| ID | Requirement | State |
|---|---|---|
| N-1 | The engine and the app in the menu bar use under 50 MB of RAM and under 1 % of a core together. | Measured with made-up jobs and widgets for 5 repos: engine 6 to 7 MB and 0.2 % of a core, app about 13 MB, 25 to 30 MB once the panel was open, and under 0.1 % of a core |
| N-2 | One app with one engine inside, in one language, with no package from outside. SQLite comes with macOS. | Met |
| N-3 | A PAT lives only in the login keychain, and macOS gives it only to the engine that saved it. The database, the app, and the logs never hold it. | Met. Tests search the answers, the log, and the database for it. |
| N-4 | No network port. The engine listens on two sockets with mode 600 in the data folder. | Met |
| N-5 | The second Mac gets in through SSH only, and only to watch and cancel. | Met. One test sends every other request and expects a refusal. Another one invites a Mac with the real `ssh` and `sshd`, and then tries to get a shell and a port with its key. |
| N-6 | A closed window uses no RAM. It is its own process, 40 to 75 MB while it is open. | Met |
| N-7 | An update of the app stops no running job. | See F-48 |
| N-8 | The app works in the light and the dark look. Pictures and meters have words for VoiceOver. A color blind person can tell passed from failed and CPU from RAM (F-89). | A test looks at the colors of each mode through the eyes it is for. VoiceOver is not checked. |
| N-9 | A restart loses no job. It drains first. | Met. A job that ran during a deploy ended with `success`. |
| N-10 | The window works from 760 by 520 points, and no page changes its size. | It cannot get smaller. `Gallery` checks both. |
| N-11 | The sampler adds little load. The one program it starts is `container stats`, once per round. | Part of N-1 |
| N-12 | The cup of coffee adds no RAM that shows, and under 0.1 % of a core while it is seen. | Measured: 0 MB, 0.03 % of a core |

## Decisions

| Decision | Why |
|---|---|
| One program replaces a bash loop. | One process gives exact job records and one LaunchAgent. |
| Swift for the engine too. The first versions had it in Go. | One language, and one set of types for what both sides say, which the compiler checks. It needs half the RAM, wakes up less than once a second instead of 18 times, and its file has 1.7 MB instead of 11 MB. |
| A native Mac app instead of a page on the network. | The state is always in the menu bar. There is no password, no certificate and no open port to look after. |
| The engine is a LaunchAgent of its own, not a part of the app process. | Jobs go on when the app is closed, updated, or crashed. |
| The LaunchAgent keeps its old label. | launchd then never runs both versions, and two engines never fight over the same VMs. |
| Two Unix sockets, one of them with fewer rights. | Only the owner's user can open them. The second Mac reaches only the socket that can do little. |
| SSH for the second Mac, not a protocol of our own on the network. | SSH already has keys, encryption and a login. macOS brings it. |
| An invitation carries a key that is good for one trade, not the lasting key. | A copy of the file is of no use after an hour, or after the first Mac opened it. The lasting key is only on the Mac that uses it. |
| The list of invited Macs is `~/.ssh/authorized_keys`, not the database. | `sshd` reads this file, so there is no second list that could say otherwise. The owner can read and change it by hand. |
| One JSON object per line. | Requests, answers and changes share one connection, also through SSH. |
| A watcher checks for changes and sends their names with a snapshot. | One task serves all connected apps, and it rests when none is connected. |
| The CPU and RAM of the Mac come from the kernel, not from `top`. | `top` cost more CPU than everything else. The kernel gives the same numbers in one call, with no child process. |
| The window is a second process. | SwiftUI keeps the memory of a window after it closed. Only the end of a process frees it. |
| No watching or stopping from the phone. | Messages are enough there. |
| Web Push for the iPhone, not ntfy or an app of our own. | ntfy needs its app and one more server, and who knows the topic reads along. An own app needs a paid Apple account. Web Push goes straight to Apple, encrypted, and the page for it is a plain file. |
| Messages are off until an iPhone is added. | The app is on other Macs too, and those only watch. |
| One micro-VM per job, not a long-lived runner. | Each job has its own kernel and no host files. The RAM comes back when the job ends. |
| Single-use (JIT) runner config. | A runner takes one job and cannot be reused by a later job. |
| Apple `container`, with Rosetta off for the builder. | The Mac mini has no Rosetta. The image is arm64 only. |
| A fine-grained PAT, not a GitHub App. | One person and one account. A PAT is simpler. The cost is the broad permission Administration "Read & write". |
| Several images with a name, one for each repo. The first version had one for all. | Projects need different tools. One image with everything is large, and every change to it touches every repo. |
| The name of the image is a part of the label, not a second label. | GitHub gives a job to any runner that has at least its labels. A job for `mac-mini` could take the VM made for `mac-mini` and `node`. |
| Images are recipes in the app, not a Dockerfile in each repo. | One Dockerfile keeps the runner and its user right. A base image and a list of packages cover the rest. |
| MIT license. | Short and well known. The app has no code of others inside, and carries the text. |
| Many repos, a token list, one global VM cap with round-robin. | Protects the RAM of the Mac. No repo starves. |
| Widgets for repos are in the panel, not on the desktop. | macOS runs a desktop widget in a process of its own and decides when it updates. The panel is always current and costs nothing while it is closed. |
| Tokens in the keychain, not in files or in SQLite. | Any app of the user can read a file. The keychain gives a token only to the program that saved it. The price is one question for the password after an update. |
| The older keychain of macOS, not the one for data protection. | The newer one needs a certificate from Apple. |
| The app gets the container tool itself, with the installer that Apple signed. | One click instead of a download by hand. Root checks the hash of its own copy, so no other app can swap the file. |
| Faster sampling while a VM runs. | A job lasts 30 to 40 seconds. A 30-second pace gave one reading and a CPU value of 0. |
| Stuck worker needs memory and CPU. | A VM with full file cache but an idle CPU is not frozen. The two frozen jobs showed 99 % memory and 200 % CPU. |
| Updates are signed with a key of the project. | There is no certificate from Apple that could vouch for them. The private key is in the keychain of the Mac that makes the releases. If it is lost, everybody has to install one version by hand. |
| Quiet alerts by default. | Every restart sent 4 messages, and 17 messages came in one day. The owner asked for important messages only. |
| 2 GiB is the least for a job that builds a web project. | 5 typechecks in parallel peak at about 800 MB. With the runner and the OS, a 1 GiB VM thrashes and freezes. |

## Evidence

| Fact | Value | Source |
|---|---|---|
| Images from other bases | `ubuntu:24.04`, `node:24-bookworm` and `python:3.14-bookworm` built in 35 to 57 s. The runner starts in each, as the user `runner`. `alpine` stops with a clear message. | Builds with the real container tool |
| Apple takes the signature of a message | With it, a made-up iPhone gives `BadDeviceToken`. With a broken one, `BadJwtToken` comes first | Requests to `web.push.apple.com`, December 2026 |
| First live CI jobs | 43 s and 36 s, both `success` | Job rows in the database |
| Job start after queue | within the 15-second poll, then the VM boots | Observed |
| 1 GiB VM, typecheck | Did not finish in 200 s. The probe VM froze like the CI VMs. | Probe VM |
| 2 GiB VM, typecheck | 1 to 2 s. Peak 1155 MB used, with 350 MB reserved as a stand-in for the runner. | Probe VM. The 350 MB is an estimate. |
| Per-VM CPU units | `cpuUsageUsec` over wall time, times 100, is percent of one core. 7 readings gave 199.7 to 200.0 % for 2 busy loops. | Probe VM |
| `container kill` on a healthy VM | Ends the VM in about 0.1 s | Probe VM |
| Ending the runtime process of a VM | Removes the VM from `container list` in about 1 s | Probe VM |
| Engine while it watches jobs | 6.5 MB, 0.19 % of a core, 0.9 wakeups a second | Release build with a stand-in for the `container` tool and for GitHub, 5 repos, 2 jobs, 2 apps connected |
| Engine without a job | 5.3 MB, 0.07 % of a core, 0.3 wakeups a second. The Go version on the same data: 10.2 MB, 0.08 %, 18 wakeups | The same, 60 s each at the same time, no app connected |
| App in the menu bar | about 12 MB, or 13 MB with widgets and marks for 5 repos. 25 to 30 MB once the panel was open, also after 60 openings. Under 0.1 % of a core, about 1 % while the panel is open | Release build, demo engine with made-up jobs |
| Window | 40 to 60 MB, 75 MB after a look at every page, about 100 MB for the first two seconds. About 0.5 % of a core on the Overview while 2 jobs run. Free again after closing | Release build, demo engine with made-up jobs |

## Limits and risks

| Risk or limit | Effect | Mitigation |
|---|---|---|
| One user account runs the engine and the VMs. | A VM escape would reach the owner's files. | VM isolation, no host mounts. One account cannot avoid this. |
| The PAT needs Administration "Read & write". | A stolen token can change the repo settings. | One repo, short expiry, the keychain, no PAT in the VM. |
| The JIT config sits in the environment of the short-lived `container` process. | The same user can read it for a few seconds. | The config is single-use. |
| Whoever opens an invitation first can watch. | They see the names of repos and jobs, and can cancel jobs. | It works once, for one hour. The Macs page shows who took it, and Remove ends it. |
| Remote Login has to be on for a second Mac. | The Mac answers to SSH on its network, also with a password. | It is off until the owner wants a second Mac. |
| A second Mac with the owner's own SSH key has a full login. | The limit to watch and cancel holds for the app, not for a person with the key. | Use an invitation, or keep the key on the owner's own Mac. |
| The old data folder stays after Move Over. | The tokens exist twice, once in plain files. | The app lists it below "Needs you" until the files are deleted. |
| Someone with the password of the Mac, or root. | They can read the keychain. | The keychain cannot avoid this. Give tokens a short expiry and few repos. |
| The Mac mini is offline. | Jobs stay queued. | Change `runs-on` back to `ubuntu-latest`. |
| The label of one Mac starts with the label of another, such as `mac` and `mac-mini`. | The first Mac reads `mac-mini` as its image `mini` and shows a problem. | Take labels that do not start alike. |
| Every image and its base need disk space. | The disk fills up with many images. | Deleting an image removes what was built. The base image stays, because other things may use it. |
| Jobs have no `sudo`. | A job cannot install a package. | Add the package to the image. |
| A pull request from a fork of a public repo runs code on the runner. | Code runs in a VM, but the VM can use the network of the Mac. | GitHub asks first, and the engine leaves the job alone until it does (F-86). In a private repo, keep "Run workflows from fork pull requests" off. |
| The LaunchAgent runs only while the user is logged in. | No jobs after a log out. | Keep the user logged in. |
| `container stop` and `container kill` hang on a frozen guest. | The normal stop fails. | Cancel ends the host process (F-10). |
| The app is ad-hoc signed. | macOS blocks a downloaded copy the first time. | Allow it in System Settings, under Privacy & Security. |

## Not built yet

| Item | Why it matters |
|---|---|
| A reaper for VMs whose job GitHub already ended | A frozen VM kept running 23 minutes after GitHub marked its job cancelled. Stop Job in the app fixes this by hand. |
| A maximum VM lifetime | A job that never ends keeps its VM. |
| Cleaning up after builds | A new build of an image can leave old layers on the disk. `container image prune` deletes them by hand. |

## Not verified

- The engine in Swift over a longer time. On 2026-12-25 it started a VM for a real job on the owner's Mac. The other live jobs under Evidence ran with the Go version before it. On copies of the same data both gave the same answers.
- The token expiry header of GitHub. The parser handles the documented format, but no real PAT was checked.
- The real GitHub cancel call and the real step data. Tests use a fake GitHub.
- A truly frozen guest where `container kill` hangs. That path is tested with a fake script.
- Move Over and Start Fresh with the live older version. The copy of its data worked with a copy of the live database without the tokens. The rest ran with a small made-up folder and a test agent of launchd.
- The setup with a real token. The demo stands in for GitHub.
- The login keychain and its window. Tests use a keychain in a temporary file.
- Installing Apple's container tool with the button. Its download and its checks ran, the installer itself did not.
- The start of Apple's service after a restart of the Mac. Tests use a fake tool.
- Versions of Apple's tool after 1.7.1.
- A downloaded copy of the app on a Mac that never saw it: Open Anyway, and whether launchd then starts the engine.
- The link between two real Macs. A test runs the whole way with the real `ssh` and `sshd`, but on one Mac and without AirDrop.
- The button that opens Remote Login in System Settings.
- Clicks in the real app on a screen: the menu bar item, the panel, and dragging to change the order.
- The switch for opening at login.
- VoiceOver in the app.

## How we check it

- Tests for the engine with a fake GitHub, a fake `container` tool and a clock that the test moves. Swift 6 checks for data races when it compiles.
- Tests for the app: the link to the engine, the settings, and the numbers. Some run the app's link against the real engine.
- `EngineDemo` runs the real engine with made-up jobs, in 11 scenes.
- `Gallery` draws every view to a picture, light and dark, with the data of the demo. It fails when a page does not fit its window. It can also print the RAM that each view needs, and it makes the pictures of the README.
- A probe VM for each fact that depends on the real `container` tool.

## Glossary

| Word | Meaning |
|---|---|
| Engine | The program that runs the jobs. The app calls it "the runner". |
| Job | One GitHub Actions job. It gets one VM. |
| Runner | In the engine: the GitHub program that takes one job and runs inside the VM. |
| Image | What a VM starts from: a Linux with the runner and the tools of a project. It has a name and a recipe. |
| Recipe | What goes into an image: the base image, the extra packages, and the version of the runner. |
| Slot | Room for one running job. The number of slots is the cap on running VMs. |
| Panel | The glass view below the menu bar item. |
| Widget | A small tile in the panel that shows how one repo runs. |
| Mark | The short name and sign of one repo in the menu bar item. |
| Invitation | The file that lets another Mac watch. It ends in `.runnerlet`. |
| Guest | In the engine: another Mac that may watch this one. |
| Bridge | `gh-runner bridge`, the program that a second Mac starts through SSH. |
| JIT config | A single-use runner registration that GitHub creates on request. |
| Label | A word on a job (`mac-mini`) that tells GitHub which runner may take it. |
| Drain | Stop new jobs and wait for the running ones. |
| Sample | One reading of RAM and CPU. |
| Bucket | One point of a chart. It averages the samples of a time slice. |
| Pass | What an iPhone hands to the Mac, so that the engine can send messages to it. |
| Stuck worker | A VM that uses nearly all its memory and keeps the CPU busy. It is probably frozen. |
| Topic | A short name that tells the app what changed, such as `jobs`. |
