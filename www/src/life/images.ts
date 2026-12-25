import { move } from './director'

/** The first image goes to the end of the pile. */
export async function showNextImage(picture: HTMLElement) {
  const cards = [...picture.querySelectorAll<SVGGElement>('.image')]
  const first = cards.at(-1)
  if (!first) return
  await move(first, [{ transform: 'none', opacity: 1 }, { transform: 'translateY(-46px)', opacity: 0 }], 420, { easing: 'ease-in', fill: 'forwards' })
  const names = cards.map(card => card.querySelector('text')!)
  const [last, ...others] = names.map(({ textContent }) => textContent).reverse()
  const order = [...others.reverse()]
  names.forEach((name, n) => { name.textContent = (n === 0 ? last : order[n - 1]) ?? '' })
  for (const animation of first.getAnimations()) animation.cancel()
  await Promise.all(cards.slice(1).map(card => move(card, [{ transform: 'translateY(-15px) scale(.92)' }, { transform: 'none' }], 420, { easing: 'cubic-bezier(.16, 1, .3, 1)' })))
}
