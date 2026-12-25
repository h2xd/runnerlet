import AVFoundation

extension Movie {
    /// What is wrong with a finished film, in words. Empty when all is well.
    /// A small file gets its fine edges only when a move ends, which looks like
    /// a little jump of its own. The large one has none, so it can be strict.
    public static func problems(_ film: URL, sound: URL, isSmall: Bool) async throws -> [String] {
        async let picture = pictureProblems(film, jumpsAbove: isSmall ? 3 : 1.2)
        async let ears = soundProblems(film, sound)
        return try await picture + ears
    }

    private static func pictureProblems(_ film: URL, jumpsAbove limit: Double) async throws -> [String] {
        let (width, height) = (320, 180)
        let track = try await Track(.video, of: film, [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        let size = try await track.source.load(.naturalSize)
        var last: [UInt8] = [], changes: [Double] = []
        while let picture = track.nextPicture() {
            CVPixelBufferLockBaseAddress(picture, .readOnly)
            let base = CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(picture)
            var now = [UInt8](repeating: 0, count: width * height * 3)
            for y in 0..<height {
                for x in 0..<width { for color in 0..<3 { now[(y * width + x) * 3 + color] = base[y * row + x * 4 + color] } }
            }
            CVPixelBufferUnlockBaseAddress(picture, .readOnly)
            if last.isEmpty { changes.append(0) } else {
                var sum = 0
                for i in now.indices { sum += abs(Int(now[i]) - Int(last[i])) }
                changes.append(Double(sum) / Double(now.count))
            }
            last = now
        }
        var problems: [String] = []
        if size != FilmPlan.size { problems.append("It is \(Int(size.width)) × \(Int(size.height)).") }
        if changes.count != FilmPlan.frames { problems.append("It has \(changes.count) frames, not \(FilmPlan.frames).") }
        return problems + jumps(changes, above: limit).map { frame in
            String(format: "The picture jumps at %.2f s.", Double(frame) / Double(FilmPlan.framesPerSecond))
        }
    }

    /// Frames that change much more than the ones around them. A smooth move has none.
    /// A change is the average of all pixels, from 0 to 255.
    static func jumps(_ changes: [Double], above limit: Double) -> [Int] {
        changes.indices.dropFirst().dropLast().filter { changes[$0] > limit && changes[$0] > 2.2 * max(changes[$0 - 1], changes[$0 + 1]) }
    }

    private static func soundProblems(_ film: URL, _ sound: URL) async throws -> [String] {
        let (inFilm, made) = (try await wave(film), try await wave(sound))
        guard made.count == count, inFilm.count > count - 4800 else { return ["The sound has \(inFilm.count) samples, not \(count)."] }
        // Moves one against the other, and looks where they are most alike.
        let place = stride(from: 580_000, to: 640_000, by: 3)
        let late = (-3000...3000).map { shift in (shift, place.reduce(Float(0)) { $0 + made[$1] * inFilm[$1 + shift] }) }.max { $0.1 < $1.1 }!.0
        var problems: [String] = []
        if abs(late) > 240 { problems.append("The sound is \(late * 1000 / Int(rate)) ms late.") }
        if (inFilm.map(abs).max() ?? 0) >= 1 { problems.append("The sound is too loud and clips.") }
        return problems
    }

    /// The left channel.
    private static func wave(_ file: URL) async throws -> [Float] {
        let track = try await Track(.audio, of: file, pcm)
        var all: [Float] = [], first: Double?
        while let next = track.next() {
            first = first ?? CMSampleBufferGetPresentationTimeStamp(next).seconds
            try CMSampleBufferGetDataBuffer(next)?.dataBytes().withUnsafeBytes { bytes in
                let samples = bytes.bindMemory(to: Float.self)
                for i in stride(from: 0, to: samples.count, by: 2) { all.append(samples[i]) }
            }
        }
        return [Float](repeating: 0, count: max(Int((first ?? 0) * rate), 0)) + all
    }
}
