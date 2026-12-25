import Foundation

// Everything is calculated. No recording and no sample is used.

/// Chance that is the same every time, so the film always sounds the same.
struct Dice {
    private var state: UInt64 = 41

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 33) / Double(1 << 31)
    }

    mutating func around(_ size: Double) -> Double { (next() * 2 - 1) * size }
}

/// One thread plays all instruments, one after the other.
nonisolated(unsafe) var dice = Dice()

func hertz(_ note: Int) -> Double { 440 * pow(2, (Double(note) - 69) / 12) }

/// Samples that end softly.
private func samples(_ long: Double, _ make: (Int, Double) -> Double) -> [Double] {
    let total = Int(long * rate)
    return (0..<total).map { make($0, Double($0) / rate) * (1 - ease((Double($0) / Double(total) - 0.8) / 0.2)) }
}

extension Place {
    /// One tone that fades by itself. `fade` is the time until it is 60 dB quieter.
    func ring(_ start: Double, _ hz: Double, _ loud: Double, fade: Double, attack: Double, pan: Double, room send: Double) {
        guard hz < 15_000, loud > 1e-6 else { return }
        let first = max(Int(start * rate), 0), step = 2 * Double.pi * hz / rate, shrink = pow(0.001, 1 / (fade * rate))
        let length = min(Int(fade * 1.35 * rate), count - first)
        guard length > 0 else { return }
        let turn = 2 * cos(step) * shrink, back = shrink * shrink, rise = attack * rate
        var a = -sin(step) / shrink, b = 0.0
        let angle = (min(max(pan, -1), 1) + 1) * Double.pi / 4, left = Float(cos(angle)), right = Float(sin(angle)), send = Float(send)
        for i in 0..<length {
            let now = Double(i)
            var y = b * loud
            if now < rise { y *= 0.5 - 0.5 * cos(Double.pi * now / rise) }
            let next = turn * b - back * a
            (a, b) = (b, next)
            let x = Float(y)
            dry.l[first + i] += x * left
            dry.r[first + i] += x * right
            room.l[first + i] += x * left * send
            room.r[first + i] += x * right * send
        }
    }

    /// A short breath of noise between two pitches.
    func puff(_ start: Double, _ loud: Double, length: Double, _ low: Double, _ high: Double, attack: Double, pan: Double, room send: Double) {
        let first = Int(start * rate), long = min(Int(length * 1.4 * rate), count - first)
        let center = sqrt(low * high), w = 2 * Double.pi * center / rate, q = center / (high - low), alpha = sin(w) / (2 * q), a0 = 1 + alpha
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        let angle = (pan + 1) * Double.pi / 4, left = Float(cos(angle)), right = Float(sin(angle)), send = Float(send)
        for i in 0..<max(long, 0) {
            let x = dice.around(1), y = (alpha * x - alpha * x2 + 2 * cos(w) * y1 - (1 - alpha) * y2) / a0
            (x2, x1, y2, y1) = (x1, x, y1, y)
            let now = Double(i) / rate, shape = min(now / attack, 1) * pow(0.001, now / length)
            let v = Float(y * shape * loud)
            dry.l[first + i] += v * left
            dry.r[first + i] += v * right
            room.l[first + i] += v * left * send
            room.r[first + i] += v * right * send
        }
    }

    /// A round kick: a tone that falls to its pitch, driven a little, so that a phone has something to play.
    func kick(_ start: Double, _ loud: Double, long: Double) {
        let hz = 48.0, drive = 1.6
        var turn = 0.0, soft = Sieve()
        let x = samples(long * 1.4) { _, t in
            turn += 2 * Double.pi * hz * (1 + 2.4 * exp(-t * 48) + 0.35 * exp(-t * 11)) / rate
            soft.run(tanh(drive * sin(turn) * exp(-t * 4.2 / long) + 0.12) - tanh(0.12), 1000)
            return soft.low * ease(t / 0.004)
        }
        put(x, start, loud, pan: 0, room: 0.03)
    }

    /// A soft brush: a little skin, a little noise.
    func brush(_ start: Double, _ loud: Double) {
        let long = 0.10
        var under = Sieve(), over = Sieve(), turn = 0.0
        let x = samples(long * 2) { _, t in
            turn += 2 * Double.pi * 180 * (1 + 0.5 * exp(-t * 60)) / rate
            under.run(dice.around(1), 800)
            over.run(under.high, 2600)
            return over.low * ease(t / 0.003) * exp(-t / long * 3) + 0.42 * sin(turn) * ease(t / 0.002) * exp(-t * 30)
        }
        put(x, start, loud, pan: -0.06, room: 0.22)
    }

    /// A short round bass. The upper parts fade first, and they are what a phone plays.
    func bass(_ start: Double, _ note: Int, _ loud: Double, hold: Double) {
        let step = 2 * Double.pi * hertz(note) / rate
        let x = samples(hold + 0.16) { i, t in
            let p = step * Double(i)
            let upper = (0.40 * exp(-t * 5) + 0.22) * sin(2 * p) + (0.30 * exp(-t * 7) + 0.10) * sin(3 * p) + 0.16 * exp(-t * 11) * sin(4 * p)
            return (sin(p) + 0.8 * upper) * ease(t / 0.010) * exp(-t * 1.3) * (1 - ease((t - hold) / 0.08))
        }
        put(x, start, loud, pan: 0, room: 0)
    }

    /// An electric piano: a steel tine swings in front of a magnet, a bit off its middle.
    func piano(_ start: Double, _ note: Int, _ touch: Double, hold: Double, long: Double = 1, pan: Double, room: Double = 0.2, gain: Double = 1) {
        let hz = hertz(note), step = 2 * Double.pi * hz / rate, fade = 0.65 * long * pow(220 / hz, 0.5), gap = 1.0, off = 0.40
        var still = Sieve(), p = 0.0
        let x = samples(hold + 0.22) { _, t in
            p += step
            let body = 0.4 * exp(-t / 0.14) + 0.6 * exp(-t / fade)
            let swing = (0.35 + 0.75 * touch) * body, strike = 0.07 * touch * exp(-t * 28), d = swing * sin(p) + strike * sin(6.27 * p) + off
            still.run(1 / (d * d + gap) - 1 / (off * off + gap), 60)
            return still.high * ease(t / 0.004) * (1 - ease((t - hold) / 0.20))
        }
        put(x, start, touch * gain, pan: pan, room: room)
    }
}
