/** Something small that a picture does. It ends as it began, so a picture can stop at any time. */
export type Gesture = (picture: HTMLElement) => Promise<unknown>

type Life = { picture: HTMLElement; gestures: Gesture[]; next: number; isBusy: boolean; isSeen: boolean; last: number }

const lives: Life[] = []
const wantsCalm = matchMedia('(prefers-reduced-motion: reduce)')
const running = new Set<Animation>()
let isHeld = false

export const isCalm = () => wantsCalm.matches || isHeld

/** Moves an element for a gesture, and comes back when that is over. */
export async function move(element: Element, frames: Keyframe[], duration: number, options: KeyframeAnimationOptions = {}) {
  const animation = element.animate(frames, { duration, easing: 'ease-in-out', ...options })
  running.add(animation)
  if (isHeld) animation.pause()
  await animation.finished.catch(() => {})
  running.delete(animation)
}

/** Moves an element for good. */
export async function moveTo(element: SVGElement | HTMLElement, transform: string, duration: number, easing = 'ease-in-out') {
  const from = element.style.transform || 'none'
  await move(element, [{ transform: from }, { transform }], duration, { easing, fill: 'forwards' })
  element.style.transform = transform
  for (const animation of element.getAnimations()) animation.cancel()
}

export const wait = (duration: number) => move(document.documentElement, [{}, {}], duration)

async function perform(life: Life, gesture: Gesture) {
  life.isBusy = true
  await gesture(life.picture)
  life.isBusy = false
  life.last = performance.now()
}

async function play(life: Life) {
  const gesture = life.gestures[life.next % life.gestures.length]
  if (life.isBusy || !gesture || isCalm()) return
  life.next += 1
  await perform(life, gesture)
}

/** Asks another picture for a gesture, as soon as it has time. Not when nobody sees it. */
export async function ask(name: string, gesture: Gesture) {
  const life = lives.find(({ picture }) => picture.dataset['life'] === name)
  if (!life?.isSeen) return
  while (life.isBusy) await wait(150)
  await perform(life, gesture)
}

const watcher = new IntersectionObserver(
  entries => {
    for (const entry of entries) {
      const life = lives.find(({ picture }) => picture === entry.target)
      if (life) life.isSeen = entry.isIntersecting
    }
  },
  { threshold: 0.5 },
)

/** Gives life to all pictures with this name. They notice the pointer, and move by themselves now and then. */
export function bringToLife(name: string, ...gestures: Gesture[]) {
  for (const picture of document.querySelectorAll<HTMLElement>(`[data-life="${name}"]`)) {
    const life: Life = { picture, gestures, next: 0, isBusy: false, isSeen: false, last: 0 }
    lives.push(life)
    watcher.observe(picture)
    picture.addEventListener('pointerenter', () => void play(life))
  }
}

export function hold(shouldHold: boolean) {
  isHeld = shouldHold
  for (const animation of running) isHeld ? animation.pause() : animation.play()
}

/** One picture after the other: whoever has been still for the longest is next. */
function direct() {
  const seen = lives.filter(({ isSeen }) => isSeen)
  if (!document.hidden && !isCalm() && !seen.some(({ isBusy }) => isBusy)) {
    const [life] = seen.sort((one, other) => one.last - other.last)
    if (life) void play(life)
  }
  setTimeout(direct, 1400 + Math.random() * 1400)
}
setTimeout(direct, 1200)
