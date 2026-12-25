/** The answers may contain HTML. */
export const questions = [
  {
    question: 'What does it cost?',
    answer: 'Nothing. Runnerlet is free, under the MIT license.',
  },
  {
    question: 'Can a Mac run Linux jobs from GitHub Actions?',
    answer: 'Yes. Runnerlet starts a small Linux VM for each job. It is Linux on ARM, so jobs for macOS, iOS, Windows or x86 do not run in it.',
  },
  {
    question: 'Does it need Docker?',
    answer: 'No. Apple’s <code>container</code> tool starts the VMs, and the app installs it for you. That also means that a job itself cannot use <code>services:</code>, <code>container:</code> or <code>docker build</code>.',
  },
  {
    question: 'Can I use it with a public repository?',
    answer: 'Yes, with one setting. Anybody can open a pull request there, so let GitHub ask you before it runs: “Require approval for all external contributors”. Runnerlet turns that on with one click, and leaves jobs from forks alone until then. GitHub still <a href="https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners">advises against</a> own runners for public repositories, so read a pull request before you approve it.',
  },
  {
    question: 'Why does macOS block it the first time?',
    answer: 'Apple only checks the apps of developers with a paid account, and this one has none yet. You can read all of the code, and build the app yourself.',
  },
  {
    question: 'What does it send, and to whom?',
    answer: 'It asks GitHub for your jobs, and builds images from the base image that you pick. Messages go to your iPhone through Apple, when you turn them on. There is no account, no server of its own and no tracking.',
  },
  {
    question: 'I cannot tell green and red apart. Can I change the colors?',
    answer: 'Yes. Pick blue and orange, teal and red, or gray. The menu bar, the panel and the window follow, and failed jobs get stripes too.',
  },
  {
    question: 'Can I pause it when I need the Mac?',
    answer: 'Yes. Pause new jobs for an hour, until a time you pick, or at the same hours every week. Jobs that run finish first, and the others stay in line on GitHub.',
  },
  {
    question: 'Does a job on my own Mac use up GitHub minutes?',
    answer: 'It uses no GitHub-hosted minutes. GitHub announced a fee of $0.002 a minute for self-hosted runners and then <a href="https://github.blog/changelog/2025-12-16-coming-soon-simpler-pricing-and-a-better-experience-for-github-actions/">postponed it</a>. Their pricing page has the current state.',
  },
  {
    question: 'Can it run GitHub Actions locally, without a push?',
    answer: 'No. It takes the jobs that wait on GitHub. To try a workflow before you push, look at <a href="https://github.com/nektos/act">act</a>.',
  },
  {
    question: 'How do I remove it?',
    answer: 'Press Stop on the General page, quit the app and move it to the Trash. If you forget to stop it, the engine leaves on its own. The <a href="https://github.com/h2xd/runnerlet#data-updates-and-stopping">README</a> says what stays on your Mac, and how to delete that too.',
  },
  {
    question: 'Is it an app for Apple’s container tool?',
    answer: 'Only for GitHub Actions jobs. It builds the images for them, starts the VMs, and shows their RAM and CPU. It does not manage containers that you start yourself.',
  },
]
