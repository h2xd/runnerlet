# The engine

Back to [Development](development.md).

`gh-runner` is the program that runs the jobs. It lies inside the app, in
`Contents/Helpers`, and macOS keeps it running as a LaunchAgent. This page has
what the code cannot say on its own: the rules that must hold, and the facts
that come from outside.

## Commands

| Command | What it does |
|---|---|
| `serve` | Runs jobs until SIGTERM. Then it takes no new job and waits for the running ones. A second SIGTERM ends it at once, and the VMs go on. |
| `bridge` | Copies stdin and stdout to and from `watch.sock`. Another Mac starts it through SSH. |
| `welcome --guest <id> --keys <file>` | Trades the key of an invitation for the one on stdin. The one-time key of an invitation can start this and nothing else. |
| `adopt --from <folder>` | Copies the data of an older install into an empty data folder, and its tokens into the keychain. The old one stays as it is. |
| `forget-tokens` | Deletes the tokens of the data folder: from the keychain, and the files of an older version. It changes nothing else, and refuses while an engine runs. |
| `version` | Prints the version of the app around it |

`--data-dir`, or `GHR_DATA`, names another data folder.

## The parts

`Engine.swift` puts them together. All of them live in `app/Sources/RunnerEngine`.

| Folder | What is in it |
|---|---|
| `Jobs` | `Scheduler`: asks GitHub every 15 seconds, starts a VM for each job, notes how it ended, and stops VMs |
| `Tokens` | `KeychainVault`: the secrets in the keychain. `Secrets`: which token has which secret. `TokenChecks`: asks GitHub every hour what each token may do, and which repositories are public |
| `Images` | `ImageBuilder`: the Dockerfile, the builds and their logs, and the weekly build when no job runs |
| `Readings` | `Sampler`: RAM and CPU of the VMs and the Mac. Every 10 seconds while a VM runs, 3 seconds after a new one, else every 30 seconds. |
| `Alerts` | `AlertCenter`: what is wrong, and when to say it. `PhoneBook`: the iPhones that hear of it. `WebPush`: encrypts a message and gives it to Apple |
| `Guests` | `Guests`: invites other Macs and removes them. `GuestBook`: the lines of the app in `~/.ssh/authorized_keys` |
| `Serving` | `Server` and `Session`: the two sockets. `Changes` looks every 2 seconds for what changed, but only while an app is connected. |
| `Store` | `Store`: the only place with SQL |
| `Containers`, `GitHub` | The `container` tool and the REST API |
| `Basics` | Small helpers for texts, dates and the log |
| `Ports` | The protocols for everything outside: the keychain, the tool, GitHub, Apple’s push service, the counters of macOS, the clock |

A part gets what it needs through its initializer. Nothing is global but the
log. Tests and the demo use the same parts with the fakes in
`app/Sources/EngineFakes`. No test calls the real GitHub or the real tool, or
touches the keychain of the user. Only `Program.swift` writes
`KeychainVault(.login)`.

## Rules

- **A token lives in the keychain only.** It is never in the database, in a
  file, in the log, or in an answer. The app sees its name, its dates and the
  result of its check.
- **macOS asks the user only after a click.** Every other read of the keychain
  is quiet, and fails instead of asking.
- **A VM gets no folder of the Mac.** Never add `-v` or `--volume` to
  `container run`.
- **The runner config of a job goes through the environment,** never on a
  command line, where `ps` shows it.
- **Messages go only to `*.push.apple.com`.** The address comes from the iPhone,
  so `PhonePass.checked()` looks at it before the engine connects.
- **The keys of an iPhone are in the database,** not in the keychain. They can only
  send messages to that iPhone. And after an update macOS can keep the keychain
  shut until you allow it, which is just when a message has to get through.
- **No network port.** Two Unix sockets with mode 600, and that is all.
- **An applied migration never changes.** Add a new one.

## The data folder

`~/Library/Application Support/gh-runner`, readable for the owner only.

| File | Use |
|---|---|
| `gh-runner.db` | SQLite in WAL mode: settings, repositories, images, jobs, readings, events |
| `engine.sock` | Answers everything, for the app on this Mac |
| `watch.sock` | Answers only what another Mac may ask |
| `bin/gh-runner` | A link into the app, so that SSH finds the engine |
| `gh-runner.log` | What the engine writes to stderr |
| `lock` | Keeps a second engine away |

One thing lies outside: `~/.ssh/authorized_keys`. An open invitation and each
invited Mac have one line there, with `runnerlet-invitation` or
`runnerlet-guest` at the end. `restrict` and `command=` in the line allow one
command and nothing else. The engine never changes the other lines of the file.

Times in the database are Unix seconds, and `NULL` means "not yet" or
"unknown". Readings stay for 30 days, jobs and events for a year.

The steps in `Migrations.swift` have the numbers 1 and 300 to 312, because the
first version gave each part its own range. Go on with 312. `schema_migrations`
in the database knows which ones ran.

## The tokens in the keychain

Each token is one password in the login keychain, with the service `Runnerlet`
and a random account. The column `vault_key` of `tokens` has the account.

macOS gives a password only to the program that made it. The app has no
certificate from Apple, so for macOS every build with other code is another
program. This keeps other programs away from the tokens, and has a price:

| What happens | What macOS does |
|---|---|
| The same build reads, also from another folder | Gives the token |
| Another build reads, for example after an update | Refuses with -25293. When it may ask, it shows a dialog for the password of the user. |
| The keychain is locked | The same number, -25293 |
| Another build deletes | Refuses with -25244. `/usr/bin/security delete-generic-password` may do it, and asks nothing. |

This leads to a few rules of the code:

- A new secret is always a new item, and the old one goes away after it. So the
  item belongs to the build that saved it.
- After `unlockTokens`, each secret is saved again for the same reason. The user
  has to say yes only once per update.
- The engine keeps the secrets in memory. It tries a token that macOS keeps back
  again every minute, because a locked keychain can open on its own.
- macOS has one switch for its dialogs per process. While a dialog is open, no
  other part reads the keychain, and nobody can add, replace or delete a token.
- The newer keychain of macOS, for data protection, needs a certificate. That is
  why the code uses two calls that Apple calls deprecated. Both are at the end
  of `KeychainVault.swift`.

`KeychainVaultTests` works on a keychain in a temporary file. A test must never
call `askForSecret` for an item that macOS keeps back, because a dialog comes up.

## What a token has to be able to do

A check asks for each repository that is on: `GET /repos/X` for its expiry date
and for `private`, the list of runners for "Administration", and the list of runs
for "Actions". For a public one it also asks who needs an approval, see
[Public repositories](#public-repositories). A token that lacks one of the two counts as refused, and the
problem names the permission. It is checked again after 15 minutes, so jobs go
on when the user has fixed it on GitHub.

## What the app and the engine say to each other

Each line is one JSON object. `app/Sources/RunnerWire` has the types of both
sides, so the compiler checks them together.

```text
engine  {"hello":{"protocol":1}}
engine  {"update":{"changed":["jobs","state",…],"snapshot":{…}}}
app     {"id":1,"request":{"cancel":{"job":267}}}
engine  {"answer":{"id":1,"_1":{"message":"…"}}}
app     {"id":2,"request":{"addRepo":{…}}}
engine  {"refusal":{"id":2,"sentence":"…"}}
```

- The first update has every topic. Later ones name only what changed, and a
  page then loads its own data again.
- Answers come when they are ready, so they can overtake each other. The `id`
  says which request they belong to.
- The sentence of a refusal is for the user, and the app shows it as it is.
- A line of the app has at most 256 KB. One that is longer or not JSON ends the
  connection.
- `EngineRequest.isForWatchers` decides what another Mac may ask: watch, and
  cancel a job. `watch.sock` refuses the rest.
- `bridge` ends with status 3 when no engine runs. The app can then tell this
  from a failure of SSH.
- **Raise `engineProtocol` with every change of a type in `RunnerWire`.** Two
  Macs with different numbers then say which one needs an update.

A new kind of problem needs a `Problem.Kind`, and a button for it in
`Solution` of the app. `about` is the id of the token, the repository or the
image, and is nil when there is no single one.

## Images and labels

- Each repository has an image. A new install starts with one, `ubuntu`.
- What was built has the tag `gh-runner-image:<id>`. Only the first image of an
  older install keeps its tag, `gha-runner:latest`.
- The label `mac-mini` asks for the image of the repository, and
  `mac-mini-node` for the image `node`. The runner in the VM answers to exactly
  the labels of its job. It is one label and not two, because GitHub gives a
  job to any runner that has at least its labels.
- The store checks each recipe before it saves it, so nothing but a package
  name reaches the Dockerfile.
- The engine builds an image again only when it was built before.

## Which jobs start

`JobSorting` puts the jobs that wait in a repository into three heaps: open,
declined and held. It asks the rule of this Mac first (`run.job_pattern` and
`run.leaves_matches` in the settings), then the pause. Only open jobs get a VM.

- GitHub gives a job to any runner that has its labels, so nobody can start a VM
  for one job only. A job that may start also waits while one with the same labels
  that is declined or held could take its VM. `Kept.behind` counts these. After two
  looks, the app shows a to-do for the ones behind a declined job.
- One gap stays: a job that comes while a VM starts can get this VM, also when this
  Mac does not take it.
- Before each start, the `Scheduler` reads the settings again. A pattern that was
  saved during a look at GitHub counts at once.
- Each try to start a VM registers a runner on GitHub. So after a VM did not start, jobs
  with the same labels wait: the second try comes soon, and the next ones after 1, 2, 4
  and 5 minutes. A change of the limits, the repository or the image starts at once.
- When GitHub gave a job the VM of another one, the two rows in `jobs` exchange their
  VMs. The engine sees this when a VM ends or somebody stops a job.
- It looks at the 20 newest runs that wait in each repository. Jobs that are declined
  or held stay in line, so each look asks for them again. The engine sends the `ETag`
  of its last answer, and GitHub does not count an answer that is still the same.

`JobPattern` searches with the pattern. Both sides are free text: the user types the
pattern, and whoever can push picks the names.

- **A bad pattern is refused when it is saved:** more than 200 characters, a line
  break or an invisible character, not a regular expression, one that finds an empty
  text, or one that is slow on texts made to be slow.
- **A search has a time limit,** 20 ms for one name and 200 ms for all jobs of a
  look. It counts processor time, so a busy Mac changes no answer.
- **No answer is never a no.** A search that ran out of time or stack, or a name with
  more than 1000 characters, is undecided. Such a job does not start, and a to-do asks
  for a simpler pattern.
- **A name is one line that shows all of itself.** `String.line(upTo:)` takes line
  breaks and invisible characters out of every name from GitHub and every line of the
  log, so no name can fake a line or turn the text around it.
- A pattern goes into the database as a bound value, and into no command.

## Public repositories

Anybody can open a pull request there, and a workflow runs its code. Two locks keep it
off the Mac. The first is GitHub's, the second is the engine's.

1. **GitHub asks a maintainer.** With "Require approval for all external
   contributors", a run from outside waits with the status `action_required` and has
   no job yet, so there is nothing for the engine to see. The app reads and sets this
   with `actions/permissions/fork-pr-contributor-approval`, which needs
   "Administration".
2. **The engine looks at the origin of each job.** `QueuedJob.origin` is `inside`,
   `fork` or `forkUnasked`.
   - `fork` starts only while the first lock is on. The `Scheduler` asks GitHub right
     before it, and no answer counts as a no.
   - GitHub does not ask about a run that is in line already when the lock goes on. So
     `repos.approval_since` keeps when the engine first saw it on, and a run has to start
     after that. An older one stays on GitHub, and the app says so. To run it again counts
     as a new start, and only people who can push to the repository can do that.
   - `forkUnasked` never starts. That is `pull_request_target` from a fork, which GitHub
     runs without asking anybody.

- **Dismiss does not open a lock.** It puts the to-do away (`repos.accepts_public`) and
  nothing else.
- **A job from a fork that stays in line holds back others with the same label,** like a
  declined one. A VM could take it.
- **What is left:** GitHub decides which job a runner gets. A job from a fork that comes
  while a VM starts could get that VM, when the first lock is off. And a job can use the
  network of the Mac.

## Nothing waits forever

A view may say that it loads, but it has to come to an end.

| Who waits | For how long | Then |
|---|---|---|
| The app, for the first word of an engine | 20 seconds | It connects again |
| The app, for an answer | 60 seconds. Requests that may take longer, such as a build, have no limit. | "The runner gave no answer", with Try Again |
| The engine, for a list from the `container` tool | 15 seconds, and 5 for the list of images | The page opens with what the database knows |

- A refusal can name a `Remedy`: the log, the container service, the tokens or a page
  of GitHub. The app makes a button out of it, but only one that this Mac can do.
- No text of a tool or of GitHub reaches the user alone. A sentence comes first and says
  what to do.

## How a pause works

`PausePlan` is one row of the settings, `pause.plan`. It holds what the user chose
last (a pause with or without an end, or an early resume) and the rule: the pause
hours and the pattern. `hold(at:)` works out from both whether jobs wait now, so
nothing has to happen at the start or the end of a pause.

- A pause only keeps the `Scheduler` from starting VMs. The ones that run go on,
  and images are still built.
- With a pattern, a pause holds only the jobs that match, and the ones that could
  lose their VM to one of them.
- The hours are times of the runner Mac. With an end before the start, they go on
  into the next day.
- Resume during the pause hours lets jobs start until these hours are over.
- Only the runner Mac can pause. A second Mac sees it.

## What the `container` tool prints

`app/Tests/RunnerEngineTests/Containers/Answers` has real output of version 1.7.1.

| Command | What the engine reads |
|---|---|
| `list --format json` | `id`, `status.startedDate`. Only running VMs are in it. |
| `stats --format json --no-stream` | `id`, `memoryUsageBytes`, `memoryLimitBytes`, `cpuUsageUsec`: the CPU time since the start, of all cores together |
| `image list --format json` | `id`, `configuration.name` (the tag), `configuration.creationDate` |

A name that does not exist gives `Error: notFound: …` and status 1.

`container stop` and `container kill` hang when the guest is frozen. To cancel a
job, or when `container stop` fails after a drain, the engine gives `container kill`
8 seconds, and then ends the host process of the VM itself. `Killing.swift` does this.

RAM and CPU of the Mac come from the kernel in one call each, without a child
process.
