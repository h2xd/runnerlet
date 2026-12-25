import Foundation

// Four chords that everybody knows, a warm electric piano, plucked strings, a low
// beat like a slow walk, and a little tune that one can hum after the second time.

/// The four notes of the film. The jobs land on them, and the effects play them.
let hook = [65, 69, 72, 77]

/// What the piano, the bass and the high plucks play.
private struct Chord {
    let notes: [Int], root: Int, high: [Int]

    static let f = Chord(notes: [57, 60, 65], root: 41, high: [65, 69, 72])
    static let dm = Chord(notes: [57, 62, 65], root: 38, high: [62, 65, 69])
    static let bb = Chord(notes: [58, 62, 65], root: 34, high: [65, 70, 74])
    static let c = Chord(notes: [55, 60, 64], root: 36, high: [64, 67, 72])
}

/// One chord for four beats each, from beat 8 to 100.
private let chords: [Chord] = [.f, .dm, .bb, .c, .f, .dm, .c, .f, .dm, .f, .dm, .f, .bb, .c, .f, .dm, .bb, .f, .dm, .dm, .f, .bb, .c]
private let bars = chords.indices.map { 8 + 4 * Double($0) }, end = 100.0

private func isFree(_ at: Double) -> Bool { !FilmPlan.Beat.all.contains { abs($0 - at) < 0.2 } }

func music() -> Bus {
    let beat = FilmPlan.beat, drums = Place(), low = Place(), keys = Place(), picks = Place(), strings = Place()
    let quiet: Set<Double> = [32, 36, 44, 52, 56, 84, 88]
    var kicks: [Double] = []
    func boom(_ at: Double, _ loud: Double) {
        kicks.append(at)
        drums.kick(beat(at), loud, long: 0.26)
    }
    func sing(_ at: Double, _ note: Int, _ loud: Double) {
        keys.piano(beat(at), note, 0.30 * loud, hold: 0.40, pan: 0.12, room: 0.3)
        picks.pluck(beat(at), note, 0.55 * loud, soft: 0.7, pan: -0.12)
    }

    // The low strings grow, and the jobs land on the four notes.
    strings.cellos(0.45, 53, 0.34)
    for (at, note) in zip(FilmPlan.Beat.landings, hook) {
        boom(at, 0.8)
        sing(at, note, 1.05)
        low.bass(beat(at), 41, 0.7, hold: 0.20)
        keys.piano(beat(at), note - 12, 0.44, hold: 0.42, pan: -0.1)
    }

    for (n, (at, chord)) in zip(bars, chords).enumerated() {
        let isQuiet = quiet.contains(at)
        for (k, note) in chord.notes.enumerated() {
            let pan = 0.25 * Double(k) - 0.25
            keys.piano(beat(at) + 0.012 * Double(k), note, isQuiet ? 0.28 : at < 16 ? 0.44 : 0.36, hold: 0.56 * (isQuiet ? 2.6 : 1.7), pan: pan)
            if !isQuiet, isFree(at + 2.5) { keys.piano(beat(at + 2.5) + 0.012 * Double(k), note, 0.24, hold: 0.24, pan: pan) }
        }
        if at >= 12, at != 56 { low.bass(beat(at), chord.root, isQuiet ? 0.6 : 0.9, hold: isQuiet ? 0.7 : 0.5) }
        if at >= 12, !isQuiet { low.bass(beat(at + 2.5), chord.root, 0.6, hold: 0.20) }
        // A slow walk: low on one and three, a soft brush on two and four.
        if !isQuiet {
            boom(at, 0.75)
            if ![30, 70, 74].contains(at + 2) { boom(at + 2, 0.5) }
            if at >= 12 { for more in [1.0, 3] where isFree(at + more) && at + more != 74 { drums.brush(beat(at + more), 0.30) } }
        }
        // Between the tunes only two plucks, high and light.
        if [8, 12, 20, 40, 48, 76, 80].contains(at) {
            for (k, more) in [1.5, 2].enumerated() { picks.pluck(beat(at + more), chord.high[1 - k + n % 2], 0.34, soft: 0.6, pan: 0.3) }
        }
    }

    let first = [(0.0, 69), (0.5, 72), (1.5, 74), (2, 72), (4, 69), (4.5, 67), (5.5, 65)]
    let second = [(0.0, 74), (0.5, 77), (1.5, 74), (2, 72), (4, 67), (4.5, 69), (5.5, 67)]
    for (at, tune, loud) in [(16.0, second, 0.75), (24, first, 0.85), (64, first, 1.0), (92, second, 1.0)] {
        for (more, note) in tune where isFree(at + more) { sing(at + more, note, loud) }
    }
    // The band gives the fourth note after the hint and after the images.
    for (at, note, loud) in [(40.0, 77, 0.6), (47, 77, 0.7), (55, 69, 0.45), (57, 72, 0.45)] { sing(at, note, loud) }
    for (n, note) in hook.enumerated() { sing(59 + Double(n), note, 0.5 + 0.1 * Double(n)) }
    boom(end, 0.7)
    low.bass(beat(end), 41, 0.8, hold: 0.8)
    for (k, note) in [53, 60, 65, 69].enumerated() { keys.piano(beat(end) + 0.014 * Double(k), note, 0.42, hold: 1.1, pan: 0.2 * Double(k) - 0.3) }

    duck(low.dry, under: kicks, 0.4)
    let piano = keys.mixed(0.3, fade: 0.6), song = Bus()
    cut(piano, above: 4200)
    song.add(drums.mixed(0.25), 0.30)
    song.add(low.dry, 0.13)
    song.add(piano, 0.62)
    song.add(picks.mixed(0.4, fade: 0.7), 1.7)
    song.add(strings.mixed(0.4, fade: 0.8), 1)
    ride(song, [(0, 0), (3.9, -1), (8, -1), (16, 0), (52, 0), (53, -2.5), (59, -2.5), (64, 0), (77, 0), (79, -1.5), (91, -1.5), (92, 0)])
    return song
}
