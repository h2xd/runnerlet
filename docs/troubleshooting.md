# Troubleshooting

The panel and the Overview list what is up to you below **Needs you**, with a
button that fixes it or leads to the right page. Back to the [README](../README.md).

## macOS blocks the app

Apple only checks the apps of developers with a paid account, so macOS stops this one
once. Press **Done**. Then open System Settings, **Privacy & Security**, scroll down to
Security and press **Open Anyway**. The button is there for about an hour after you tried
to open the app. Do you not see it? Open Runnerlet once more, and look again.

## Jobs do not start

| What you see | What to do |
|---|---|
| "macOS may block the runner" | Another user put the app there, so it cannot take the mark of a download from itself. Put it into the Applications folder of your home folder, and open it there. |
| The runner is off | Press Start. When it stops again, press Open Log. |
| "Start Apple's container service" | Press Start It, or run `container system start`. After a restart of the Mac, the engine does this on its own. |
| "Use another version of Apple's container tool" | The tool changed, and this Runnerlet cannot read its answers. Look for a new Runnerlet, or install version 1.7.1 of the tool. |
| Apple's container tool is missing | Press Install, and enter the password of your Mac. |
| The Mac has no internet | Check Wi-Fi or the cable. The runner goes on as soon as it is back. |
| GitHub does not answer | Nothing. The runner tries again on its own. GitHub Status shows whether GitHub has a problem. |
| GitHub asks this Mac to wait | Nothing now, the note says until when. When it comes often, let the runner look for new jobs less often, on the Limits page. |
| GitHub refuses the token or a repository | The setup says it at once. Later, press the button to open the Repositories page. Replace the token, or check the owner, the name and the token of the repository. |
| An image is not built yet | Press Build. The job waits and starts on its own. |
| A job asks for an image that does not exist | Check the name behind the label in `runs-on`, or press Add Image. |
| A job does not start | Press Open Log. The log has the message of the `container` tool. |
| "Find out why a VM stops" | The VM of a job ended right after its start, 3 times. Press Rebuild Image, or give jobs more RAM. The runner tries again after 10 minutes. |
| "Cancel a job from a fork" | It waits in line with the same label as your own jobs, and GitHub could mix them up. Cancel it on GitHub. |
| Jobs stay queued on GitHub | Check that the repository is switched on, that its label is in `runs-on`, that the token passes Check, and that the image is built. |

## Tokens

| What you see | What to do |
|---|---|
| "Allow the runner to read its tokens" | Press Allow…, enter the password of your Mac and choose Allow, once for each token. It comes after an update, because the keychain gives a token only to the program that saved it. It can also mean that the keychain is locked. |
| "Enter a token again" | The secret is not in the keychain any more. Press Enter It… and paste a token. |
| "Nobody checked the token yet" | GitHub did not answer while you saved it. The token is saved, and the runner checks it again on its own. |
| "Renew a token" or "Rotate a token" | Press Renew…. Take the same token on GitHub and press Regenerate, then paste the new secret. |
| "Decide about pull requests from outside" | Press Require Approval. GitHub then asks you before a pull request from outside runs. Dismiss puts the note away, and jobs from forks stay on GitHub. See [Public repositories](../README.md#public-repositories). |

## Images

| What you see | What to do |
|---|---|
| "This base image has no apt-get" | Take a base image made from Debian or Ubuntu. Alpine does not work. |
| A build failed | Press Show Log. The last lines name the reason, most often a package with a wrong name. The runner tries once a day on its own, and the image from before stays in use. |
| A program is missing in a job | Add its package to the image. A job cannot install it, because it has no `sudo`. |
| A build takes too long | Press Stop next to it on the Runner Images page. What was built before stays in use. |
| A build hangs at the start | Turn off Rosetta for the builder, see [Get started](../README.md#get-started). |
| Builds fill the disk | Each new build of an image can leave old layers behind. `container image prune` deletes them, and all other images without a name. |

## Installing Apple's container tool

| What you see | What to do |
|---|---|
| "The download is damaged" | Press Try Again. |
| "The installer is not signed by Apple" | The app did not run it. Press Download by Hand to see Apple's releases. |
| "The installer did not finish" | Press Download by Hand, open the package yourself, and come back to the app. |

## Other

| What you see | What to do |
|---|---|
| "The token may not cancel the run on GitHub" | The job ended here. Give the token Actions "Read and write", so that the run ends there too. |
| "GitHub did not hear of it" | The job ended here. Cancel the run on GitHub, where it may still show as running. |
| "The runner does not answer, so nothing changed" | Press Try Again when the runner is back. The bar at the top of the window says when. |
| "The runner gave no answer" | It took too long. Look whether the change is there before you try again. |
| "The signature of the new version is wrong" | The app installed nothing. Try again later. If it stays, report it, and do not open the file by hand. |
| "The new version is installed, but it did not open" | Quit Runnerlet with a right click on the menu bar item and open it again. |
| "Start New Version" | The runner is from another version of the app. Press the button. Jobs that run finish first. |
| Green and red look the same | Pick other colors on the General page. |
| The page of a job warns that its VM is short of memory | Give each job more RAM on the Limits page. A VM at its limit can freeze. |
| macOS blocks "Open at login" | Allow Runnerlet in System Settings, under Login Items & Extensions. |

## Messages on your iPhone

| What you see | What to do |
|---|---|
| There is no Add Your iPhone… on the Alerts page | This Mac only watches. Add the iPhone on the Mac that runs the jobs. |
| The page shows no Turn On Messages | It runs in Safari. Add it to the Home Screen and open it there. iOS allows messages only then. |
| The page says that messages are not allowed | Turn them on in Settings, under Notifications and Runnerlet. |
| Send to Mac does not find the Mac | Turn on Wi-Fi and Bluetooth on both. Or tap Copy, and press Paste in Runnerlet on the Mac. |
| Paste finds nothing | Both devices need the same Apple Account. Or send yourself the copied text, and copy it again on the Mac. |
| Send Test works, but nothing shows up | Look for a Focus on the iPhone, and at Settings, under Notifications and Runnerlet. |
| The iPhone is gone from the list | Messages were turned off there, or the page was removed. Add it again. Activity says when it happened. |
| Apple’s push service cannot be reached | The Mac has to reach `web.push.apple.com` on port 443. |

## A second Mac

"Fix in Terminal" does the ones with a command.

| What you see | What to do |
|---|---|
| This invitation was used already, or it is too old | An invitation works once, for one hour. Make a new one on the Mac that runs the jobs. |
| The invitation does not open | Open Runnerlet, choose Watch Another Mac… and then Open Invitation…. The file is in Downloads. |
| AirDrop does not find the other Mac | Turn on Wi-Fi and Bluetooth on both. Or press Save File… and bring the file over another way. |
| The runner is off | Start it in Runnerlet on the Mac that runs the jobs. |
| Runnerlet is not installed there | Open the app there once and choose to run jobs. |
| This Mac does not know the other one yet | Run `ssh <mac>` in Terminal and confirm the key. |
| The other Mac shows a new key | It was set up again, or another computer answers in its place. When you know that it was set up again, press Fix in Terminal. It forgets the old key and connects once. |
| This Mac has no network | Connect it to the network of the other Mac. |
| The login was refused | After an invitation: the other Mac removed this one, so ask for a new invitation. With your own key: run `ssh-copy-id <mac>`. A key with a passphrase must be in the ssh agent. |
| Remote Login is off | Turn it on in System Settings of the other Mac, under General and Sharing. |
| No Mac with this name | Press Change Address on the Macs page. |
| The Mac does not answer | Check that it is awake and on the same network. In System Settings, under Privacy & Security and Local Network, Runnerlet has to be on. |
| The versions do not match | Install the same version on both Macs. |

## Nothing here helps

Open the About page of the app and choose **Report a Problem**. The form already knows your
version and your Mac. Or look at [Ideas and bugs](../README.md#ideas-and-bugs) for the other ways.
