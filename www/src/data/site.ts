const repository = 'https://github.com/h2xd/runnerlet'

export const site = {
  name: 'Runnerlet',
  repository,
  license: `${repository}/blob/main/LICENSE`,
  conduct: `${repository}/blob/main/CODE_OF_CONDUCT.md`,
  newIssue: `${repository}/issues/new/choose`,
  /** The list, not an empty form, so that people find the topic that exists. Discussions have to be on in the settings of the repository. */
  ideas: `${repository}/discussions/categories/ideas`,
  /** The file of the newest release. A release needs a file with exactly this name. */
  download: `${repository}/releases/latest/download/Runnerlet.dmg`,
  releases: `${repository}/releases`,
  /** With a Developer ID from Apple this is true, and the page no longer explains how to allow the app. */
  isNotarized: false,
  description: 'Runnerlet runs your GitHub Actions jobs on your own Mac, each one in a fresh, small Linux VM. Open source, and a love letter to it.',
}

const base = import.meta.env.BASE_URL.replace(/\/$/, '')
export const home = `${base}/`
export const letter = `${base}/letter/`
