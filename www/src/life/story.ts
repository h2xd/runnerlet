import { ask, type Gesture } from './director'

/** One job visits all pictures, in the order in which people read them. */
const way = ['home', 'fresh', 'images', 'quiet', 'watch', 'limits']
const visits = new Map<string, Gesture>()

/** What happens in a picture while the job is there. */
export function onVisit(name: string, visit: Gesture) {
  visits.set(name, visit)
}

/** The job left this picture and comes into the next one, when somebody can see that. */
export async function goOn(from: string) {
  const next = way[way.indexOf(from) + 1]
  const visit = next && visits.get(next)
  if (visit) await ask(next, visit)
}
