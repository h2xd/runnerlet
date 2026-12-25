import AVFoundation
import VideoToolbox

/// A film as a file. Each step reads files and writes new ones.
public enum Movie {
    /// H.264 in the colors of the web. The blue backdrop gets blocks when the encoder
    /// saves on smooth areas, so it treats every part of a picture the same.
    static func video(bits: Int) -> AVAssetWriterInput {
        AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(FilmPlan.size.width), AVVideoHeightKey: Int(FilmPlan.size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bits, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: FilmPlan.framesPerSecond, AVVideoMaxKeyFrameIntervalDurationKey: 10, AVVideoAllowFrameReorderingKey: true,
                kVTCompressionPropertyKey_SpatialAdaptiveQPLevel as String: kVTQPModulationLevel_Disable,
            ],
        ])
    }

    static func writer(_ file: URL, _ inputs: [AVAssetWriterInput]) throws -> AVAssetWriter {
        try? FileManager.default.removeItem(at: file)
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        inputs.forEach(writer.add)
        return writer
    }

    static func finish(_ writer: AVAssetWriter) async throws {
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    static func time(of frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(FilmPlan.framesPerSecond)) }

    /// The one track of a kind in a file. Nil settings leave it packed.
    struct Track {
        private let reader: AVAssetReader, output: AVAssetReaderTrackOutput
        var source: AVAssetTrack { output.track }

        init(_ kind: AVMediaType, of file: URL, _ settings: [String: Any]?) async throws {
            let asset = AVURLAsset(url: file)
            guard let track = try await asset.loadTracks(withMediaType: kind).first else { throw CocoaError(.fileReadCorruptFile) }
            reader = try AVAssetReader(asset: asset)
            output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(output)
            reader.startReading()
        }

        func next() -> CMSampleBuffer? { output.copyNextSampleBuffer() }
        func nextPicture() -> CVPixelBuffer? { next().flatMap(CMSampleBufferGetImageBuffer) }
    }

    /// Writes a part of the film, nearly without loss.
    @MainActor public static func write(frames: Range<Int>, to file: URL, _ draw: (Int) -> CGImage?) async throws {
        let input = video(bits: 80_000_000), adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(FilmPlan.size.width), kCVPixelBufferHeightKey as String: Int(FilmPlan.size.height),
        ])
        let writer = try writer(file, [input])
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in frames {
            var made: CVPixelBuffer?
            guard let image = draw(frame), let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == 0, let buffer = made else {
                throw CocoaError(.fileWriteUnknown)
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )?.draw(image, in: CGRect(origin: .zero, size: FilmPlan.size))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(buffer, withPresentationTime: time(of: frame - frames.lowerBound))
        }
        input.markAsFinished()
        try await finish(writer)
    }

    /// Makes one film of its parts. It looks at the film more than once, so that
    /// each scene gets as many bits as it needs.
    public static func join(_ parts: [URL], to file: URL, bits: Int) async throws {
        nonisolated(unsafe) let input = video(bits: bits)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        input.performsMultiPassEncodingIfSupported = true
        let writer = try writer(file, [input])
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        func pass() async throws {
            var frame = 0
            for part in parts {
                let track = try await Track(.video, of: part, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
                while let picture = track.nextPicture() {
                    while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
                    adaptor.append(picture, withPresentationTime: time(of: frame))
                    frame += 1
                }
            }
        }
        if input.canPerformMultiplePasses {
            let passes = AsyncStream<Void> { stream in
                input.respondToEachPassDescription(on: DispatchQueue(label: "passes")) {
                    if input.currentPassDescription == nil { stream.finish() } else { stream.yield() }
                }
            }
            for await _ in passes {
                try await pass()
                input.markCurrentPassAsFinished()
            }
        } else {
            try await pass()
        }
        input.markAsFinished()
        try await finish(writer)
    }

    /// Puts the sound to the film. The picture is copied as it is.
    public static func add(_ sound: URL, to film: URL, as file: URL, bits: Int) async throws {
        let pictures = try await Track(.video, of: film, nil), waves = try await Track(.audio, of: sound, pcm)
        let formats = try await pictures.source.load(.formatDescriptions)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formats.first)
        video.mediaTimeScale = try await pictures.source.load(.naturalTimeScale)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: bits,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue,
        ])
        let writer = try writer(file, [video, audio])
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        nonisolated(unsafe) let ways = [(video, pictures), (audio, waves)]
        await withTaskGroup(of: Void.self) { group in
            for way in ways.indices {
                group.addTask {
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        nonisolated(unsafe) let (input, track) = ways[way]
                        nonisolated(unsafe) var isOver = false
                        input.requestMediaDataWhenReady(on: DispatchQueue(label: "way \(way)")) {
                            while input.isReadyForMoreMediaData, !isOver {
                                if let next = track.next() { input.append(next); continue }
                                isOver = true
                                input.markAsFinished()
                                done.resume()
                            }
                        }
                    }
                }
            }
        }
        try await finish(writer)
    }

    static var pcm: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
        ]
    }
}
