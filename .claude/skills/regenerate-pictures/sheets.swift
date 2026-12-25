import AppKit

// Puts the pictures of the README on a few sheets, to look at all of them at
// once: swift sheets.swift <folder for the sheets> [names…]
// Run it in the root of the repository.

let arguments = Array(CommandLine.arguments.dropFirst())
guard let first = arguments.first else { fatalError("usage: swift sheets.swift <folder for the sheets> [names…]") }
let (folder, names) = (URL(filePath: first, directoryHint: .isDirectory), Set(arguments.dropFirst()))
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

struct Picture {
    var name: String
    var image: NSBitmapImageRep
    var ratio: CGFloat { CGFloat(image.pixelsHigh) / CGFloat(image.pixelsWide) }
}

func pictures(_ look: String) throws -> [Picture] {
    let files = try FileManager.default.contentsOfDirectory(at: URL(filePath: "docs/images"), includingPropertiesForKeys: nil)
    return files.sorted { $0.path < $1.path }.compactMap { file in
        let name = file.deletingPathExtension().lastPathComponent
        let short = name.replacing("-dark", with: "")
        guard name == "header" || name.hasSuffix("-dark") == (look == "dark"), names.isEmpty || names.contains(short) else { return nil }
        return NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data()).map { Picture(name: short, image: $0) }
    }
}

/// The README of GitHub is white or nearly black behind the pictures.
func write(_ rows: [[Picture]], columns: Int, look: String, number: Int) throws {
    let (page, gap): (CGFloat, CGFloat) = (1500, 16)
    let width = (page - gap * CGFloat(columns + 1)) / CGFloat(columns)
    let heights = rows.map { row in (row.map(\.ratio).max() ?? 0) * width }
    let height = heights.reduce(gap) { $0 + $1 + gap }
    guard let sheet = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(page), pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
    NSGraphicsContext.current?.imageInterpolation = .high
    (look == "dark" ? NSColor(srgbRed: 0.05, green: 0.07, blue: 0.09, alpha: 1) : .white).setFill()
    NSRect(x: 0, y: 0, width: page, height: height).fill()
    var top = height - gap
    for (row, rowHeight) in zip(rows, heights) {
        for (place, picture) in row.enumerated() {
            let box = NSRect(x: gap + CGFloat(place) * (width + gap), y: top - picture.ratio * width, width: width, height: picture.ratio * width)
            picture.image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        top -= rowHeight + gap
    }
    let file = folder.appending(path: "\(look)-\(number).png")
    try sheet.representation(using: .png, properties: [:])?.write(to: file)
    print(file.path, rows.joined().map(\.name).joined(separator: " "), separator: ": ")
}

func groups<Element>(_ items: [Element], of size: Int) -> [[Element]] {
    stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
}

let unknown = names.subtracting(try ["light", "dark"].flatMap(pictures).map(\.name))
guard unknown.isEmpty else {
    FileHandle.standardError.write(Data("No picture has the name \(unknown.sorted().joined(separator: " ")).\n".utf8))
    exit(2)
}

for look in ["light", "dark"] {
    let all = try pictures(look)
    let kinds = [(all.filter { $0.ratio > 1 }, 3, 3), (all.filter { 0.5...1 ~= $0.ratio }, 2, 4), (all.filter { $0.ratio < 0.5 }, 1, 6)]
    var number = 0
    for (pictures, columns, size) in kinds {
        for some in groups(pictures, of: size) {
            number += 1
            try write(groups(some, of: columns), columns: columns, look: look, number: number)
        }
    }
}
