<h1><img src="docs/images/header.webp" alt="Runnerlet, a GitHub Actions runner for your Mac. Every job gets a fresh, small Linux VM."></h1>

**Runnerlet is a self-hosted GitHub Actions runner for Mac.** It runs every job in
a fresh Linux VM with [Apple's `container` tool](https://github.com/apple/container).
When a job ends, its VM is gone and macOS has the RAM back. A native app in the
menu bar shows what runs, how much RAM and CPU it takes, and how it went.

**It is made for private repositories.** [Public ones](#public-repositories) work too,
once GitHub asks you before code from outside runs.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/desktop-dark.webp">
  <img src="docs/images/desktop.webp" alt="Runnerlet on a Mac: the window with two running jobs and the results of the last 14 days, and next to it the open panel below the menu bar">
</picture>
</p>

[What it does](#what-it-does) ·
[A look around](#a-look-around) ·
[How it works](#how-it-works) ·
[Pros and cons](#pros-and-cons) ·
[Get started](#get-started) ·
[Images](#images-for-repositories-and-workflows) ·
[Public repositories](#public-repositories) ·
[Second Mac](#watch-from-a-second-mac) ·
[Questions](#questions) ·
[Ideas and bugs](#ideas-and-bugs) ·
[License](#license)

## What it does

- **Runs jobs on your Mac.** Put `runs-on: mac-mini` into a workflow. The job
  then runs at home, not in GitHub's cloud.
- **Starts each job clean.** A new VM for every job, and none of your files in
  it. When no job waits, no VM runs, and macOS has its RAM back.
- **Fits each project.** Build one image with Node.js and one with Python. Pick
  one for each repository, or for a single workflow.
- **Shows it all at a glance.** Jobs, CPU and RAM in the menu bar. A click opens
  the panel, one more click the window with every job and setting.
- **Uses what you allow.** You set how many jobs run at once, and the RAM and
  CPU of each. After 50 jobs, the app tells you when other limits fit better.
- **Makes way for you.** Pause new jobs for an hour, until a time you pick, or at
  the same hours every week. Jobs that run finish first.
- **Watches from your other Mac.** Send it an invitation with AirDrop. The same
  app then shows the runner there, and can stop a job.
- **Calls you only when needed.** The panel lists what is up to you, such as a
  token to renew, with a button for it. Your iPhone can get it as a message.

## A look around

### The panel

It opens below the menu bar item. When something is up to you, it comes first.
Each of the last jobs has a card with the time, RAM and CPU it took.

<table>
  <tr>
    <td width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.webp">
        <img src="docs/images/panel.webp" alt="The panel: CPU, RAM, two running jobs, a card for each of the last two jobs with the RAM and CPU it used, a hint that 2.5 GB for each job is enough, and the last 14 days">
      </picture>
    </td>
    <td width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/widgets-dark.webp">
        <img src="docs/images/widgets.webp" alt="The panel with widgets for three repositories">
      </picture>
    </td>
    <td width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/todo-dark.webp">
        <img src="docs/images/todo.webp" alt="The panel with a list on top, Needs you: renew a token that expires in 5 days, and decide about pull requests from outside. Each has a button.">
      </picture>
    </td>
  </tr>
  <tr>
    <td align="center"><b>At work</b></td>
    <td align="center"><b>With widgets for repositories</b></td>
    <td align="center"><b>When it needs you</b></td>
  </tr>
</table>

### The menu bar item

One block for each job that can run at the same time, and a meter each for CPU
and RAM. With more than 5 slots, a number takes the place of the blocks. You
choose between bars, numbers, colors, and a mark for each repository.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/menubar-dark.webp">
  <img src="docs/images/menubar.webp" alt="Four looks of the menu bar item: plain meters, numbers, colors, and marks for repositories">
</picture>
</p>

### One job

How much RAM and CPU its VM uses, how long each step took, and a button to stop
it, even when it is frozen.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/job-dark.webp">
  <img src="docs/images/job.webp" alt="The page of a job with charts for RAM and CPU and the steps from GitHub">
</picture>
</p>

### Repositories

Each repository has its label, its image and its token. A switch turns it off
for a while.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/repos-dark.webp">
  <img src="docs/images/repos.webp" alt="The Repositories page with five repositories and two GitHub tokens">
</picture>
</p>

### Pause

Need the Mac for yourself? The pause button in the panel holds new jobs for 30
minutes, an hour, 4 hours, until the morning, or until you resume. The Pause page
does the same at fixed hours every week. With **Advanced** on, a pause holds only
the jobs that match a regular expression, such as `nightly|e2e`.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/pause-dark.webp">
  <img src="docs/images/pause.webp" alt="The Pause page: a pause with an end, pause hours from Monday to Friday, and a pattern with the jobs of the last 50 that it matches">
</picture>
</p>

### Colors for every eye

Green and red look nearly the same to many people. On the **General** page, pick the
colors that you can tell apart. They count everywhere: in the menu bar, the panel and
the window. In the three other modes, failed jobs also have stripes, so color is not the
only sign.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/colors-dark.webp">
  <img src="docs/images/colors.webp" alt="The same two weeks of jobs in four color modes: Standard with green and red, Blue and Orange, Teal and Red, and Gray. In the last three, failed jobs have stripes.">
</picture>
</p>

## How it works

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/how-dark.webp">
  <img src="docs/images/how.webp" alt="Five steps: a job waits on GitHub, the engine asks every 15 seconds, a VM starts from your image, the job runs apart from your files, and at the end the VM is gone and macOS has its RAM back. The engine works without the app too, the app shows it and has the settings, and your other Mac watches over SSH.">
</picture>
</p>

1. A push queues a job on GitHub.
2. The engine asks GitHub for new jobs every 15 seconds. It needs no open port
   and no VPN, because it only makes calls to the outside.
3. It gets a runner registration that works for one job only, and starts a VM
   with it from the image of the repository.
4. The runner in the VM takes the job and runs its steps.
5. The VM ends and is deleted. The engine writes down the result, the time, and
   the RAM and CPU the job used.

The **engine** is a small program without a window. macOS starts it at login and
it keeps going when you quit the app. The app calls it "the runner". The **app**
shows what the engine does and holds every setting. Both are written in Swift.
[Apple's `container`](https://github.com/apple/container) starts the VMs.

## Pros and cons

**Pros**

- **No GitHub-hosted minutes.** Your Mac does the work.<sup>1</sup>
- **Clean and apart.** Each job has its own VM and sees none of your files.
- **Nothing runs when nothing happens.** No VM waits for work.
- **Your tools are ready.** They are part of the image, so a job does not
  install them each time.
- **Small and native.** Engine and app need about 20 MB of RAM together, and under
  40 MB after you opened the panel.
- **Private.** No open port, no extra account, no other cloud in between.
- **Stops what hangs.** Also a frozen VM that GitHub's Cancel button does not
  reach.

**Cons**

- **Linux on ARM only.** No jobs for macOS, iOS, Windows or x86. Do you need macOS?
  [Tell me about it](#ideas-and-bugs).
- **No Docker inside a job.** `services:`, `container:` and `docker build` do
  not work.
- **Your Mac has to be on,** with you logged in. The engine keeps it awake, but a
  MacBook with a closed lid still sleeps.
- **A few jobs at a time.** One Mac has only so much RAM. Two jobs are the
  default.
- **You look after the images.** They need disk space, and a job cannot use
  `sudo` to add a package.
- **Public repositories need care.** Anybody can send a pull request there. Let GitHub
  ask you first, see [Public repositories](#public-repositories).
- **Not checked by Apple.** macOS blocks the app the first time, and you allow it in
  System Settings. It needs macOS 26 or newer.

<sup>1</sup> GitHub announced a fee of $0.002 a minute for self-hosted runners
and then [postponed it](https://github.blog/changelog/2025-12-16-coming-soon-simpler-pricing-and-a-better-experience-for-github-actions/).
Their pricing page has the current state.

It is a good fit for private projects and a Mac that is on anyway. For a public
project with many contributors, for x86 or for hundreds of jobs an hour, stay with
GitHub's own runners.

## Get started

You need a Mac with Apple silicon and macOS 26 or newer.

### 1. Install the app

1. [Download Runnerlet.dmg](https://github.com/h2xd/runnerlet/releases/latest/download/Runnerlet.dmg)
   and open it.
2. Drag Runnerlet into Applications, and open it there.
3. macOS blocks it the first time, because Apple has not checked this app. Press
   **Done**, not Move to Trash.
4. Open System Settings, **Privacy & Security**, and scroll down to Security. Press
   **Open Anyway** and enter the password of your Mac. The button is there for
   [about an hour](https://support.apple.com/guide/mac-help/mh40616/mac) after you tried
   to open the app.

**Rather build it yourself?** You need Apple's Command Line Tools, not Xcode. Wait until
the first command is done. `install.sh` builds the app, copies it to `/Applications` and
opens it, and macOS does not block it.

```sh
xcode-select --install
git clone https://github.com/h2xd/runnerlet
./runnerlet/scripts/install.sh
```

### 2. Install Apple's container tool

It runs the VMs. When it is missing, the first page of the app has an **Install**
button. The app then downloads the installer of version 1.7.1, which Runnerlet was made
with, from [Apple's releases](https://github.com/apple/container/releases), checks that it
is signed by Apple, runs it and starts the service. macOS asks for your admin password.
After a restart of the Mac, the engine starts the service again.

**You have the tool already, and its service runs?** It builds images with the help of
Rosetta by default. The images here are ARM only, so turn that off, as the app does when it
starts the service. Is there a file `~/.config/container/config.toml` already? Then write `rosetta = false` below
`[build]` in it, and leave out the first two lines here:

```sh
mkdir -p ~/.config/container
printf '[build]\nrosetta = false\n' > ~/.config/container/config.toml
container system stop && container system start --disable-kernel-install
```

### 3. Set it up

Choose **Run jobs on this Mac**. The app then leads you to the first job, one step
at a time. It opens the right pages on GitHub and says what each one is for.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/guide-dark.webp">
  <img src="docs/images/guide.webp" alt="The first page of the setup, Set up this Mac, with its four steps: connect to GitHub, choose repositories, build the image and run a first job. Below them, a note says that it is made for private repositories, with a button that explains public ones.">
</picture>
</p>

1. **Connect to GitHub.** A button opens the form for a token, with the name, the
   90 days and the permissions filled in. Pick your repositories there, and paste
   the token into the app. The app asks GitHub at once whether it works.
2. **Choose repositories.** The list has every repository that the token reaches.
   Take one or several, and choose a label for their jobs, such as `mac-mini`.
3. **Build the image.** Every job starts from it. The first build takes a few
   minutes, and you can go on in the meantime.
4. **Run a first job.** Copy a small workflow into the repository, or hand the
   prompt to your coding agent. Saving the workflow on GitHub starts the job.

The token needs two permissions, both "Read and write":

| Permission | What for |
|---|---|
| Administration | Registers a runner for each job. GitHub has no smaller permission for that. It also covers the settings of the repository, so pick only repositories that run here. |
| Actions | Finds the jobs that wait, reads how they ended, and stops one. |

**Finish Later** closes the setup, and what you did stays. **Set Up This Mac…** in
the Help menu opens it again.

### 4. Use it in a workflow

```yaml
jobs:
  test:
    runs-on: mac-mini
```

`mac-mini` is the label of the repository. Change it on the Repositories page.

## Images for repositories and workflows

An image is what a VM starts from: a Linux with your tools. Make as many as you
need on the Runner Images page.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/images-dark.webp">
  <img src="docs/images/images.webp" alt="The Runner Images page with three images: ubuntu, node and python">
</picture>
</p>

An image has a name and a recipe:

| Part | Example | Note |
|---|---|---|
| Base image | `node:24-bookworm` | Any public image for ARM made from Debian or Ubuntu. There is a list to start with: Ubuntu, Node.js, Python, Go, Rust and Java. |
| More packages | `build-essential zip` | From `apt`. `git`, `curl`, `jq` and `unzip` are always there. |
| Runner version | empty | Empty takes the newest one. GitHub refuses old ones. |

**For a repository**, pick its image on the Repositories page. Every job with
`runs-on: mac-mini` then starts from it.

**For one workflow or one job**, add the name of the image to the label. This
works in every repository:

```yaml
jobs:
  web:
    runs-on: mac-mini          # the image of the repository
  scripts:
    runs-on: mac-mini-python   # the image "python"
```

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/pick-dark.webp">
  <img src="docs/images/pick.webp" alt="The label mac-mini leads to the image of the repository, here node. The label mac-mini-python leads to the image python.">
</picture>
</p>

It is one label with the name inside, not a list of two. With two labels,
GitHub could give the VM to another job.

The engine builds each image again once a week, and after you change its recipe.
It waits until no job runs. Only the first build of an image is up to you, with
**Save and Build** or **Build**. When a job asks for an image that is not there,
it waits, and the app tells you.

## Public repositories

In a public repository, anybody can open a pull request, and a workflow runs its code.
That is fine on GitHub's machines. On your own Mac, you want to say yes first.

**1. Let GitHub ask you.** In the repository, open **Settings**, **Actions**, **General**.
Under [Approval for running fork pull request workflows from contributors](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository#controlling-changes-from-forks-to-workflows-in-public-repositories),
choose **Require approval for all external contributors**. The button **Require Approval**
in Runnerlet does the same with one click.

**2. Look before you approve.** A run from outside now waits for a maintainer. Read what
it changes in `.github/workflows`, and in the scripts that a job starts. Then
[approve the run](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks).

**3. Or take no pull requests from outside.** Under **Settings**, **General**,
**Pull requests**, choose
[Collaborators only](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/disabling-pull-requests).

Your Mac adds a lock of its own:

| Job | What this Mac does |
|---|---|
| Of somebody who can push to the repository | Runs it |
| Of a pull request from a fork, and GitHub asks you about each one | Runs it after your yes |
| Of a pull request from a fork, and GitHub does not ask about all | Leaves it on GitHub |
| Of a pull request from a fork that was in line before GitHub began to ask | Leaves it on GitHub. If you trust its code, cancel the run and run it again |
| Of `pull_request_target` from a fork | Never runs it, because GitHub [does not ask](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks) about it |

**Dismiss** puts the note about a public repository away. The lock stays: jobs from forks
still do not run here. The switch for each repository is on the Repositories page.

**What is left.** A job runs in a small VM that is deleted after it, but it can use your
network. And GitHub, not your Mac, decides which waiting job a runner gets, so the
setting in step 1 is the lock that counts. GitHub's own advice is to
[almost never](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners)
use own runners for public repositories.

Some events start a workflow without asking you, such as `issue_comment` and
`workflow_run`. In a public repository, keep the label of this Mac out of such a workflow.

## Widgets for repositories

With two or more repositories, each can have a widget in the panel. Add them on
the **Widgets** page. Click one to change it, and drag it to another place.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/edit-dark.webp">
  <img src="docs/images/edit.webp" alt="The Widgets page with three widgets and the options of the first one">
</picture>
</p>

| Option | Choices |
|---|---|
| Name | The name of the repository, or your own |
| Size | Small, two in a row, or wide |
| Number | Jobs that passed in 14 days, average time, number of jobs, or none |
| Chart | The last 10 jobs, the last 14 days, or none |
| Show in the menu bar | A short name with a mark for the last or the running job |

The **Menu Bar & Panel** page changes the rest, with a live preview: bars,
numbers or nothing for each meter, colors, what to show while no job runs, and
the parts of the panel with their order.

## Watch from a second Mac

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/macs-dark.webp">
  <img src="docs/images/macs.webp" alt="The Macs page. The app shows a Mac mini and a Mac Studio, and a MacBook Pro may watch this Mac. Below it is the button Invite a Mac.">
</picture>
</p>

The app on another Mac shows the same menu bar item, panel and pages. It can
see everything and stop jobs. It cannot change settings, and it never sees a
token.

1. [Install the app](#1-install-the-app) on the other Mac too. It does not need Apple's
   `container` tool to watch.
2. On the Mac that runs the jobs, open **Macs** and press **Invite a Mac…**. The
   first time, it asks you to turn on **Remote Login** in System Settings.
3. Press **Send with AirDrop…** and pick the other Mac.
4. Open the file on the other Mac and press **Watch**.

**What happens with the keys?** The invitation has a key that works once, for one
hour, and only to hand in another one. When you press Watch, the other Mac makes
its own key, which never leaves it, and hands in the public half. The Mac that
runs the jobs notes it in `~/.ssh/authorized_keys`, with a limit: this key can
watch and stop jobs, and nothing else. It opens no shell and no files.

**To end it**, press **Remove…** next to that Mac on the Macs page. Its
connection ends at once.

You can also use an SSH key that you have already. Choose **Watch Another Mac…**
and enter an address such as `macmini.local`, `name@address`, or a name from your
SSH config. Such a key is a normal login, without the limit.

Do two Macs run jobs? Give them different labels, and let no label start with the
other one. A Mac with the label `mac` reads `mac-mini` as its image `mini`. `mini` and
`studio` are fine.

## Messages on your iPhone

They are off until you add an iPhone. On the Mac that runs the jobs, open the
**Alerts** page and press Add Your iPhone…

1. Point the camera of the iPhone at the code. The Runnerlet page opens in Safari.
2. Add the page to the Home Screen, open it there and tap Turn On Messages.
3. Tap Send to Mac, pick your Mac in AirDrop and open the file there. The first
   message comes at once.

You need no account and no other app, only iOS 18.4 or newer. An iPad works too.
The messages take the same way as those of any website, through Apple, and only
your iPhone can read them. The page is a plain file and sends nothing anywhere.
Each problem comes at most once a day, and the calm ones once a week.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/push-dark.webp">
  <img src="docs/images/push.webp" alt="Three messages on an iPhone: a token expires soon, a job may be frozen, a runner image was updated">
</picture>
</p>

| Switch | When | At first |
|---|---|---|
| Something needs you | A token expires in 14 days or is refused, or it never expires and is older than 90 days. A public repository lets pull requests from outside run without a yes. An image failed to build, is missing, or is older than 30 days. | On |
| A job is in trouble | A VM looks frozen: 95 % of its memory and a busy CPU for 2 minutes. Or a VM stopped right after its start, 3 times in a row. | On |
| A runner image was built | A build ended well. | On |
| The Mac is short of RAM | macOS reports memory pressure for 5 minutes. | Off |
| The runner starts or stops | The engine starts or stops. | Off |

## Settings

There is no config file to write. Every setting is in the window and counts at
once.

<table>
  <tr>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/limits-dark.webp">
        <img src="docs/images/limits.webp" alt="The Limits page: jobs at the same time, RAM and CPU cores for each job, how much RAM stays for macOS, and what the last 50 jobs used">
      </picture>
    </td>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/look-dark.webp">
        <img src="docs/images/look.webp" alt="The Menu Bar &amp; Panel page with a preview of the menu bar item and its options">
      </picture>
    </td>
  </tr>
  <tr>
    <td align="center"><b>How much the jobs may use</b></td>
    <td align="center"><b>How the menu bar item looks</b></td>
  </tr>
</table>

| Setting | Page | At first |
|---|---|---|
| Jobs at the same time | Limits | 2 |
| RAM and CPU cores for each job | Limits | 3 GB, 4 cores |
| Look for new jobs | Limits | every 15 seconds |
| Which jobs this Mac takes | Limits, with Advanced on | all |
| Pause hours, and which jobs a pause holds | Pause | off, all jobs |
| Label | Repositories | `mac-mini` |
| Time to finish when the runner stops | Repositories | 60 minutes |
| Open at login, start and stop the runner | General | on |
| Colors | General | Standard |

### The right limits

Leave at least 4 GB of RAM for macOS. The Limits page shows how much is left
when all jobs run, and how much RAM and CPU each of the last 50 jobs used.

- **A hint after 50 jobs.** When less is enough, or jobs failed because their RAM
  was full, the panel and the Limits page say so. On that page, one click takes
  the better value. The app changes nothing by itself, and sends no message about it.
- **Exact numbers.** Turn on **Advanced** and type them: the RAM in MB, from 512 on,
  and up to 64 jobs at the same time. Apple's `container` knows only whole cores.
- **Many small jobs.** With 512 MB each, 24 jobs fit on a Mac with 16 GB. Many
  jobs freeze with less than 1 GB, so try a small one first. The panel then has a
  small dot for each slot, lists the first jobs, and counts the rest.

### Which jobs this Mac takes

Turn on **Advanced** on the Limits page, and choose: all jobs, only those that match
a [regular expression](https://unicode-org.github.io/icu/userguide/strings/regexp.html),
or all but those that match.

- **What it searches.** The repository, the workflow, the job and the branch, each on
  its own. Big and small letters are the same.

  | Pattern | Finds |
  |---|---|
  | `e2e` | every name with `e2e` in it |
  | `nightly\|e2e` | names with one or the other |
  | `^release/` | branches that start with `release/` |
  | `^octo-org/api$` | one repository |

- **See it before it counts.** Below the pattern, the page shows how many of the last
  50 jobs it matches, and which.
- **What happens to the others.** They stay in line on GitHub for another runner, for
  up to [24 hours](https://docs.github.com/en/actions/reference/limits).
- **Give these others their own label.** A VM takes any job with its label. So as long as
  a job that this Mac does not take waits in line, your jobs with the same label wait too.
  The panel tells you when this happens.

A pattern sorts jobs. It does not protect you from anybody, because whoever can push
to a repository also picks the names of its branches, workflows and jobs.

### Data, updates and stopping

Settings, history and the log are in `~/Library/Application Support/gh-runner`. The
tokens are in your login keychain.

**Pause** new jobs with the button in the panel, on the Pause page, or with a
right click on the menu bar item. Jobs that run finish. Jobs that wait stay in line
on GitHub, which gives up on them after
[24 hours](https://docs.github.com/en/actions/reference/limits). A VM takes any job
that has its label. So with a pattern, a job also waits while a match with the same
label is in line.

**Stop a job** with the button on its page, or point at it in the panel. The VM
ends at once, and the engine asks GitHub to cancel the run. The job gets no new
VM for one hour.

**Quit** closes the app and not the runner. To stop the runner, press **Stop…** on
the General page. It takes no new job, waits for the running ones, and stays off,
also after a restart, until you start it there again.

**Start over** with **Erase…** on the General page. It deletes the tokens, moves the
old settings and history to the Trash, and opens the setup again. The images stay.

**Update:** the app asks GitHub once a day for a new version, and says so in the panel and
on the About page. It downloads and installs nothing before you press **Update** there. Then
it checks the signature of the download, puts the new app into place and opens it. The new
engine takes over when no job runs. Then press **Allow…** in the app, because the keychain
does not know the new engine yet. Jobs wait until you do. If you built the app yourself, run
`git pull` and `./scripts/install.sh`.

With a second Mac, press Update on each. The About page of one shows when the other has an
older version, but cannot update it.

Version 0.1.0 has no Update button. Quit it with a right click on the menu bar item, drag the
[new version](https://github.com/h2xd/runnerlet/releases/latest) into Applications and choose
Replace. macOS can ask you to allow it again.

To hear of new versions from GitHub instead, turn off **Look for new versions** on the About
page. Then press **Watch** at the top of
the repository, then **Custom**, tick **Releases** and press **Apply**.

**Uninstall** in three steps:

1. Do you want the tokens and the history gone too? Then press **Erase…** on the General
   page first.
2. Press **Stop…** on the same page, and wait until the jobs are done.
3. Quit the app with a right click on the menu bar item, and move it to the Trash.

If you skip the second step, the engine sees after about five minutes that its app is gone.
It takes no more jobs, waits for the running ones, and ends for good.

What stays is small:

- the folders `gh-runner` and `Runnerlet` in `~/Library/Application Support`
- the settings of the app, in `~/Library/Preferences/local.gh-runner.plist`
- without Erase also the tokens, which Keychain Access shows under the name Runnerlet
- a line in `~/.ssh/authorized_keys` for each Mac that you invited

The images belong to Apple's tool, and so does the file `~/.config/container/config.toml`. If
you had none, the app made it, to turn Rosetta off for builds. To remove the tool with all its
images, run `container system stop` and then `/usr/local/bin/uninstall-container.sh -d`. This
also deletes all other containers and images that you made with it.

## Safety

- A job runs in its own VM and sees no folder of your Mac. A job that broke out of
  the VM, through a flaw in it, could reach all that your user can reach.
- The tokens are in your login keychain. macOS gives them only to the engine that
  saved them. A token is never in the database, in the log, or in the app.
- The engine opens no network port. The app talks to it through a socket that
  only your user can open.
- A Mac that you invite gets in through Remote Login of macOS, with a key that can
  only watch and stop jobs. Whoever opens the invitation first gets in, so send it
  only to your own Mac. With an SSH key of your own instead, the other Mac has a
  normal login.
- In a private repository, keep "Run workflows from fork pull requests" off. In a public
  one, let GitHub [ask you first](#public-repositories).
- A pattern for jobs is only used to search, never as a command. The app refuses one
  that is too slow. When a search takes too long, the job does not start.
- The app installs only an update that was signed with the key of this project. Whoever takes
  over the page on GitHub still cannot send you one.
- Keep secrets out of the images. Use GitHub Actions secrets.
- A message to your iPhone is encrypted on the Mac, and only that iPhone can open
  it. What the iPhone hands to the Mac lets it send messages there, nothing else.

## What it uses

Measured on a Mac mini M4 with five repositories and two simulated jobs:

| Part | RAM | CPU |
|---|---|---|
| Engine | 6 to 7 MB | about 0.2 % of a core |
| App in the menu bar | about 13 MB, 25 to 30 MB after the panel was open | under 0.1 % of a core |
| Window, only while it is open | 40 to 60 MB, up to 75 MB after a look at every page | under 1 % of a core while jobs run |

The VMs come on top, with the RAM you allow on the Limits page. Images need
disk space. Deleting one in the app removes what was built, but its base image
stays, because something else may use it. Remove it with
`container image delete node:24-bookworm`.

## Questions

### How do I run a self-hosted GitHub Actions runner on a Mac?

Download Runnerlet and open it. The app installs Apple's `container` tool and leads you
through the token, the repository, the image and a first job. [Get started](#get-started)
has every step.

### What does it cost?

Nothing. Runnerlet is free, under the MIT license.

### Why does macOS block it?

Apple only checks the apps of developers with a paid account, and this one has none yet.
You can read all of the code, and build the app yourself.

### Can a Mac run Linux jobs from GitHub Actions?

Yes. Runnerlet starts a small Linux VM for each job. It is Linux on ARM, so jobs
for macOS, iOS, Windows or x86 do not run in it.

### Does it need Docker?

No. Apple's `container` tool starts the VMs. That also means that a job itself
cannot use `services:`, `container:` or `docker build`.

### Is it an app for Apple's container tool?

Only for GitHub Actions jobs. It builds the images for them, starts the VMs, and
shows their RAM and CPU. It does not manage containers that you start yourself.

### Can it run GitHub Actions locally, without a push?

No. It takes the jobs that wait on GitHub. To try a workflow before you push, look
at [act](https://github.com/nektos/act).

### Can I use a self-hosted runner with a public repository?

Yes, when GitHub asks you before it runs a pull request from outside. Runnerlet turns
that on with one click, and leaves jobs from forks alone until then.
[Public repositories](#public-repositories) has the steps and what is left.

### Can I pause a self-hosted runner without removing it?

Yes. Press the pause button in the panel and choose for how long. GitHub keeps the
jobs in line, and they start when the pause ends. [Pause](#pause) has the details.

### Does a job on my own Mac use up GitHub minutes?

It uses no GitHub-hosted minutes. GitHub has talked about a fee for self-hosted
runners. The note below [Pros and cons](#pros-and-cons) has the details.

## Ideas and bugs

What should Runnerlet do next? You do not need to write code to have a say.

| You have | Where to go |
|---|---|
| A wish or a bug | [Create an issue](https://github.com/h2xd/runnerlet/issues/new/choose). A short form asks for what I need to know. For a bug, take **Report a Problem** on the About page of the app. It fills in your version and your Mac. |
| A bigger idea | [Join the discussion](https://github.com/h2xd/runnerlet/discussions/categories/ideas), or start a new one. |
| A question | Look at [Troubleshooting](docs/troubleshooting.md), then [ask](https://github.com/h2xd/runnerlet/discussions/categories/q-a). |
| A security problem | [Report it in private](https://github.com/h2xd/runnerlet/security/advisories/new), not in an issue. |

**One bigger idea is jobs for macOS,** so that a Mac at home can also build apps for the
iPhone. Apple's `container` tool starts only Linux, so this needs another way. Tell me what
you would build with it.

Everybody can read issues and discussions, so never paste a token there. And please be
kind: there is a short [code of conduct](CODE_OF_CONDUCT.md).

## Help and development

- [Troubleshooting](docs/troubleshooting.md): what the messages mean and what to
  do.
- [Development](docs/development.md): the parts of the code, tests, the demo,
  and how the pictures here are made.
- [Requirements](docs/prd.md): what it should do, and why it is built this way.

## License

[MIT](LICENSE). Use it, change it and share it, as long as the license stays
with it. It comes without any warranty.

There is no code of others in the app. Apple's `container`, GitHub's runner and
the base images are not part of it. Your Mac downloads them, under their own
licenses. The menu bar item uses the font
[Anybody](app/Sources/RunnerUI/MenuBar/MenuBarLetters-OFL.txt), and the pictures here use
[Unbounded](www/src/fonts/Unbounded-OFL.txt) and [Onest](www/src/fonts/Onest-OFL.txt).
All three are under the SIL Open Font License.

## Thank you

To the people behind [`container`](https://github.com/apple/container), who made
a VM so light that each job can have one. To the
[GitHub Actions runner](https://github.com/actions/runner) and
[SQLite](https://sqlite.org), which do much of the work here. To Squished and Raycast, for showing how nice a small Mac app can be.

And to you, for reading this far. May your builds be green and your coffee
hot. ☕
