import FilmStudio
@testable import RunnerUI
import SwiftUI

/// The steps of scripts/film.sh. All of them share one folder:
///
///     parts      the pictures of the app
///     stills     single moments, and sheets of them
///     pieces     the film in parts, drawn at the same time
///     sound.wav  the music and the effects
func filmStep(_ name: String, _ options: [String]) async throws {
    func file(_ name: String) -> URL { folder.appending(path: name) }
    let pieces = 0..<4, films = [("silent", 9_000_000), ("small-silent", 1_000_000)]
    switch name {
    case "film-parts":
        for group in options { try await filmParts(group) }
    case "film-stills":
        try filmStills(options.compactMap(Double.init))
    case "film-piece":
        guard let piece = options.first.flatMap(Int.init), pieces.contains(piece) else { throw CocoaError(.featureUnsupported) }
        let length = FilmPlan.frames / pieces.count, film = try FilmPictures()
        try await Movie.write(frames: piece * length..<(piece + 1) * length, to: file("pieces/\(piece).mp4")) {
            film.frame(Double($0) / Double(FilmPlan.framesPerSecond))
        }
    case "film-sound":
        try writeSound(to: file("sound.wav"))
    case "film-join":
        for (name, bits) in films where options.contains(name) {
            let film = file(name.replacing("silent", with: "film") + ".mp4"), isSmall = name.hasPrefix("small")
            try await Movie.join(pieces.map { file("pieces/\($0).mp4") }, to: file("\(name).mp4"), bits: bits)
            try await Movie.add(file("sound.wav"), to: file("\(name).mp4"), as: film, bits: isSmall ? 96_000 : 256_000)
            let problems = try await Movie.problems(film, sound: file("sound.wav"), isSmall: isSmall)
            for problem in problems { print("\(film.lastPathComponent): \(problem)") }
            if !problems.isEmpty { exit(1) }
        }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

/// Draws the film, one moment after the other.
private struct FilmPictures {
    let parts: [String: NSImage], items = menuBarItems()

    init() throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder.appending(path: "parts"), includingPropertiesForKeys: nil)
        parts = Dictionary(uniqueKeysWithValues: try files.filter { $0.pathExtension == "png" }.compactMap { file in
            NSBitmapImageRep(data: try Data(contentsOf: file))?.cgImage.map {
                (file.deletingPathExtension().lastPathComponent, NSImage(cgImage: $0, size: .zero))
            }
        })
    }

    func frame(_ t: Double) -> CGImage? {
        let renderer = ImageRenderer(content: Film(t: t, parts: parts, items: items))
        renderer.scale = 1
        return renderer.cgImage
    }
}

/// Six moments on each sheet, and each moment in its full size.
private func filmStills(_ moments: [Double]) throws {
    let film = try FilmPictures()
    let stills = try moments.compactMap { t in
        try film.frame(t).map { image in
            try save(image, String(format: "stills/%05.2f", t))
            return (t, NSImage(cgImage: image, size: FilmPlan.size))
        }
    }
    for (number, first) in stride(from: 0, to: stills.count, by: 6).enumerated() {
        let sheet = LazyVGrid(columns: [GridItem(.fixed(930)), GridItem(.fixed(930))], spacing: 16) {
            ForEach(Array(stills[first..<min(first + 6, stills.count)]), id: \.0) { t, image in
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).overlay(alignment: .bottomTrailing) {
                    Text(String(format: "%.2f s", t)).font(.system(size: 20, weight: .semibold)).padding(8).background(.white).foregroundStyle(.black)
                }
            }
        }
        let renderer = ImageRenderer(content: sheet.padding(16).frame(width: 1900).background(.black))
        if let image = renderer.cgImage { try save(image, "stills/sheet-\(number + 1)") }
    }
}
