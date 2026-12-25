import Foundation

// Writes the file .DS_Store for the window of the disk image: Finder reads from
// it how large the window is, where the icons are, and what is behind them.
// Finder writes it itself when somebody moves an icon, but that needs a screen.

enum DiskWindow {
    /// `disk` is mounted and can be written to.
    static func write(to disk: URL) throws {
        let picture = disk.appending(path: ".background/background.tiff"), size = DiskImageArt.size
        // The title bar comes on top.
        let window: [String: Any] = [
            "WindowBounds": "{{260, 260}, {\(Int(size.width)), \(Int(size.height) + 32)}}", "ShowSidebar": false, "ContainerShowSidebar": false,
            "ShowToolbar": false, "ShowStatusBar": false, "ShowPathbar": false, "ShowTabView": false, "PreviewPaneVisibility": false,
        ]
        let icons: [String: Any] = [
            "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": try alias(to: picture),
            "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
            "iconSize": Double(DiskImageArt.iconSize), "textSize": Double(DiskImageArt.textSize), "labelOnBottom": true, "arrangeBy": "none", "showItemInfo": false, "showIconPreview": false,
            "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        ]
        var entries = [
            Entry(".", "bwsp", try list(window)), Entry(".", "icvp", try list(icons)),
            Entry(".", "icvl", Data("icnv".utf8), type: "type"), Entry(".", "vSrn", number(1), type: "long"),
            // Newer versions of macOS look here for the picture, and not at the alias.
            Entry(".", "pBBk", blob(try picture.bookmarkData(options: .withoutImplicitSecurityScope))),
            place("Runnerlet.app", DiskImageArt.app), place("Applications", DiskImageArt.folder),
        ]
        // Out of sight, for people who show hidden files.
        for (step, name) in [".background", ".fseventsd", ".VolumeIcon.icns"].enumerated() { entries.append(place(name, CGPoint(x: 178 + step * 150, y: 800))) }
        try file(entries).write(to: disk.appending(path: ".DS_Store"))
    }

    private struct Entry {
        var name, key, type: String
        var value: Data
        init(_ name: String, _ key: String, _ value: Data, type: String = "blob") { (self.name, self.key, self.type, self.value) = (name, key, type, value) }

        var data: Data { number(name.utf16.count) + name.utf16.reduce(into: Data()) { $0 += [UInt8($1 >> 8), UInt8($1 & 255)] } + Data((key + type).utf8) + value }
    }

    private static func place(_ name: String, _ point: CGPoint) -> Entry {
        Entry(name, "Iloc", blob(number(Int(point.x)) + number(Int(point.y)) + number(0xFFFF_FFFF) + number(0xFFFF_0000)))
    }

    private static func number(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    private static func blob(_ data: Data) -> Data { number(data.count) + data }
    private static func list(_ values: [String: Any]) throws -> Data { blob(try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)) }

    /// The old kind of link. Swift does not offer the call any more, macOS does.
    private static func alias(to file: URL) throws -> Data {
        typealias Make = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>, UInt32, UnsafeMutablePointer<UnsafeMutablePointer<UnsafeMutableRawPointer>?>, UnsafeMutablePointer<UInt8>?) -> Int32
        typealias Size = @convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer>) -> Int
        let all = UnsafeMutableRawPointer(bitPattern: -2)
        guard let make = dlsym(all, "FSNewAliasFromPath"), let size = dlsym(all, "GetAliasSize") else { throw CocoaError(.featureUnsupported) }
        var handle: UnsafeMutablePointer<UnsafeMutableRawPointer>?
        let status = unsafeBitCast(make, to: Make.self)(nil, file.path, 0, &handle, nil)
        guard status == 0, let handle else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return Data(bytes: handle.pointee, count: unsafeBitCast(size, to: Size.self)(handle))
    }

    /// The format has blocks of 2ⁿ bytes at multiples of their size. Here they are
    /// the start of the file, the head of the tree, the list of blocks, and one
    /// page with all entries. The rest up to 2 GB is noted as free.
    private static func file(_ entries: [Entry]) throws -> Data {
        let sorted = entries.sorted { ($0.name.lowercased(), $0.key) < ($1.name.lowercased(), $1.key) }
        let page = number(0) + number(sorted.count) + sorted.reduce(into: Data()) { $0 += $1.data }
        guard page.count <= 4096 else { fatalError("The entries need \(page.count) bytes, and a page has 4096.") }
        let tree = [2, 0, sorted.count, 1, 4096].reduce(into: Data()) { $0 += number($1) }
        let blocks = [2048 | 11, 32 | 5, 4096 | 12]
        var info = number(blocks.count) + number(0)
        for place in 0..<256 { info += number(place < blocks.count ? blocks[place] : 0) }
        info += number(1) + Data([4]) + Data("DSDB".utf8) + number(1)
        for power in 0..<32 { info += (6...10).contains(power) || (13...30).contains(power) ? number(1) + number(1 << power) : number(0) }

        var file = Data(count: 4 + 8192)
        func put(_ data: Data, at place: Int) { file.replaceSubrange(place..<place + data.count, with: data) }
        let start = Data("Bud1".utf8) + number(2048) + number(2048) + number(2048) + Data([0, 0, 0x10, 0x0C, 0, 0, 0, 0x87, 0, 0, 0x20, 0x0B, 0, 0, 0, 0])
        put(number(1) + start, at: 0)
        // Every place counts from the fourth byte.
        for (data, place) in [(tree, 32), (info, 2048), (page, 4096)] { put(data, at: 4 + place) }
        return file
    }
}
