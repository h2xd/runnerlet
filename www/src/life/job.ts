import { move, moveTo } from './director'

/** A job that can go somewhere. All ways are in the units of its picture, from the place where it is drawn. */
export type Job = { size: number; walk: SVGGElement; hop: SVGGElement; eyes: SVGGElement; done: SVGPathElement }

export function job(picture: ParentNode, name = 'traveler'): Job {
  const body = picture.querySelector<SVGGElement>(`.${name}`)!
  const find = <Part extends SVGElement>(part: string) => body.querySelector<Part>(part)!
  return { size: Number(body.dataset['size']), walk: find('.walk'), hop: find('.hop'), eyes: find('.eyes'), done: find('.done') }
}

const own = ({ size }: Job, length: number) => (length * 54) / size

/** Small steps to the side. */
export async function walk(job: Job, x: number, duration: number, step = { duration: 270, height: 7 }) {
  const steps = Math.max(1, Math.round(duration / step.duration))
  await Promise.all([
    moveTo(job.walk, `translateX(${own(job, x)}px)`, duration, 'linear'),
    move(job.hop, [{ transform: 'none', easing: 'ease-out' }, { transform: `translateY(${-step.height}px)`, offset: 0.5, easing: 'ease-in' }, { transform: 'none' }], duration / steps, { iterations: steps, composite: 'add' }),
  ])
}

/** One high jump that ends at another height. */
export async function jump(job: Job, x: number, top: number, end: number, duration: number) {
  await Promise.all([
    moveTo(job.walk, `translateX(${own(job, x)}px)`, duration, 'linear'),
    moveTo(job.hop, `translateY(${own(job, top)}px)`, duration * 0.5, 'cubic-bezier(.2, .7, .5, 1)').then(() => moveTo(job.hop, `translateY(${own(job, end)}px)`, duration * 0.5, 'cubic-bezier(.5, 0, .8, .4)')),
  ])
}

/** Out of joy, on the spot. */
export const bounce = ({ hop }: Job, times = 2) =>
  move(hop, [{ transform: 'none', easing: 'ease-out' }, { transform: 'translateY(-13px)', offset: 0.5, easing: 'ease-in' }, { transform: 'none' }], 380, { iterations: times })

/** It must not fall. */
export const wobble = ({ hop }: Job) =>
  move(hop, [{ transform: 'none' }, { transform: 'rotate(-9deg)' }, { transform: 'rotate(8deg)' }, { transform: 'rotate(-4deg)' }, { transform: 'none' }], 1500)

export async function setDone({ eyes, done }: Job, isDone: boolean) {
  await move(isDone ? eyes : done, [{ opacity: 1 }, { opacity: 0 }], 160)
  eyes.style.opacity = isDone ? '0' : '1'
  done.style.opacity = isDone ? '1' : '0'
}

/** Nobody sees it now, so it can go back to its place. */
export const reset = (...jobs: Job[]) => { for (const { walk } of jobs) walk.style.transform = '' }
