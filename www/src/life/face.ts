import { move } from './director'

/** Two eyes blink, some of the time twice. */
export function blink(eyes: Element | null, times = Math.random() < 0.3 ? 2 : 1) {
  if (!eyes) return Promise.resolve()
  return move(eyes, [{ transform: 'scaleY(1)' }, { transform: 'scaleY(.08)', offset: 0.45 }, { transform: 'scaleY(.08)', offset: 0.55 }, { transform: 'scaleY(1)' }], 190, { iterations: times })
}

/** Two eyes look somewhere for a while. */
export function look(eyes: Element | null, x: number, y: number, duration = 2200) {
  if (!eyes) return Promise.resolve()
  const there = { transform: `translate(${x}px, ${y}px)` }
  return move(eyes, [{ transform: 'none' }, { ...there, offset: 0.12 }, { ...there, offset: 0.88 }, { transform: 'none' }], duration)
}
