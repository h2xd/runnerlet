import Foundation

// Strings, calculated as a bow or a finger on a string, and the wooden body around it.

/// Lifts or lowers the part around one pitch.
private struct Peak {
    let b0, b1, b2, a1, a2: Double
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(_ hz: Double, _ decibel: Double, _ q: Double) {
        let g = pow(10, decibel / 40), w = 2 * Double.pi * hz / rate, al = sin(w) / (2 * q), a0 = 1 + al / g
        b0 = (1 + al * g) / a0
        b1 = -2 * cos(w) / a0
        b2 = (1 - al * g) / a0
        a1 = b1
        a2 = (1 - al / g) / a0
    }

    mutating func run(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        (x2, x1, y2, y1) = (x1, x, y1, y)
        return y
    }
}

/// Takes away everything below one pitch.
private struct Floor {
    let keep: Double
    var x1 = 0.0, y1 = 0.0, x2 = 0.0, y2 = 0.0

    init(_ hz: Double) { keep = exp(-2 * Double.pi * hz / rate) }

    mutating func run(_ x: Double) -> Double {
        let a = keep * (y1 + x - x1)
        (x1, y1) = (x, a)
        let b = keep * (y2 + a - x2)
        (x2, y2) = (a, b)
        return b
    }
}

private enum Body: Double {
    case viola = 1.28, cello = 2.5

    /// The air, the wood and the bridge, and many narrow peaks above. A hand that moves makes them shimmer.
    var filters: [Peak] {
        let s = rawValue, high = pow(s, 0.35)
        let fine = [830.0, 1010, 1190, 1420, 1690, 1930, 2210, 2540, 2870, 3260, 3700, 4210, 4830, 5500].enumerated()
            .map { Peak($1 / high, ($0 % 2 == 0 ? 1.25 : -1.25) * 3, 9) }
        return fine + [
            Peak(275 / s, 9, 5), Peak(455 / s, 8, 7), Peak(560 / s, 9, 7), Peak(870 / s, 4, 4), Peak(1250 / high, -5, 2),
            Peak(2500 / high, 11, 1.0), Peak(6200 / high, -9 + 1.3 * 3, 0.9),
        ]
    }
}

/// How a bow moves, in seconds. `force` is how much it presses.
private struct Stroke {
    var hold: Double, attack: Double, release: Double, force: Double
    var vibrato = 0.0, tail = 0.25, bite = 0.0
}

/// One player with a bow. Without a body, it is the plain string.
private func bowed(_ hz: Double, _ stroke: Stroke, _ body: Body?) -> [Double] {
    let (hold, tail) = (stroke.hold, stroke.tail)
    let long = Int((hold + tail) * rate), whole = rate / hz, at = 0.127236, size = 4096, mask = size - 1
    var neck = [Double](repeating: 0, count: size), bridge = neck, low = 0.0, out = [Double](repeating: 0, count: long)
    let pole = (0.75 - 0.2 * 22_050 / rate) * 0.4, late = pole / (1 - pole) + 1
    let speed = 0.03 + 0.2 * stroke.force, slope = 5 - 4 * (0.45 + 0.3 * stroke.force)
    let turn = dice.next(), hand = 5.2 + dice.around(0.5)
    func read(_ line: [Double], _ i: Int, _ delay: Double) -> Double {
        let p = Double(i + size * 4) - delay, n = Int(p), more = p - Double(n)
        return line[n & mask] * (1 - more) + line[(n + 1) & mask] * more
    }
    var filters = body?.filters ?? [], hum = 0.0, floor = Floor(hz * 0.55)
    for i in 0..<long {
        let t = Double(i) / rate, sway = stroke.vibrato * ease((t - 0.18) / 0.35) * sin(2 * Double.pi * (hand * t + turn))
        let length = (whole - late) * (1 - sway * 0.00058)
        let push = ease(t / stroke.attack) * (1 - ease((t - hold) / stroke.release))
        let fromBridge = read(bridge, i, length * at), fromNeck = read(neck, i, length * (1 - at))
        low = 0.95 * (1 - pole) * fromBridge + pole * low
        hum += (dice.around(1) - hum) * 0.3
        let a = -low, b = -fromNeck, difference = speed * push * (1 + 0.5 * hum) - (a + b)
        var fresh = stroke.bite == 0 ? 0 : stroke.bite * dice.around(speed) * exp(-t * 70)
        if t < hold + stroke.release { fresh += difference * min(max(pow(abs(difference * slope) + 0.75, -4), 0.01), 0.98) }
        neck[i & mask] = a + fresh
        bridge[i & mask] = b + fresh
        var y = body == nil ? fromBridge : floor.run(fromBridge)
        for n in filters.indices { y = filters[n].run(y) }
        out[i] = y * (1 - ease((t - hold - tail * 0.5) / (tail * 0.5)))
    }
    return out
}

/// How much longer or shorter the calculated string has to be, to be in tune.
private func inTune(_ hz: Double, force: Double) -> Double {
    var ratio = 1.0
    // First a few turns, then many: so the right turn is found, and then its exact length.
    for (seconds, range) in [(0.012, 0.05), (0.04, 0.012), (0.15, 0.003), (0.15, 0.003)] {
        let sound = bowed(hz * ratio, Stroke(hold: 0.75, attack: 0.05, release: 0.05, force: force), nil)
        let x = Array(sound.dropFirst(Int(0.25 * rate)).prefix(Int(0.45 * rate)))
        let turns = max(Int(hz * seconds), 2), middle = rate / hz * Double(turns)
        let from = Int(middle * (1 - range) - 2), to = Int(middle * (1 + range) + 2), span = x.count - to - 1
        let sums = (from...to).map { shift in stride(from: 0, to: span, by: 2).reduce(0.0) { $0 + x[$1] * x[$1 + shift] } }
        let best = sums.indices.max { sums[$0] < sums[$1] }!
        let l = best > 0 ? sums[best - 1] : sums[best], r = best + 1 < sums.count ? sums[best + 1] : sums[best], d = l - 2 * sums[best] + r
        ratio *= (Double(from + best) + (d == 0 ? 0 : 0.5 * (l - r) / d)) / middle
    }
    return ratio
}

extension Place {
    /// Two cellos that begin very softly.
    func cellos(_ start: Double, _ note: Int, _ loud: Double) {
        let hz = hertz(note) * inTune(hertz(note), force: 0.4), (hold, attack, release, players) = (1.55, 1.3, 0.45, 2)
        for player in 0..<players {
            let own = hz * pow(2, dice.around(7) / 1200)
            let x = bowed(own, Stroke(
                hold: hold + dice.around(0.012), attack: attack * (1 + dice.around(0.2)), release: release, force: 0.4 * (1 + dice.around(0.12)),
                vibrato: 9 * (1 + dice.around(0.25)), tail: release + 0.12, bite: 0.35), .cello)
            let middle = x[min(Int(attack * 0.8 * rate), x.count / 3)..<max(min(Int(hold * rate), x.count), x.count / 2)]
            let level = sqrt(middle.reduce(0) { $0 + $1 * $1 } / Double(middle.count))
            put(x, start + abs(dice.around(0.014)), loud * 0.07 / max(level, 1e-5) / sqrt(Double(players)),
                pan: 0.5 * (Double(player) / Double(players - 1) - 0.5), room: 0.4)
        }
    }

    /// The string of a viola, plucked with a finger.
    func pluck(_ start: Double, _ note: Int, _ loud: Double, soft: Double, pan: Double) {
        let body = Body.viola, send = 0.35
        let hz = hertz(note), fade = 1.15 * pow(220 / hz, 0.45), size = 4096, mask = size - 1, total = Int(min(fade * 1.3, 3) * rate)
        var line = [Double](repeating: 0, count: size), x = [Double](repeating: 0, count: total), filters = body.filters
        // The higher parts fade first, like on gut under a finger tip.
        let damp = 0.08 * (0.7 + 0.6 * soft), turn = rate / hz, delay = turn - damp / (1 - damp), keep = pow(0.001, 1 / (hz * fade))
        let place = 0.2, width = Int(turn), finger = 0.0009 + 0.0011 * soft
        var low = 0.0, noise = 0.0
        var hit = (0..<width).map { i -> Double in
            noise += (dice.around(1) - noise) * 0.35
            let p = Double(i) / turn, shape = p < place ? p / place : (1 - p) / (1 - place)
            return shape * (1 - 0.9) + noise * 0.9
        }
        let mean = hit.reduce(0, +) / Double(width)
        hit = hit.map { $0 - mean }
        for i in 0..<total {
            let p = Double(i + size * 4) - delay * (1 - 0.5 * 0.004 * exp(-Double(i) / rate * 30)), n = Int(p), more = p - Double(n)
            let back = i < width ? 0 : line[n & mask] * (1 - more) + line[(n + 1) & mask] * more
            low = back * (1 - damp) + low * damp
            let t = Double(i) / rate
            line[i & mask] = (i < width ? hit[i] : 0) + low * keep
            var y = line[i & mask] * ease(t / finger)
            for n in filters.indices { y = filters[n].run(y) }
            x[i] = y * (1 - ease((t / (Double(total) / rate) - 0.8) / 0.2))
        }
        let top = x.prefix(Int(0.08 * rate)).map(abs).max()!
        put(x, start + dice.around(0.004), loud * 0.16 / max(top, 1e-6), pan: pan, room: send)
        let wood = 1.3 * loud, s = body.rawValue
        for (hz, part, fade) in [(275.0, 0.5, 0.11), (455, 0.8, 0.08), (560, 0.6, 0.07), (870, 0.35, 0.05), (1340, 0.2, 0.03)] {
            ring(start, hz / s, 0.10 * wood * part, fade: fade * pow(s, 0.4), attack: 0.0015, pan: pan, room: send * 0.5)
        }
        puff(start, 0.05 * wood, length: 0.014, 900 / pow(s, 0.5), 3800 / pow(s, 0.5), attack: 0.0004, pan: pan, room: 0.1)
    }
}
