import Foundation

// What the clicks, the keys and the moves of the film sound like. The notes are those of the hook.

func effects() -> Bus {
    let clicks = Place(), notes = Place(), beat = FilmPlan.beat
    typealias Beat = FilmPlan.Beat

    /// One half of a click on a mouse: down, or up again.
    func click(_ time: Double, _ loud: Double, pan: Double, isUp: Bool = false) {
        let high = isUp ? 1.18 : 1.0, loud = loud * (isUp ? 1.6 : 3)
        clicks.puff(time, 0.32 * loud, length: 0.010, 1400, 4200, attack: 0.0004, pan: pan, room: 0.10)
        clicks.ring(time, 1720 * high, 0.060 * loud, fade: 0.030, attack: 0.0006, pan: pan, room: 0.10)
        clicks.ring(time, 2950 * high, 0.030 * loud, fade: 0.018, attack: 0.0004, pan: pan, room: 0.10)
        clicks.ring(time, 410 * high, 0.085 * loud, fade: 0.050, attack: 0.0012, pan: pan, room: 0.12)
    }
    func key(_ time: Double, high: Double, noise: Double, low: Double) {
        clicks.puff(time, noise, length: 0.013, 900 * high, 2800 * high, attack: 0.0008, pan: 0.25, room: 0.10)
        clicks.ring(time, 640 * high, 0.22, fade: 0.04, attack: 0.001, pan: 0.25, room: 0.1)
        clicks.ring(time, 230 * high, low, fade: 0.06, attack: 0.002, pan: 0.25, room: 0.1)
    }
    func note(_ time: Double, _ step: Int, _ loud: Double, pan: Double) {
        notes.piano(time, hook[step], 0.42 * loud, hold: 0.28, long: 0.6, pan: pan, room: 0.3)
        notes.pluck(time, hook[step], 0.9 * loud, soft: 0.5, pan: pan)
    }
    func message(_ time: Double, _ step: Int, _ loud: Double) {
        notes.piano(time, hook[step], 0.45 * loud, hold: 0.26, long: 0.6, pan: 0.3, room: 0.3)
        notes.pluck(time, hook[step], 0.9 * loud, soft: 0.4, pan: 0.3)
    }

    for at in [Beat.moreJobs, Beat.advanced, Beat.field, Beat.hint, Beat.panel, Beat.settings] {
        let isEarly = at < 50, loud = isEarly ? 1 : 1.35, pan = isEarly ? 0.3 : 0.12
        click(beat(at), loud, pan: pan)
        click(beat(at) + 0.13, loud, pan: pan, isUp: true)
    }
    for (at, high) in zip(Beat.digits, [1, 1.09, 0.94, 1.04]) { key(beat(at), high: high, noise: 0.75, low: 0.18) }
    key(beat(Beat.enter), high: 0.72, noise: 0.95, low: 0.25)
    click(beat(Beat.take), 1.3, pan: 0)
    click(beat(Beat.drop), 1.2, pan: 0, isUp: true)
    notes.kick(beat(Beat.drop), 0.13, long: 0.22)

    // Three notes ask, and the band plays the fourth.
    for n in 0..<3 {
        note(beat(Beat.better[n]), n, 0.72, pan: 0.2)
        note(beat(Beat.images[n]), n, 0.95, pan: 0.3)
    }
    for (n, at) in Beat.menuBars.enumerated() { notes.piano(beat(at), hook[n] + 12, 0.18, hold: 0.05, long: 0.3, pan: 0.1, gain: 0.6) }
    for (n, at) in Beat.messages.enumerated() {
        for more in 0..<2 { message(beat(at) + 0.13 * Double(more), 2 * n + more, n == 0 ? 1.0 : 0.9) }
    }
    for (n, at) in Beat.ending.enumerated() { note(beat(at), n, 0.80 - 0.08 * Double(n), pan: -0.3 + 0.2 * Double(n)) }

    let all = clicks.mixed(0.42, fade: 0.9, dark: 0.4, wait: 0.010)
    all.add(notes.mixed(0.35, fade: 0.6), 1)
    all.scale(decibel: -3.5)
    return all
}

/// Writes the music and the effects of the film.
public func writeSound(to file: URL) throws {
    dice = Dice()
    let song = music()
    // The clicks are noise too. So they stay the same when the music changes.
    dice = Dice()
    let sounds = effects(), mix = Bus()
    song.scale(decibel: -26.4 - loudness(song))
    mix.add(song, 1)
    mix.add(sounds, 1)
    master(mix)
    try write(mix, to: file)
}
