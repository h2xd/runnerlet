import AVFoundation

// What a mixer does: places, filters, loudness and the file.

let rate = 48_000.0, count = Int(rate * FilmPlan.seconds)

/// Two channels, as long as the film.
final class Bus {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: count), r = UnsafeMutablePointer<Float>.allocate(capacity: count)

    init() {
        l.initialize(repeating: 0, count: count)
        r.initialize(repeating: 0, count: count)
    }

    deinit {
        l.deallocate()
        r.deallocate()
    }

    func add(_ other: Bus, _ gain: Float) {
        for i in 0..<count {
            l[i] += other.l[i] * gain
            r[i] += other.r[i] * gain
        }
    }

    func scale(decibel: Double) {
        let gain = Float(pow(10, decibel / 20))
        for i in 0..<count {
            l[i] *= gain
            r[i] *= gain
        }
    }
}

/// What is heard directly, and what goes into the room.
struct Place {
    let dry = Bus(), room = Bus()

    func put(_ x: [Double], _ start: Double, _ loud: Double, pan: Double, room send: Double) {
        let first = Int(start * rate), angle = (min(max(pan, -1), 1) + 1) * Double.pi / 4
        let left = Float(cos(angle) * loud), right = Float(sin(angle) * loud), send = Float(send)
        for i in x.indices where first + i >= 0 && first + i < count {
            let v = Float(x[i])
            dry.l[first + i] += v * left
            dry.r[first + i] += v * right
            room.l[first + i] += v * left * send
            room.r[first + i] += v * right * send
        }
    }

    /// Both together. `amount` is how much of the room is heard.
    func mixed(_ amount: Float, fade: Double = 0.4, dark: Double = 0.45, wait: Double = 0.006) -> Bus {
        let whole = Bus()
        whole.add(dry, 1)
        whole.add(echoes(room, fade: fade, dark: dark, wait: wait), amount)
        return whole
    }
}

func ease(_ x: Double) -> Double {
    let x = min(max(x, 0), 1)
    return x * x * (3 - 2 * x)
}

/// A value that moves from point to point.
func path(_ points: [(Double, Double)], _ at: Double) -> Double {
    guard let n = points.lastIndex(where: { $0.0 <= at }) else { return points[0].1 }
    guard n + 1 < points.count else { return points[n].1 }
    return points[n].1 + (points[n + 1].1 - points[n].1) * ease((at - points[n].0) / (points[n + 1].0 - points[n].0))
}

// MARK: Filters

/// Splits a sound at one pitch, which may move.
struct Sieve {
    private var a = 0.0, b = 0.0
    private(set) var low = 0.0, high = 0.0

    mutating func run(_ x: Double, _ hz: Double) {
        let g = tan(Double.pi * min(hz, 18_000) / rate), k = 1 / 0.7
        let band = (a + g * (x - b)) / (1 + g * (g + k))
        low = b + g * band
        high = x - k * band - low
        a = 2 * band - a
        b = 2 * low - b
    }
}

/// Takes away what is above one pitch.
func cut(_ bus: Bus, above hz: Double) {
    for side in [bus.l, bus.r] {
        var sieve = Sieve()
        for i in 0..<count {
            sieve.run(Double(side[i]), hz)
            side[i] = Float(sieve.low)
        }
    }
}

/// Makes room under every kick. The kicks are beats.
func duck(_ bus: Bus, under kicks: [Double], _ depth: Double) {
    let back = 0.26
    for at in kicks.map(FilmPlan.beat) {
        for i in Int((at - 0.008) * rate)..<min(Int((at + back) * rate), count) {
            let t = Double(i) / rate - at, gain = Float(1 - depth * (t < 0 ? ease((t + 0.008) / 0.008) : 1 - ease(t / back)))
            bus.l[i] *= gain
            bus.r[i] *= gain
        }
    }
}

/// Louder and quieter over the film. The points are beats and dB.
func ride(_ bus: Bus, _ points: [(Double, Double)]) {
    for i in 0..<count {
        let gain = Float(pow(10, path(points, (Double(i) / rate + 0.03) / 0.56) / 20))
        bus.l[i] *= gain
        bus.r[i] *= gain
    }
}

/// Eight echoes that feed each other, darker with every turn.
private func echoes(_ from: Bus, fade: Double, dark: Double, wait: Double) -> Bus {
    let out = Bus(), lengths = [1423, 1789, 2137, 2473, 2851, 3259, 3643, 4057], size = 8192, mask = size - 1, short = 512
    func line(_ size: Int) -> UnsafeMutablePointer<Float> {
        let line = UnsafeMutablePointer<Float>.allocate(capacity: size)
        line.initialize(repeating: 0, count: size)
        return line
    }
    let lines = (0..<8).map { _ in line(size) }, early = (0..<8).map { _ in line(short) }
    defer { for line in lines + early { line.deallocate() } }
    let gains = lengths.map { Float(pow(0.001, Double($0) / rate / fade)) }, soft = Float(dark), late = Int(wait * rate)
    let spread = [(142, Float(0.7)), (379, 0.7), (107, 0.6), (277, 0.6)]
    var low = [Float](repeating: 0, count: 8), taps = [Float](repeating: 0, count: 8), deep = (l: Float(0), r: Float(0))
    for i in 0..<count {
        var sides: [Float] = i >= late ? [from.l[i - late], from.r[i - late]] : [0, 0]
        deep.l += (sides[0] - deep.l) * 0.02
        deep.r += (sides[1] - deep.r) * 0.02
        sides[0] -= deep.l
        sides[1] -= deep.r
        for side in 0..<2 {
            for (n, (length, g)) in spread.enumerated() {
                let line = early[side * 4 + n], old = line[(i - length + side * 23 + 4 * short) % short], v = sides[side] - g * old
                line[i % short] = v
                sides[side] = old + g * v
            }
        }
        var sum: Float = 0
        for n in 0..<8 {
            let sway = 9 + 8 * sin(2 * Double.pi * (0.21 + 0.043 * Double(n)) * Double(i) / rate + Double(n))
            let at = Double(i + 4 * size - lengths[n]) - sway, whole = Int(at), more = Float(at - Double(whole))
            let x = lines[n][whole & mask] * (1 - more) + lines[n][(whole + 1) & mask] * more
            low[n] += (x - low[n]) * (1 - soft)
            taps[n] = low[n] * gains[n]
            sum += taps[n]
        }
        for n in 0..<8 { lines[n][i & mask] = taps[n] - sum * 0.25 + sides[n % 2] * 0.5 }
        out.l[i] = (taps[0] - taps[2] + taps[4] - taps[6]) * 0.6
        out.r[i] = (taps[1] - taps[3] + taps[5] - taps[7]) * 0.6
    }
    return out
}

// MARK: The file

/// How loud it is for a listener, in LUFS (ITU-R BS.1770).
func loudness(_ bus: Bus) -> Double {
    func weigh(_ x: UnsafeMutablePointer<Float>) -> [Double] {
        var y = (0..<count).map { Double(x[$0]) }
        let filters: [[Double]] = [
            [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585],
            [1, -2, 1, -1.99004745483398, 0.99007225036621],
        ]
        for f in filters {
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for i in 0..<count {
                let x = y[i]
                var v = f[0] * x + f[1] * x1
                v += f[2] * x2 - f[3] * y1 - f[4] * y2
                (x2, x1, y2, y1) = (x1, x, y1, v)
                y[i] = v
            }
        }
        return y
    }
    let l = weigh(bus.l), r = weigh(bus.r), long = Int(0.4 * rate)
    let blocks = stride(from: 0, to: count - long, by: long / 4).map { start in
        var sum = 0.0
        for i in start..<start + long { sum += l[i] * l[i] + r[i] * r[i] }
        return sum / Double(long)
    }
    func level(_ x: Double) -> Double { -0.691 + 10 * log10(max(x, 1e-12)) }
    func mean(_ x: [Double]) -> Double { x.reduce(0, +) / Double(max(x.count, 1)) }
    let heard = blocks.filter { level($0) > -70 }, gate = level(mean(heard)) - 10
    return level(mean(heard.filter { level($0) > gate }))
}

/// Fades the start and the end, and holds back the highest tips 3 ms before they come.
func master(_ bus: Bus) {
    let limit: Float = 0.39, ahead = 144, back = Float(exp(-1 / (0.09 * rate)))
    var hold: Float = 1, now: Float = 1
    for i in 0..<count {
        let t = Double(i) / rate, shape = Float(ease(t / 0.3) * (1 - ease((t - 57.8) / 1.7)))
        let next = i + ahead < count ? max(abs(bus.l[i + ahead]), abs(bus.r[i + ahead])) : 0
        hold = min(1 - (1 - hold) * back, next > limit ? limit / next : 1)
        now += (hold - now) * 0.04
        bus.l[i] *= shape * now
        bus.r[i] *= shape * now
    }
}

func write(_ bus: Bus, to url: URL) throws {
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false,
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count))!
    buffer.frameLength = AVAudioFrameCount(count)
    buffer.floatChannelData![0].update(from: bus.l, count: count)
    buffer.floatChannelData![1].update(from: bus.r, count: count)
    try file.write(from: buffer)
    file.close()
}
